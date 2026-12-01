import AVFoundation

/// Chorus: a delay line per channel whose delay is swept by a sine LFO (right channel 90° later),
/// read with linear interpolation and blended with the dry signal.
///
/// Parameters: rate (Hz), depth (0...1 of the maximum sweep), mix (0 = dry ... 1 = wet).
final class ChorusKernel: ParameterizedKernel, @unchecked Sendable {
    enum Index { static let rate = 0, depth = 1, mix = 2 }
    /// Centre delay and largest sweep either side of it.
    static let baseDelaySeconds = 0.012
    static let maximumSweepSeconds = 0.008
    static let rightPhaseOffset = 0.25

    let parameters = AtomicDoubleArray([0.4, 0.5, 0.5])
    private var sampleRate = 48_000.0
    private var lines: UnsafeMutablePointer<Float>?
    private var lineLength = 0
    private var writeIndex = 0
    private var phase = 0.0
    private var channelCount = 2

    deinit { lines?.deallocate() }

    func prepare(sampleRate: Double, channelCount: Int, maximumFrames: Int) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        lines?.deallocate()
        lineLength = Int(((Self.baseDelaySeconds + Self.maximumSweepSeconds) * sampleRate).rounded(.up)) + 4
        let storage = UnsafeMutablePointer<Float>.allocate(capacity: lineLength * channelCount)
        storage.initialize(repeating: 0, count: lineLength * channelCount)
        lines = storage
        reset()
    }

    func reset() {
        lines?.update(repeating: 0, count: lineLength * channelCount)
        writeIndex = 0
        phase = 0
    }

    func process(input: UnsafeMutableAudioBufferListPointer, output: UnsafeMutableAudioBufferListPointer,
                 channels: Int, frames: Int, sampleTime: Int64) {
        guard let lines else { return }
        let increment = max(parameters[Index.rate], 0) / sampleRate
        let sweep = min(max(parameters[Index.depth], 0), 1) * Self.maximumSweepSeconds * sampleRate
        let base = Self.baseDelaySeconds * sampleRate
        let wet = Float(min(max(parameters[Index.mix], 0), 1))
        let used = min(channels, channelCount)
        let startPhase = phase, startWrite = writeIndex
        for channel in 0..<used {
            guard let source = input[channel].mData?.assumingMemoryBound(to: Float.self),
                  let destination = output[channel].mData?.assumingMemoryBound(to: Float.self) else { continue }
            let line = lines + channel * lineLength
            let offset = channel == 1 ? Self.rightPhaseOffset : 0
            var p = startPhase, w = startWrite
            for frame in 0..<frames {
                let dry = source[frame]
                line[w] = dry
                let delay = base + sweep * sin(2 * Double.pi * (p + offset))
                var read = Double(w) - delay
                if read < 0 { read += Double(lineLength) }
                let index = Int(read)
                let fraction = Float(read - Double(index))
                let next = index + 1 == lineLength ? 0 : index + 1
                let delayed = line[index] + (line[next] - line[index]) * fraction
                destination[frame] = dry * (1 - wet) + delayed * wet
                w += 1
                if w == lineLength { w = 0 }
                p += increment
                if p >= 1 { p -= 1 }
            }
            if channel == used - 1 { phase = p; writeIndex = w }
        }
    }
}

/// Look-ahead brick-wall limiter (stereo linked). The output never exceeds the ceiling:
/// the gain needed by each sample is held over the look-ahead window, released exponentially,
/// then averaged over the window so the gain reaches its minimum smoothly before the peak.
///
/// Parameters: ceiling (linear gain), release (seconds).
final class LimiterKernel: ParameterizedKernel, @unchecked Sendable {
    enum Index { static let ceiling = 0, release = 1 }
    static let lookAheadSeconds = 0.0015

    let parameters = AtomicDoubleArray([0.87, 0.06])
    private var sampleRate = 48_000.0
    private var window = 1
    private var channelCount = 2
    /// Per-channel delay lines, the required-gain window and the envelope window (all `window` long).
    private var delay: UnsafeMutablePointer<Float>?
    private var required: UnsafeMutablePointer<Float>?
    private var envelopes: UnsafeMutablePointer<Float>?
    private var position = 0
    private var envelope: Float = 1
    private var envelopeSum: Double = 0

    deinit { deallocate() }

    private func deallocate() {
        delay?.deallocate(); required?.deallocate(); envelopes?.deallocate()
        delay = nil; required = nil; envelopes = nil
    }

    /// Latency in frames (the look-ahead).
    var latencyFrames: Int { window - 1 }

