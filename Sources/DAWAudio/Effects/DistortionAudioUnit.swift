import AVFoundation
import AudioToolbox

/// Distortion settings shared between the main thread (writer) and the render thread (reader).
/// Each value is published as a Double bit pattern in its own atomic word.
final class DistortionSettings: @unchecked Sendable {
    private let driveGain = AtomicInt64(Int64(bitPattern: 1.0.bitPattern))
    private let toneHz = AtomicInt64(Int64(bitPattern: 12_000.0.bitPattern))
    private let mix = AtomicInt64(Int64(bitPattern: 1.0.bitPattern))
    private let outputGain = AtomicInt64(Int64(bitPattern: 1.0.bitPattern))
    let isBypassed = AtomicInt64(0)

    /// Main thread.
    func apply(driveDB: Double, toneHz tone: Double, mix wet: Double, outputDB: Double) {
        driveGain.store(Self.bits(EffectMapping.decibelsToGain(driveDB)))
        toneHz.store(Self.bits(tone))
        mix.store(Self.bits(min(max(wet, 0), 1)))
        outputGain.store(Self.bits(EffectMapping.decibelsToGain(outputDB)))
    }

    @inline(__always) var currentDriveGain: Double { Self.value(driveGain) }
    @inline(__always) var currentToneHz: Double { Self.value(toneHz) }
    @inline(__always) var currentMix: Double { Self.value(mix) }
    @inline(__always) var currentOutputGain: Double { Self.value(outputGain) }

    @inline(__always) private static func bits(_ value: Double) -> Int64 { Int64(bitPattern: value.bitPattern) }
    @inline(__always) private static func value(_ atomic: AtomicInt64) -> Double {
        Double(bitPattern: UInt64(bitPattern: atomic.load()))
    }
}

/// Render-thread DSP for the distortion: soft clip after an input gain (drive), a 2-pole
/// low-pass on the distorted signal (tone), a dry/wet mix and an output gain.
///
/// All memory is allocated in `prepare` (outside rendering); `render` neither allocates nor locks.
final class DistortionKernel: @unchecked Sendable {
    static let maximumChannels = 8
    /// One-pole smoothing time for gain changes, avoiding zipper noise.
    static let smoothingSeconds = 0.01

    let settings: DistortionSettings
    private var sampleRate = 48_000.0
    private var channelCount = 2
    /// Pull buffers: a buffer list and one float array per channel, both owned by the kernel.
    private var inputList: UnsafeMutableAudioBufferListPointer?
    private var inputStorage: UnsafeMutablePointer<Float>?
    private var maximumFrames: AVAudioFrameCount = 0
    // Biquad low-pass state and coefficients.
    private let z1 = UnsafeMutablePointer<Double>.allocate(capacity: maximumChannels)
    private let z2 = UnsafeMutablePointer<Double>.allocate(capacity: maximumChannels)
    private var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    private var coefficientsHz = -1.0
    // Smoothed gains.
    private var smoothDrive = 1.0, smoothMix = 1.0, smoothOutput = 1.0
    private var smoothing = 0.0

    init(settings: DistortionSettings) {
        self.settings = settings
        z1.initialize(repeating: 0, count: Self.maximumChannels)
        z2.initialize(repeating: 0, count: Self.maximumChannels)
    }

    deinit {
        releaseBuffers()
        z1.deallocate()
        z2.deallocate()
    }

    private func releaseBuffers() {
        inputStorage?.deallocate()
        inputList?.unsafeMutablePointer.deallocate()
        inputStorage = nil
        inputList = nil
    }

    /// Outside rendering (allocateRenderResources).
    func prepare(format: AVAudioFormat, maximumFrames: AVAudioFrameCount) {
        sampleRate = format.sampleRate
        channelCount = min(Int(format.channelCount), Self.maximumChannels)
        releaseBuffers()
        self.maximumFrames = maximumFrames
        let storage = UnsafeMutablePointer<Float>.allocate(capacity: channelCount * Int(maximumFrames))
        storage.initialize(repeating: 0, count: channelCount * Int(maximumFrames))
        let list = AudioBufferList.allocate(maximumBuffers: channelCount)
        for channel in 0..<channelCount {
            list[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 0,
                                        mData: UnsafeMutableRawPointer(storage + channel * Int(maximumFrames)))
        }
        inputStorage = storage
        inputList = list
        smoothing = 1 - exp(-1 / (Self.smoothingSeconds * sampleRate))
        reset()
    }

