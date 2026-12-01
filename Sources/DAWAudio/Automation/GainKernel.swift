import AVFoundation
import DAWCore

/// What a gain stage applies: static or automated gain, balance pan and mute. Immutable;
/// published to the render thread through a `SnapshotBox`.
///
/// Used for track and bus faders (volume, pan, mute), the master fader and sends (level).
final class GainProgram: @unchecked Sendable {
    /// Linear gain when there is no gain lane.
    let gain: Double
    /// Scale applied to a gain lane's normalised value (2: 0...1 ↔ 0...2).
    let laneGainScale: Double
    /// -1...1 when there is no pan lane.
    let pan: Double
    /// Muted when there is no mute lane.
    let isMuted: Bool
    /// Always silent (another track is soloed).
    let isSilenced: Bool
    let curves: CurvePoints
    let gainLane: CurveRange
    let panLane: CurveRange
    let muteLane: CurveRange

    init(gain: Double = 1, pan: Double = 0, isMuted: Bool = false, isSilenced: Bool = false,
         gainLane: AutomationLane? = nil, panLane: AutomationLane? = nil, muteLane: AutomationLane? = nil,
         laneGainScale: Double = 2, tempo: TempoMap? = nil) {
        self.gain = gain.isFinite ? min(max(gain, 0), 2) : 1
        self.pan = pan.isFinite ? min(max(pan, -1), 1) : 0
        self.isMuted = isMuted
        self.isSilenced = isSilenced
        self.laneGainScale = laneGainScale
        var builder = CurveBuilder()
        if let tempo {
            self.gainLane = builder.add(gainLane, tempo: tempo)
            self.panLane = builder.add(panLane, tempo: tempo)
            self.muteLane = builder.add(muteLane, tempo: tempo)
        } else {
            self.gainLane = CurveRange(); self.panLane = CurveRange(); self.muteLane = CurveRange()
        }
        curves = builder.build()
    }

    deinit { curves.deallocate() }

    static let unity = GainProgram()

    var isAutomated: Bool { !gainLane.isEmpty || !panLane.isEmpty || !muteLane.isEmpty }

    /// Left/right gains at a timeline sample. Allocation free.
    @inline(__always)
    func gains(at sample: Int64) -> (left: Float, right: Float) {
        if isSilenced { return (0, 0) }
        let muted = muteLane.isEmpty ? isMuted : curves.value(muteLane, at: sample) >= 0.5
        if muted { return (0, 0) }
        let gain = gainLane.isEmpty ? self.gain : min(max(curves.value(gainLane, at: sample), 0), 1) * laneGainScale
        let pan = panLane.isEmpty ? self.pan : min(max(curves.value(panLane, at: sample), 0), 1) * 2 - 1
        return (Float(gain * (pan > 0 ? 1 - pan : 1)), Float(gain * (pan < 0 ? 1 + pan : 1)))
    }
}

/// Render-thread gain stage (fader, send or master). Automation is evaluated per sub-block of
/// at most `subBlockFrames` frames at the sub-block's end position and ramped linearly across
/// it, so values land exactly on sub-block boundaries and changes never click.
///
/// Before pulling its input it also runs its strip's effect automation (`effects`).
final class GainKernel: DSPKernel, @unchecked Sendable {
    static let subBlockFrames = 256

    private(set) var program = SnapshotBox<GainProgram>(.unity)
    private(set) var transport = SnapshotBox<TransportPlan>(TransportPlan())
    private(set) var effects: SnapshotBox<EffectAutomationProgram>?
    // Render-thread state.
    private var currentLeft: Float = -1
    private var currentRight: Float = -1

    /// Main thread, before the node is connected.
    func configure(program: SnapshotBox<GainProgram>, transport: SnapshotBox<TransportPlan>,
                   effects: SnapshotBox<EffectAutomationProgram>?) {
        self.program = program
        self.transport = transport
        self.effects = effects
    }

    func prepare(sampleRate: Double, channelCount: Int, maximumFrames: Int) { reset() }

    func reset() { currentLeft = -1; currentRight = -1 }

    func willRender(sampleTime: Int64, frameCount: Int) {
        guard let effects else { return }
        transport.withCurrent { plan in
            effects.withCurrent { $0.apply(at: Self.timeline(plan, engineTime: sampleTime)) }
        }
    }

    @inline(__always)
    static func timeline(_ plan: TransportPlan, engineTime: Int64) -> Int64 {
        guard plan.isPlaying, engineTime > plan.anchor else { return plan.startPosition }
        return plan.timeline(atElapsed: engineTime - plan.anchor)
    }

    func process(input: UnsafeMutableAudioBufferListPointer, output: UnsafeMutableAudioBufferListPointer,
                 channels: Int, frames: Int, sampleTime: Int64) {
        program.withCurrent { program in
            transport.withCurrent { plan in
                render(program: program, plan: plan, input: input, output: output, channels: channels,
                       frames: frames, sampleTime: sampleTime)
            }
        }
    }

    private func render(program: GainProgram, plan: TransportPlan, input: UnsafeMutableAudioBufferListPointer,
                        output: UnsafeMutableAudioBufferListPointer, channels: Int, frames: Int, sampleTime: Int64) {
        var offset = 0
        while offset < frames {
            let count = min(Self.subBlockFrames, frames - offset)
            let end = Self.timeline(plan, engineTime: sampleTime + Int64(offset + count))
            let target = program.gains(at: end)
            if currentLeft < 0 { currentLeft = target.left; currentRight = target.right }
            let stepLeft = (target.left - currentLeft) / Float(count)
            let stepRight = (target.right - currentRight) / Float(count)
            for channel in 0..<channels {
                guard let source = input[channel].mData?.assumingMemoryBound(to: Float.self),
                      let destination = output[channel].mData?.assumingMemoryBound(to: Float.self) else { continue }
                let isRight = channel % 2 == 1
                var gain = isRight ? currentRight : currentLeft
                let step = isRight ? stepRight : stepLeft
                for frame in offset..<(offset + count) {
                    gain += step
                    destination[frame] = source[frame] * gain
                }
            }
            currentLeft = target.left
            currentRight = target.right
            offset += count
        }
    }
}

/// A gain stage node plus its program box.
final class GainStage {
    let node: AVAudioUnitEffect
    let program = SnapshotBox<GainProgram>(.unity)

    init(transport: SnapshotBox<TransportPlan>, effects: SnapshotBox<EffectAutomationProgram>? = nil) {
        node = KernelAudioUnit.makeNode(.gain)
        (KernelAudioUnit.kernel(of: node) as? GainKernel)?.configure(program: program, transport: transport, effects: effects)
    }

    /// Publishes a new program (main thread).
    func set(_ new: GainProgram) { program.publish(new) }

    var current: GainProgram { program.value }
}
