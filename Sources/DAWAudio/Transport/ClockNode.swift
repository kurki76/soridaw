import AVFoundation

/// Transport clock and metronome. Always connected so it renders every cycle.
///
/// It publishes the engine time it has rendered up to (the basis of `transport.position`)
/// plus an engine-time/host-time pair used to line recordings up with the timeline.
final class ClockCore: @unchecked Sendable {
    static let clickSeconds = 0.03
    static let accentFrequency = 1_760.0
    static let beatFrequency = 1_320.0
    static let accentGain: Float = 0.5
    static let beatGain: Float = 0.3

    let sampleRate: Double
    private let transport: SnapshotBox<TransportPlan>
    /// Engine sample time at the end of the most recently rendered block (-1 = never rendered).
    let renderedUpTo = AtomicInt64(-1)
    private let stampSequence = AtomicInt64(0)
    private let stampSample = AtomicInt64(0)
    private let stampHost = AtomicInt64(0)

    // Render-thread-only click state.
    private var clickRemaining = 0
    private var clickPhase = 0.0
    private var clickIncrement = 0.0
    private var clickGain: Float = 0
    private let clickLength: Int
    private let clickDecay: Float

    init(sampleRate: Double, transport: SnapshotBox<TransportPlan>) {
        self.sampleRate = sampleRate
        self.transport = transport
        clickLength = Int(Self.clickSeconds * sampleRate)
        clickDecay = Float(exp(-6.0 / (Self.clickSeconds * sampleRate)))
    }

    func makeSourceNode(format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, timestamp, frameCount, bufferList in
            let stamp = timestamp.pointee
            let hostTime = stamp.mFlags.contains(.hostTimeValid) ? stamp.mHostTime : 0
            self.render(blockStart: Int64(stamp.mSampleTime), hostTime: hostTime, frameCount: Int(frameCount),
                        output: UnsafeMutableAudioBufferListPointer(bufferList))
            return noErr
        }
    }

    /// Latest (engine sample time, host time) pair. Main thread. Nil before the first render.
    func latestStamp() -> (sample: Int64, hostTime: UInt64)? {
        for _ in 0..<64 {
            let before = stampSequence.load()
            if before & 1 == 1 { continue }
            let sample = stampSample.load(), host = stampHost.load()
            if stampSequence.load() == before {
                return before == 0 || host == 0 ? nil : (sample, UInt64(bitPattern: host))
            }
        }
        return nil
    }

    // MARK: - Render thread

    func render(blockStart: Int64, hostTime: UInt64, frameCount: Int, output: UnsafeMutableAudioBufferListPointer) {
        guard let left = output.first?.mData?.assumingMemoryBound(to: Float.self) else { return }
        left.update(repeating: 0, count: frameCount)
        transport.withCurrent { plan in
            renderClicks(plan: plan, blockStart: blockStart, frameCount: frameCount, out: left)
        }
        for index in 1..<output.count {
            output[index].mData?.assumingMemoryBound(to: Float.self).update(from: left, count: frameCount)
        }
        publishStamp(sample: blockStart, hostTime: hostTime)
        renderedUpTo.store(blockStart + Int64(frameCount))
    }

    private func publishStamp(sample: Int64, hostTime: UInt64) {
        let sequence = stampSequence.load()
        stampSequence.store(sequence + 1)
        stampSample.store(sample)
        stampHost.store(Int64(bitPattern: hostTime))
        stampSequence.store(sequence + 2)
    }

    private func renderClicks(plan: TransportPlan, blockStart: Int64, frameCount: Int, out: UnsafeMutablePointer<Float>) {
        var cursor = 0
        if plan.isPlaying, plan.hasCountIn {
            // Count-in: whole bars of clicks in engine time, ending at the anchor.
            let end = min(blockStart + Int64(frameCount), plan.anchor)
            var beat = max(0, Int64((Double(blockStart - plan.countInStart) / plan.samplesPerBeat).rounded(.down)))
            while countInBeatTime(beat, plan) < blockStart { beat += 1 }
            while countInBeatTime(beat, plan) < end {
                let offset = Int(countInBeatTime(beat, plan) - blockStart)
                renderClick(out + cursor, count: offset - cursor)
                cursor = offset
                startClick(accent: beat % Int64(plan.beatsPerBar) == 0)
                beat += 1
            }
        }
        if plan.isMetronomeOn {
            for chunk in PlaybackChunks(plan: plan, blockStart: blockStart, frameCount: frameCount) {
                let chunkEnd = chunk.timelineStart + Int64(chunk.frameCount)
                var beat = Int64((Double(chunk.timelineStart) / plan.samplesPerBeat).rounded(.down))
                while beatTime(beat, plan) < chunk.timelineStart { beat += 1 }
                while beatTime(beat, plan) < chunkEnd {
                    let offset = chunk.frameOffset + Int(beatTime(beat, plan) - chunk.timelineStart)
                    renderClick(out + cursor, count: offset - cursor)
                    cursor = offset
                    startClick(accent: beat % Int64(plan.beatsPerBar) == 0)
                    beat += 1
                }
            }
        }
        renderClick(out + cursor, count: frameCount - cursor)
    }

    @inline(__always)
    private func countInBeatTime(_ beat: Int64, _ plan: TransportPlan) -> Int64 {
        plan.countInStart + Int64((Double(beat) * plan.samplesPerBeat).rounded())
    }

    @inline(__always)
    private func beatTime(_ beat: Int64, _ plan: TransportPlan) -> Int64 {
        Int64((Double(beat) * plan.samplesPerBeat).rounded())
    }

    private func startClick(accent: Bool) {
        clickRemaining = clickLength
        clickPhase = 0
        clickIncrement = (accent ? Self.accentFrequency : Self.beatFrequency) / sampleRate
        clickGain = accent ? Self.accentGain : Self.beatGain
    }

    private func renderClick(_ out: UnsafeMutablePointer<Float>, count: Int) {
        guard count > 0, clickRemaining > 0 else { return }
        let n = min(count, clickRemaining)
        for i in 0..<n {
            out[i] += Float(sin(2 * Double.pi * clickPhase)) * clickGain
            clickPhase += clickIncrement
            if clickPhase >= 1 { clickPhase -= 1 }
            clickGain *= clickDecay
        }
        clickRemaining -= n
    }
}
