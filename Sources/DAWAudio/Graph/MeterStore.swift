import AVFoundation
import DAWCore

/// Holds the latest stereo peak for one bus. Written by a tap thread, read by the UI, lock free.
final class MeterSlot: @unchecked Sendable {
    let peaks = AtomicFloatPair()

    var level: MeterLevel {
        let (left, right) = peaks.load()
        return MeterLevel(peakLeft: left, peakRight: right)
    }

    /// Installs a peak tap on `node`'s output bus 0.
    func install(on node: AVAudioNode, bufferSize: AVAudioFrameCount = 1024) {
        node.installTap(onBus: 0, bufferSize: bufferSize, format: nil) { [weak self] buffer, _ in
            self?.measure(buffer)
        }
    }

    func measure(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        var left: Float = 0, right: Float = 0
        for frame in 0..<frames {
            left = max(left, abs(data[0][frame]))
            right = max(right, abs(data[min(1, channels - 1)][frame]))
        }
        peaks.store(left, right)
    }

    func reset() { peaks.store(0, 0) }
}
