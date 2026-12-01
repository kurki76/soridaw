import AVFoundation
import DAWCore

/// Multichannel ring of live input samples. One writer (the input device's I/O thread),
/// any number of readers (monitor render blocks, the recording writer, meters). Lock free,
/// no allocation after init.
///
/// Readers keep their own absolute frame index and must stay within `capacity` frames of
/// `written`; frames older than that have been overwritten.
final class InputRing: @unchecked Sendable {
    let channelCount: Int
    let sampleRate: Double
    let capacity: Int
    private let mask: Int
    private let storage: UnsafeMutablePointer<Float>
    /// Total frames ever written (the next absolute frame index).
    let written = AtomicInt64(0)
    /// Latest block peak per channel (Float bit patterns).
    private let peaks: [AtomicInt64]
    // (frame index, host time) of the latest block, published with a sequence lock.
    private let stampSequence = AtomicInt64(0)
    private let stampFrame = AtomicInt64(0)
    private let stampHost = AtomicInt64(0)

    /// An empty ring (no input): readers see zero channels.
    static let silent = InputRing(channelCount: 0, sampleRate: 48_000, minimumCapacity: 1)

    init(channelCount: Int, sampleRate: Double, minimumCapacity: Int = 1 << 17) {
        self.channelCount = max(0, channelCount)
        self.sampleRate = sampleRate > 0 ? sampleRate : 48_000
        var size = 1
        while size < minimumCapacity { size <<= 1 }
        capacity = size
        mask = size - 1
        let total = max(1, self.channelCount * size)
        storage = UnsafeMutablePointer<Float>.allocate(capacity: total)
        storage.initialize(repeating: 0, count: total)
        peaks = (0..<self.channelCount).map { _ in AtomicInt64(0) }
    }

    deinit { storage.deallocate() }

    // MARK: Writer (input I/O thread)

    /// Appends `frames` frames from non-interleaved float buffers (one per channel).
    func write(_ list: UnsafeMutableAudioBufferListPointer, frames: Int, hostTime: UInt64) {
        let start = written.load()
        for channel in 0..<min(channelCount, list.count) {
            guard let source = list[channel].mData?.assumingMemoryBound(to: Float.self) else { continue }
            let base = storage + channel * capacity
            var peak: Float = 0
            var index = Int(start) & mask
            for frame in 0..<frames {
                let value = source[frame]
                base[index] = value
                peak = max(peak, abs(value))
                index = (index + 1) & mask
            }
            peaks[channel].store(Int64(peak.bitPattern))
        }
        if hostTime != 0 { publishStamp(frame: start, hostTime: hostTime) }
        written.store(start + Int64(frames))
    }

    private func publishStamp(frame: Int64, hostTime: UInt64) {
        let sequence = stampSequence.load()
        stampSequence.store(sequence + 1)
        stampFrame.store(frame)
        stampHost.store(Int64(bitPattern: hostTime))
        stampSequence.store(sequence + 2)
    }

    // MARK: Readers

    /// Sample at an absolute frame index (caller keeps the index inside the valid window).
    @inline(__always)
    func sample(channel: Int, frame: Int64) -> Float {
        storage[channel * capacity + (Int(frame) & mask)]
    }

    /// Latest block peak of a channel (0 for channels the device does not have).
    func peak(channel: Int) -> Float {
        guard channel >= 0, channel < channelCount else { return 0 }
        return Float(bitPattern: UInt32(truncatingIfNeeded: peaks[channel].load()))
    }

    func resetPeaks() { for peak in peaks { peak.store(0) } }

    /// Latest (frame index, host time) pair, nil before the first stamped block.
    func latestStamp() -> (frame: Int64, hostTime: UInt64)? {
        for _ in 0..<64 {
            let before = stampSequence.load()
            if before & 1 == 1 { continue }
            let frame = stampFrame.load(), host = stampHost.load()
            if stampSequence.load() == before {
                return before == 0 || host == 0 ? nil : (frame, UInt64(bitPattern: host))
            }
        }
        return nil
    }

    /// Host time at which absolute frame `frame` was captured, from the latest stamp.
    func hostTime(ofFrame frame: Int64) -> UInt64? {
        guard let stamp = latestStamp() else { return nil }
        let seconds = AVAudioTime.seconds(forHostTime: stamp.hostTime) + Double(frame - stamp.frame) / sampleRate
        return seconds > 0 ? AVAudioTime.hostTime(forSeconds: seconds) : nil
    }

    /// Copies frames `[from, from + count)` of the given device channels into a new buffer.
    /// Not for the render thread (allocates).
    func copy(from: Int64, count: Int, channels: [Int]) -> AVAudioPCMBuffer? {
        guard count > 0, !channels.isEmpty,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                         channels: AVAudioChannelCount(channels.count), interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let destination = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        for (index, channel) in channels.enumerated() {
            let out = destination[index]
            guard channel < channelCount else {
                out.update(repeating: 0, count: count)
                continue
            }
            for frame in 0..<count { out[frame] = sample(channel: channel, frame: from + Int64(frame)) }
        }
        return buffer
    }
}

/// Which device channels a track uses (pure).
enum InputChannels {
    /// Mono: `[first]`; stereo: `[first, first + 1]`. Out of range falls back to channel 0
    /// (stereo on a one-channel device duplicates channel 0).
    static func resolve(_ input: TrackInput, deviceChannels: Int) -> [Int] {
        let (left, right) = pair(firstChannel: input.firstChannel, isStereo: input.isStereo, deviceChannels: deviceChannels)
        return input.isStereo ? [left, right] : [left]
    }

    /// (left, right) device channels; mono uses one channel for both. Allocation free.
    @inline(__always)
    static func pair(firstChannel: Int, isStereo: Bool, deviceChannels: Int) -> (Int, Int) {
        if isStereo {
            if firstChannel >= 0, firstChannel + 1 < deviceChannels { return (firstChannel, firstChannel + 1) }
            return deviceChannels >= 2 ? (0, 1) : (0, 0)
        }
        let channel = firstChannel >= 0 && firstChannel < deviceChannels ? firstChannel : 0
        return (channel, channel)
    }
}
