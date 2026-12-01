import AVFoundation
import DAWCore

/// A live note or controller request from the main thread (on-screen keyboard, MIDI input, audition).
struct LiveNote {
    var pitch: UInt8
    var velocity: UInt8
    var isOn: Bool
    /// `.none` for notes.
    var controller: SynthController = .none
    var value: Float = 0
}

/// Sustain, modulation and pitch bend of one note source (sequenced or live). Render thread.
struct ControllerState {
    var sustain = false
    var modulation: Float = 0
    var bend: Float = 0
    var pitchScale: Double = 1

    mutating func set(_ controller: SynthController, _ value: Float) {
        switch controller {
        case .sustain: sustain = value >= 0.5
        case .modulation: modulation = value
        case .pitchBend:
            bend = value
            pitchScale = SynthParameters.pitchScale(bend: value)
        case .none: break
        }
    }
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
    private var sequencedControls = ControllerState()
    private var liveControls = ControllerState()
    private var sequencedParams = SynthParameters(patch: SynthPatch(), sampleRate: 48_000)
    private var liveParams = SynthParameters(patch: SynthPatch(), sampleRate: 48_000)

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
        sequencedParams = SynthParameters(patch: program.patch, sampleRate: sampleRate, modulation: sequencedControls.modulation)
        liveParams = SynthParameters(patch: program.patch, sampleRate: sampleRate, modulation: liveControls.modulation)
        drainLiveNotes(patch: program.patch)

        if plan.generation != lastGeneration || (wasPlaying && !plan.isPlaying) {
            releaseSequencedVoices(program: program)
            lastGeneration = plan.generation
        }
        wasPlaying = plan.isPlaying
        // An edited program may have dropped the note-offs of sounding notes: release them
        // and re-chase whatever is still held in the new program.
        let programID = ObjectIdentifier(program)
        var needsChase = false
        if programID != lastProgram {
            if lastProgram != nil {
                releaseSequencedVoices(program: program)
                needsChase = true
            }
            lastProgram = programID
        }

        var cursor = 0
        for chunk in PlaybackChunks(plan: plan, blockStart: blockStart, frameCount: frameCount) {
            renderVoices(out + cursor, count: chunk.frameOffset - cursor)
            cursor = chunk.frameOffset
            if chunk.startsAtLoop { releaseSequencedVoices(program: program) }
            if chunk.startsAtLoop || chunk.startsPlayback || needsChase {
                chaseControllers(program: program, at: chunk.timelineStart)
                chaseNotes(program: program, at: chunk.timelineStart)
                needsChase = false
            }

            let chunkEnd = chunk.timelineStart + Int64(chunk.frameCount)
            var index = program.firstEventIndex(atOrAfter: chunk.timelineStart)
            while index < program.eventCount, program.events[index].time < chunkEnd {
                let event = program.events[index]
                let offset = chunk.frameOffset + Int(event.time - chunk.timelineStart)
                renderVoices(out + cursor, count: offset - cursor)
                cursor = offset
                if !event.isNote {
                    applyController(event.controller, event.value, sequenced: true, patch: program.patch)
                } else if event.isOn {
                    startVoice(pitch: event.pitch, velocity: event.velocity, sequenced: true)
                } else {
                    releaseVoice(pitch: event.pitch, sequenced: true)
                }
                index += 1
            }
            renderVoices(out + cursor, count: chunk.frameOffset + chunk.frameCount - cursor)
            cursor = chunk.frameOffset + chunk.frameCount
        }
        renderVoices(out + cursor, count: frameCount - cursor)
    }

    /// Starts notes that began before `time` and are still held at it (linear scan, no allocation).
    private func chaseNotes(program: SynthProgram, at time: Int64) {
        for index in 0..<program.spanCount {
            let span = program.spans[index]
            if span.on >= time { break }
            if span.off > time { startVoice(pitch: span.pitch, velocity: span.velocity, sequenced: true) }
        }
    }

    /// Restores the sequenced controllers to their last values before `time` (backward scan).
    private func chaseControllers(program: SynthProgram, at time: Int64) {
        var state = ControllerState()
        var found: (sustain: Bool, modulation: Bool, bend: Bool) = (false, false, false)
        var index = program.firstEventIndex(atOrAfter: time) - 1
        while index >= 0, !(found.sustain && found.modulation && found.bend) {
            let event = program.events[index]
            switch event.controller {
            case .sustain where !found.sustain: state.set(.sustain, event.value); found.sustain = true
            case .modulation where !found.modulation: state.set(.modulation, event.value); found.modulation = true
            case .pitchBend where !found.bend: state.set(.pitchBend, event.value); found.bend = true
            default: break
            }
            index -= 1
        }
        sequencedControls = state
        sequencedParams = SynthParameters(patch: program.patch, sampleRate: sampleRate, modulation: state.modulation)
    }

    private func applyController(_ controller: SynthController, _ value: Float, sequenced: Bool, patch: SynthPatch) {
        if sequenced { sequencedControls.set(controller, value) } else { liveControls.set(controller, value) }
        let state = sequenced ? sequencedControls : liveControls
        switch controller {
        case .sustain where !state.sustain:
            for index in 0..<Self.polyphony where voices[index].isActive && voices[index].isSequenced == sequenced
                && voices[index].isSustained {
                voices[index].release(params: sequenced ? sequencedParams : liveParams)
            }
        case .modulation:
            let params = SynthParameters(patch: patch, sampleRate: sampleRate, modulation: state.modulation)
            if sequenced { sequencedParams = params } else { liveParams = params }
        default:
            break
        }
    }

    private func drainLiveNotes(patch: SynthPatch) {
        while let note = liveNotes.pop() {
            if note.controller != .none {
                applyController(note.controller, note.value, sequenced: false, patch: patch)
            } else if note.isOn {
                startVoice(pitch: note.pitch, velocity: note.velocity, sequenced: false)
            } else {
                releaseVoice(pitch: note.pitch, sequenced: false)
            }
        }
    }

    @inline(__always)
    private func renderVoices(_ out: UnsafeMutablePointer<Float>, count: Int) {
        guard count > 0 else { return }
        for index in 0..<Self.polyphony where voices[index].isActive {
            if voices[index].isSequenced {
                voices[index].render(into: out, count: count, params: sequencedParams, pitchScale: sequencedControls.pitchScale)
            } else {
                voices[index].render(into: out, count: count, params: liveParams, pitchScale: liveControls.pitchScale)
            }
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

    /// Releases the oldest held voice with this pitch and source; with the sustain pedal down
    /// the voice keeps sounding until the pedal lifts.
    private func releaseVoice(pitch: UInt8, sequenced: Bool) {
        var target = -1
        for index in 0..<Self.polyphony {
            let voice = voices[index]
            guard voice.isActive, !voice.isReleased, !voice.isSustained, voice.pitch == pitch,
                  voice.isSequenced == sequenced else { continue }
            if target < 0 || voice.startOrder < voices[target].startOrder { target = index }
        }
        guard target >= 0 else { return }
        if (sequenced ? sequencedControls : liveControls).sustain {
            voices[target].isSustained = true
        } else {
            voices[target].release(params: sequenced ? sequencedParams : liveParams)
        }
    }

    /// Releases every sequenced voice (also pedal-held ones) and resets the sequenced controllers.
    private func releaseSequencedVoices(program: SynthProgram) {
        sequencedControls = ControllerState()
        sequencedParams = SynthParameters(patch: program.patch, sampleRate: sampleRate)
        for index in 0..<Self.polyphony where voices[index].isActive && voices[index].isSequenced {
            voices[index].release(params: sequencedParams)
        }
    }
}
