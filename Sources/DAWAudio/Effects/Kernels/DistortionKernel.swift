import AVFoundation

/// An effect kernel whose settings are native-unit values in `parameters`, in the order of
/// `EffectMapping.kernelKeys[kind]`.
protocol ParameterizedKernel: DSPKernel {
    var parameters: AtomicDoubleArray { get }
}

/// Distortion: soft clip after an input gain (drive), a 2-pole low-pass on the distorted signal
/// (tone), a dry/wet mix and an output gain. Gains are smoothed over 10 ms.
///
/// Parameters: drive gain (linear), tone (Hz), mix (0...1), output gain (linear).
final class DistortionKernel: ParameterizedKernel, @unchecked Sendable {
    static let smoothingSeconds = 0.01
    enum Index { static let drive = 0, tone = 1, mix = 2, output = 3 }

    let parameters = AtomicDoubleArray([1, 12_000, 1, 1])
    private var sampleRate = 48_000.0
    private let z1 = UnsafeMutablePointer<Double>.allocate(capacity: KernelLimits.maximumChannels)
    private let z2 = UnsafeMutablePointer<Double>.allocate(capacity: KernelLimits.maximumChannels)
    private var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    private var coefficientsHz = -1.0
    private var smoothDrive = 1.0, smoothMix = 1.0, smoothOutput = 1.0
    private var smoothing = 0.0

    init() {
        z1.initialize(repeating: 0, count: KernelLimits.maximumChannels)
        z2.initialize(repeating: 0, count: KernelLimits.maximumChannels)
    }

    deinit {
        z1.deallocate()
        z2.deallocate()
    }

    func prepare(sampleRate: Double, channelCount: Int, maximumFrames: Int) {
        self.sampleRate = sampleRate
        smoothing = 1 - exp(-1 / (Self.smoothingSeconds * sampleRate))
        reset()
    }

    func reset() {
        for channel in 0..<KernelLimits.maximumChannels { z1[channel] = 0; z2[channel] = 0 }
        coefficientsHz = -1
        smoothDrive = parameters[Index.drive]
        smoothMix = parameters[Index.mix]
        smoothOutput = parameters[Index.output]
    }

    /// RBJ low-pass, Q = 1/sqrt(2).
    private func updateCoefficients(_ hz: Double) {
        let frequency = min(max(hz, 10), sampleRate * 0.45)
        let omega = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(omega) / (2 * 0.70710678)
        let cosine = cos(omega)
        let a0 = 1 + alpha
        b0 = (1 - cosine) / 2 / a0
        b1 = (1 - cosine) / a0
        b2 = b0
        a1 = -2 * cosine / a0
        a2 = (1 - alpha) / a0
        coefficientsHz = hz
    }

    func process(input: UnsafeMutableAudioBufferListPointer, output: UnsafeMutableAudioBufferListPointer,
                 channels: Int, frames: Int, sampleTime: Int64) {
        let tone = parameters[Index.tone]
        if tone != coefficientsHz { updateCoefficients(tone) }
        let targetDrive = parameters[Index.drive]
        let targetMix = min(max(parameters[Index.mix], 0), 1)
        let targetOutput = parameters[Index.output]
        let startDrive = smoothDrive, startMix = smoothMix, startOutput = smoothOutput
        for channel in 0..<channels {
            guard let source = input[channel].mData?.assumingMemoryBound(to: Float.self),
                  let destination = output[channel].mData?.assumingMemoryBound(to: Float.self) else { continue }
            var d = startDrive, m = startMix, o = startOutput
            var s1 = z1[channel], s2 = z2[channel]
            for frame in 0..<frames {
                d += (targetDrive - d) * smoothing
                m += (targetMix - m) * smoothing
                o += (targetOutput - o) * smoothing
                let dry = Double(source[frame])
                let shaped = tanh(dry * d)
                // Transposed direct form II.
                let filtered = b0 * shaped + s1
                s1 = b1 * shaped - a1 * filtered + s2
                s2 = b2 * shaped - a2 * filtered
                let mixed: Double = dry * (1 - m) + filtered * m
                destination[frame] = Float(mixed * o)
            }
            z1[channel] = s1; z2[channel] = s2
            if channel == channels - 1 { smoothDrive = d; smoothMix = m; smoothOutput = o }
        }
    }
}
