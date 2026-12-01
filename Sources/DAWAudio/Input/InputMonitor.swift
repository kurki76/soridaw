import AVFoundation
import DAWCore

/// Plays live input into one audio track's strip (before its effects) while the track is
/// record-armed with input monitoring on.
///
/// The render block reads the shared `InputRing` a little behind the writer, converting the
/// device rate to the engine rate by linear interpolation. If the reader drifts out of its
/// window (device clock drift, a new device, a stall) it jumps back to the target delay.
final class InputMonitor: @unchecked Sendable {
    /// Delay behind the newest input frame, in input frames (on top of one render block).
    static let targetLagFrames = 1_024.0
    /// Largest lag tolerated before re-syncing.
    static let maximumLagFrames = 8_192.0

    private let rings: SnapshotBox<InputRing>
    private let outputRate: Double
    // Main thread → render thread settings.
    private let enabled = AtomicInt64(0)
    private let firstChannel = AtomicInt64(0)
    private let stereo = AtomicInt64(0)
    // Render-thread state.
    private var readPosition = -1.0
    private var ringIdentity = 0

    init(rings: SnapshotBox<InputRing>, outputRate: Double) {
        self.rings = rings
        self.outputRate = outputRate
    }

    /// Main thread.
    func configure(isEnabled: Bool, input: TrackInput) {
        firstChannel.store(Int64(input.firstChannel))
        stereo.store(input.isStereo ? 1 : 0)
        enabled.store(isEnabled ? 1 : 0)
    }

    var isEnabled: Bool { enabled.load() != 0 }

    func makeSourceNode(format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, bufferList in
            self.render(frameCount: Int(frameCount), output: UnsafeMutableAudioBufferListPointer(bufferList))
            return noErr
        }
    }

    // MARK: Render thread

    func render(frameCount: Int, output: UnsafeMutableAudioBufferListPointer) {
        guard let left = output.first?.mData?.assumingMemoryBound(to: Float.self) else { return }
        let right = output.count > 1 ? output[1].mData?.assumingMemoryBound(to: Float.self) : nil
        left.update(repeating: 0, count: frameCount)
        right?.update(repeating: 0, count: frameCount)
        guard enabled.load() != 0 else {
            readPosition = -1
            return
        }
        rings.withCurrent { ring in
            guard ring.channelCount > 0 else { return }
            let (leftChannel, rightChannel) = InputChannels.pair(
                firstChannel: Int(firstChannel.load()), isStereo: stereo.load() != 0, deviceChannels: ring.channelCount)
            let step = ring.sampleRate / outputRate
            let needed = Double(frameCount) * step + 2
            let newest = Double(ring.written.load())
            let identity = Int(bitPattern: Unmanaged.passUnretained(ring).toOpaque())
            let lag = newest - readPosition
            if identity != ringIdentity || readPosition < 0 || lag < needed || lag > Self.maximumLagFrames {
                ringIdentity = identity
                readPosition = newest - needed - Self.targetLagFrames
            }
            guard readPosition >= 0 else {
                readPosition = -1 // not enough input yet
                return
            }
            var position = readPosition
            for frame in 0..<frameCount {
                let index = Int64(position)
                let fraction = Float(position - Double(index))
                let a = ring.sample(channel: leftChannel, frame: index)
                let b = ring.sample(channel: leftChannel, frame: index + 1)
                left[frame] = a + (b - a) * fraction
                if let right {
                    let c = ring.sample(channel: rightChannel, frame: index)
                    let d = ring.sample(channel: rightChannel, frame: index + 1)
                    right[frame] = c + (d - c) * fraction
                }
                position += step
            }
            readPosition = position
        }
    }
}