    func prepare(sampleRate: Double, channelCount: Int, maximumFrames: Int) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        deallocate()
        window = max(2, Int((Self.lookAheadSeconds * sampleRate).rounded()))
        delay = .allocate(capacity: window * channelCount)
        required = .allocate(capacity: window)
        envelopes = .allocate(capacity: window)
        reset()
    }

    func reset() {
        delay?.initialize(repeating: 0, count: window * channelCount)
        required?.initialize(repeating: 1, count: window)
        envelopes?.initialize(repeating: 1, count: window)
        position = 0
        envelope = 1
        envelopeSum = Double(window)
    }

    func process(input: UnsafeMutableAudioBufferListPointer, output: UnsafeMutableAudioBufferListPointer,
                 channels: Int, frames: Int, sampleTime: Int64) {
        guard let delay, let required, let envelopes else { return }
        let ceiling = Float(min(max(parameters[Index.ceiling], 1e-4), 1))
        let release = Float(1 - exp(-1 / (max(parameters[Index.release], 0.001) * sampleRate)))
        let used = min(channels, channelCount)
        for frame in 0..<frames {
            var peak: Float = 0
            for channel in 0..<used {
                if let source = input[channel].mData?.assumingMemoryBound(to: Float.self) {
                    peak = max(peak, abs(source[frame]))
                }
            }
            required[position] = peak > ceiling ? ceiling / peak : 1
            var minimum: Float = 1
            for index in 0..<window { minimum = min(minimum, required[index]) }
            envelope = minimum < envelope ? minimum : envelope + (minimum - envelope) * release
            envelopeSum += Double(envelope - envelopes[position])
            envelopes[position] = envelope
            let gain = Float(envelopeSum / Double(window))
            // The oldest sample in the delay line is `window - 1` frames old.
            let readPosition = position + 1 == window ? 0 : position + 1
            for channel in 0..<used {
                guard let source = input[channel].mData?.assumingMemoryBound(to: Float.self),
                      let destination = output[channel].mData?.assumingMemoryBound(to: Float.self) else { continue }
                let line = delay + channel * window
                line[position] = source[frame]
                let delayed = line[readPosition] * min(gain, 1)
                destination[frame] = min(max(delayed, -ceiling), ceiling)
            }
            position = readPosition
        }
        // Keep the running sum from drifting.
        var sum = 0.0
        for index in 0..<window { sum += Double(envelopes[index]) }
        envelopeSum = sum
    }
}

/// Noise gate (stereo linked): opens when the input peak reaches the threshold, stays open for a
/// short hold, then closes. Gain ramps linearly to 1 over `attack` and to 0 over `release`.
///
/// Parameters: threshold (linear), attack (seconds), release (seconds).
final class GateKernel: ParameterizedKernel, @unchecked Sendable {
    enum Index { static let threshold = 0, attack = 1, release = 2 }
    /// Keeps the gate open between the peaks of low notes.
    static let holdSeconds = 0.02

    let parameters = AtomicDoubleArray([0.0001, 0.002, 0.2])
    private var sampleRate = 48_000.0
    private var gain: Float = 0
    private var holdRemaining = 0

    func prepare(sampleRate: Double, channelCount: Int, maximumFrames: Int) {
        self.sampleRate = sampleRate
        reset()
    }

    func reset() {
        gain = 0
        holdRemaining = 0
    }

    func process(input: UnsafeMutableAudioBufferListPointer, output: UnsafeMutableAudioBufferListPointer,
                 channels: Int, frames: Int, sampleTime: Int64) {
        let threshold = Float(max(parameters[Index.threshold], 0))
        let openStep = Float(1 / max(parameters[Index.attack] * sampleRate, 1))
        let closeStep = Float(1 / max(parameters[Index.release] * sampleRate, 1))
        let hold = Int(Self.holdSeconds * sampleRate)
        for frame in 0..<frames {
            var peak: Float = 0
            for channel in 0..<channels {
                if let source = input[channel].mData?.assumingMemoryBound(to: Float.self) {
                    peak = max(peak, abs(source[frame]))
                }
            }
            if peak >= threshold { holdRemaining = hold }
            if holdRemaining > 0 {
                holdRemaining -= 1
                gain = min(1, gain + openStep)
            } else {
                gain = max(0, gain - closeStep)
            }
            for channel in 0..<channels {
                guard let source = input[channel].mData?.assumingMemoryBound(to: Float.self),
                      let destination = output[channel].mData?.assumingMemoryBound(to: Float.self) else { continue }
                destination[frame] = source[frame] * gain
            }
        }
    }
}
