import AVFoundation
import DAWCore

/// A live note request from the main thread (on-screen keyboard, MIDI input, audition).
struct LiveNote {
    var pitch: UInt8
    var velocity: UInt8
    var isOn: Bool
}

/// 16-voice polyphonic synth rendered inside an `AVAudioSourceNode`.
///
/// Render-thread rules: no allocation, no locks. Voices live in preallocated memory,
/// programs and transport plans arrive through `SnapshotBox`, live notes through `SPSCQueue`.
final class SynthCore: @unchecked Sendable {
    static let polyphony = 16
    static let liveQueueCapacity = 512

    let sampleRate: Double
    let program: SnapshotBox<SynthProgram>
    let liveNotes = SPSCQueue<LiveNote>(capacity: SynthCore.liveQueueCapacity,
                                        placeholder: LiveNote(pitch: 0, velocity: 0, isOn: false))
    private let transport: SnapshotBox<TransportPlan>
    private let voices: UnsafeMutablePointer<SynthVoice>
    // Render-thread-only state.
    private var lastGeneration: Int64 = -1
    private var wasPlaying = false
    private var voiceOrder: Int64 = 0
    private var lastProgram: ObjectIdentifier?

    init(sampleRate: Double, transport: SnapshotBox<TransportPlan>, patch: SynthPatch) {
        self.sampleRate = sampleRate
        self.transport = transport
        program = SnapshotBox(SynthProgram(patch: patch, events: []))
        voices = UnsafeMutablePointer<SynthVoice>.allocate(capacity: Self.polyphony)
        voices.initialize(repeating: SynthVoice(), count: Self.polyphony)
    }

    deinit { voices.deallocate() }

    /// Builds the source node whose render block drives this synth.
    func makeSourceNode(format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, timestamp, frameCount, bufferList in
            self.render(blockStart: Int64(timestamp.pointee.mSampleTime),
                        frameCount: Int(frameCount),
                        output: UnsafeMutableAudioBufferListPointer(bufferList))
            return noErr
        }
    }

    // MARK: - Render thread

    func render(blockStart: Int64, frameCount: Int, output: UnsafeMutableAudioBufferListPointer) {
        guard let left = output.first?.mData?.assumingMemoryBound(to: Float.self) else { return }
        left.update(repeating: 0, count: frameCount)
        program.withCurrent { program in
            transport.withCurrent { plan in
                renderBlock(program: program, plan: plan, blockStart: blockStart,
                            frameCount: frameCount, out: left)
            }
        }
        for index in 1..<output.count {
            output[index].mData?.assumingMemoryBound(to: Float.self).update(from: left, count: frameCount)
        }
    }

    private func renderBlock(program: SynthProgram, plan: TransportPlan, blockStart: Int64,
                             frameCount: Int, out: UnsafeMutablePointer<Float>) {
        let params = SynthParameters(patch: program.patch, sampleRate: sampleRate)
        drainLiveNotes(params: params)

        if plan.generation != lastGeneration || (wasPlaying && !plan.isPlaying) {
            releaseSequencedVoices(params: params)
            lastGeneration = plan.generation
        }
        wasPlaying = plan.isPlaying
        // An edited program may have dropped the note-offs of sounding notes: release them
        // and re-chase whatever is still held in the new program.
        let programID = ObjectIdentifier(program)
        var needsChase = false
        if programID != lastProgram {
            if lastProgram != nil {
                releaseSequencedVoices(params: params)
                needsChase = true
            }
            lastProgram = programID
        }

        var cursor = 0
        for chunk in PlaybackChunks(plan: plan, blockStart: blockStart, frameCount: frameCount) {
            renderVoices(out + cursor, count: chunk.frameOffset - cursor, params: params)
            cursor = chunk.frameOffset
            if chunk.startsAtLoop { releaseSequencedVoices(params: params) }
            if chunk.startsAtLoop || chunk.startsPlayback || needsChase {
                chaseNotes(program: program, at: chunk.timelineStart)
                needsChase = false
            }

            let chunkEnd = chunk.timelineStart + Int64(chunk.frameCount)
            var index = program.firstEventIndex(atOrAfter: chunk.timelineStart)
            while index < program.eventCount, program.events[index].time < chunkEnd {
                let event = program.events[index]
                let offset = chunk.frameOffset + Int(event.time - chunk.timelineStart)
                renderVoices(out + cursor, count: offset - cursor, params: params)
                cursor = offset
                if event.isOn {
                    startVoice(pitch: event.pitch, velocity: event.velocity, sequenced: true)
                } else {
                    releaseVoice(pitch: event.pitch, sequenced: true, params: params)
                }
                index += 1
            }
            renderVoices(out + cursor, count: chunk.frameOffset + chunk.frameCount - cursor, params: params)
            cursor = chunk.frameOffset + chunk.frameCount
        }
        renderVoices(out + cursor, count: frameCount - cursor, params: params)
    }

    /// Starts notes that began before `time` and are still held at it (linear scan, no allocation).
    private func chaseNotes(program: SynthProgram, at time: Int64) {
        for index in 0..<program.spanCount {
            let span = program.spans[index]
            if span.on >= time { break }
            if span.off > time { startVoice(pitch: span.pitch, velocity: span.velocity, sequenced: true) }
        }
    }

    private func drainLiveNotes(params: SynthParameters) {
        while let note = liveNotes.pop() {
            if note.isOn {
                startVoice(pitch: note.pitch, velocity: note.velocity, sequenced: false)
            } else {
                releaseVoice(pitch: note.pitch, sequenced: false, params: params)
            }
        }
    }

    @inline(__always)
    private func renderVoices(_ out: UnsafeMutablePointer<Float>, count: Int, params: SynthParameters) {
        guard count > 0 else { return }
        for index in 0..<Self.polyphony where voices[index].isActive {
            voices[index].render(into: out, count: count, params: params)
        }
    }

    private func startVoice(pitch: UInt8, velocity: UInt8, sequenced: Bool) {
        voiceOrder += 1
        voices[allocateVoiceIndex()].start(pitch: pitch, velocity: velocity, sequenced: sequenced,
                                           order: voiceOrder, sampleRate: sampleRate)
    }

    /// Free voice first; otherwise steal the oldest released voice, then the oldest voice.
    private func allocateVoiceIndex() -> Int {
        var oldestReleased = -1, oldest = 0
        for index in 0..<Self.polyphony {
            let voice = voices[index]
            if !voice.isActive { return index }
            if voice.isReleased,
               oldestReleased < 0 || voice.startOrder < voices[oldestReleased].startOrder {
                oldestReleased = index
            }
            if voice.startOrder < voices[oldest].startOrder { oldest = index }
        }
        return oldestReleased >= 0 ? oldestReleased : oldest
    }

    /// Releases the oldest held voice with this pitch and source.
    private func releaseVoice(pitch: UInt8, sequenced: Bool, params: SynthParameters) {
        var target = -1
        for index in 0..<Self.polyphony {
            let voice = voices[index]
            guard voice.isActive, !voice.isReleased, voice.pitch == pitch, voice.isSequenced == sequenced else { continue }
            if target < 0 || voice.startOrder < voices[target].startOrder { target = index }
        }
        if target >= 0 { voices[target].release(params: params) }
    }

    private func releaseSequencedVoices(params: SynthParameters) {
        for index in 0..<Self.polyphony where voices[index].isActive && voices[index].isSequenced {
            voices[index].release(params: params)
        }
    }
}