    func reset() {
        for channel in 0..<Self.maximumChannels { z1[channel] = 0; z2[channel] = 0 }
        coefficientsHz = -1
        smoothDrive = settings.currentDriveGain
        smoothMix = settings.currentMix
        smoothOutput = settings.currentOutputGain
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

    // MARK: Render thread

    func render(frameCount: AUAudioFrameCount, timestamp: UnsafePointer<AudioTimeStamp>,
                output outputData: UnsafeMutablePointer<AudioBufferList>,
                pullInput: AURenderPullInputBlock?) -> AUAudioUnitStatus {
        guard let pullInput, let inputList, let inputStorage, frameCount <= maximumFrames else {
            return kAudioUnitErr_NoConnection
        }
        let byteSize = frameCount * UInt32(MemoryLayout<Float>.size)
        for index in 0..<inputList.count {
            inputList[index].mData = UnsafeMutableRawPointer(inputStorage + index * Int(maximumFrames))
            inputList[index].mDataByteSize = byteSize
        }
        var pullFlags = AudioUnitRenderActionFlags()
        let status = pullInput(&pullFlags, timestamp, frameCount, 0, inputList.unsafeMutablePointer)
        guard status == noErr else { return status }

        let outputList = UnsafeMutableAudioBufferListPointer(outputData)
        for index in 0..<outputList.count where outputList[index].mData == nil {
            outputList[index].mData = inputList[min(index, inputList.count - 1)].mData
        }
        for index in 0..<outputList.count { outputList[index].mDataByteSize = byteSize }

        let frames = Int(frameCount)
        let channels = min(outputList.count, inputList.count, channelCount)
        if settings.isBypassed.load() != 0 {
            for channel in 0..<channels {
                copy(from: inputList[channel], to: outputList[channel], frames: frames)
            }
            return noErr
        }
        process(input: inputList, output: outputList, channels: channels, frames: frames)
        return noErr
    }

    private func copy(from source: AudioBuffer, to destination: AudioBuffer, frames: Int) {
        guard let input = source.mData, let output = destination.mData, input != output else { return }
        output.assumingMemoryBound(to: Float.self).update(from: input.assumingMemoryBound(to: Float.self), count: frames)
    }

    private func process(input: UnsafeMutableAudioBufferListPointer, output: UnsafeMutableAudioBufferListPointer,
                         channels: Int, frames: Int) {
        let tone = settings.currentToneHz
        if tone != coefficientsHz { updateCoefficients(tone) }
        let targetDrive = settings.currentDriveGain
        let targetMix = settings.currentMix
        let targetOutput = settings.currentOutputGain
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

/// In-process Audio Unit (AUv3) wrapping `DistortionKernel`, hosted with `AVAudioUnitEffect`.
final class DistortionAudioUnit: AUAudioUnit {
    static let componentDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: fourCharCode("sdst"),
        componentManufacturer: fourCharCode("Sori"),
        componentFlags: 0, componentFlagsMask: 0)

    private static let registration: Void = {
        AUAudioUnit.registerSubclass(DistortionAudioUnit.self, as: componentDescription,
                                     name: "SoriDAW: Distortion", version: 1)
    }()

    /// Creates an `AVAudioUnitEffect` hosting a new instance.
    static func makeNode() -> AVAudioUnitEffect {
        _ = registration
        return AVAudioUnitEffect(audioComponentDescription: componentDescription)
    }

    let settings = DistortionSettings()
    private let kernel: DistortionKernel
    private var inputBus: AUAudioUnitBus
    private var outputBus: AUAudioUnitBus
    private var inputBusArray: AUAudioUnitBusArray!
    private var outputBusArray: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        inputBus = try AUAudioUnitBus(format: format)
        outputBus = try AUAudioUnitBus(format: format)
        kernel = DistortionKernel(settings: settings)
        try super.init(componentDescription: componentDescription, options: options)
        inputBus.maximumChannelCount = AUAudioChannelCount(DistortionKernel.maximumChannels)
        outputBus.maximumChannelCount = AUAudioChannelCount(DistortionKernel.maximumChannels)
        inputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [inputBus])
        outputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])
        maximumFramesToRender = 4_096
    }

    override var inputBusses: AUAudioUnitBusArray { inputBusArray }
    override var outputBusses: AUAudioUnitBusArray { outputBusArray }
    override var canProcessInPlace: Bool { true }

    override var shouldBypassEffect: Bool {
        get { settings.isBypassed.load() != 0 }
        set { settings.isBypassed.store(newValue ? 1 : 0) }
    }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        guard inputBus.format.commonFormat == .pcmFormatFloat32, !inputBus.format.isInterleaved,
              inputBus.format.channelCount == outputBus.format.channelCount else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FormatNotSupported))
        }
        kernel.prepare(format: outputBus.format, maximumFrames: maximumFramesToRender)
    }

    override func reset() {
        super.reset()
        kernel.reset()
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let kernel = self.kernel
        return { _, timestamp, frameCount, _, outputData, _, pullInputBlock in
            kernel.render(frameCount: frameCount, timestamp: timestamp, output: outputData, pullInput: pullInputBlock)
        }
    }
}

private func fourCharCode(_ code: String) -> FourCharCode {
    code.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
}
