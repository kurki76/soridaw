import AVFoundation
import AudioToolbox

/// Fixed-size array of Doubles shared between the main thread (writer) and the render thread
/// (reader). Each value is published as its bit pattern in a full-barrier atomic word.
final class AtomicDoubleArray: @unchecked Sendable {
    let count: Int
    private let storage: UnsafeMutablePointer<Int64>

    init(_ values: [Double]) {
        count = values.count
        storage = .allocate(capacity: max(values.count, 1))
        storage.initialize(repeating: 0, count: max(values.count, 1))
        for (index, value) in values.enumerated() { storage[index] = Int64(bitPattern: value.bitPattern) }
    }

    deinit { storage.deallocate() }

    @inline(__always)
    subscript(index: Int) -> Double {
        get { Double(bitPattern: UInt64(bitPattern: OSAtomicAdd64Barrier(0, storage + index))) }
        set { Self.store(newValue, at: storage + index) }
    }

    /// The atomic word of `index` (valid while this array lives).
    func address(_ index: Int) -> UnsafeMutablePointer<Int64> { storage + index }

    @inline(__always)
    static func store(_ value: Double, at word: UnsafeMutablePointer<Int64>) {
        let bits = Int64(bitPattern: value.bitPattern)
        while true {
            let current = word.pointee
            if OSAtomicCompareAndSwap64Barrier(current, bits, word) { return }
        }
    }
}

/// DSP hosted by `KernelAudioUnit`. All memory is allocated in `prepare` (outside rendering);
/// `willRender` and `process` run on the render thread and must neither allocate nor lock.
protocol DSPKernel: AnyObject {
    func prepare(sampleRate: Double, channelCount: Int, maximumFrames: Int)
    func reset()
    /// Called before the unit pulls its input for a render cycle (upstream has not rendered yet).
    func willRender(sampleTime: Int64, frameCount: Int)
    /// Processes `frames` frames; `input` and `output` may share memory.
    func process(input: UnsafeMutableAudioBufferListPointer, output: UnsafeMutableAudioBufferListPointer,
                 channels: Int, frames: Int, sampleTime: Int64)
}

extension DSPKernel {
    func willRender(sampleTime: Int64, frameCount: Int) {}
}

/// Channel-count limit of the in-process units.
enum KernelLimits {
    static let maximumChannels = 8
    static let maximumFrames: AUAudioFrameCount = 4_096
}

/// Pull-input plumbing shared by every in-process unit: owns the input buffers and handles bypass.
final class KernelRenderer: @unchecked Sendable {
    let kernel: DSPKernel
    let isBypassed = AtomicInt64(0)
    private var inputList: UnsafeMutableAudioBufferListPointer?
    private var inputStorage: UnsafeMutablePointer<Float>?
    private var maximumFrames: AUAudioFrameCount = 0
    private var channelCount = 2

    init(kernel: DSPKernel) { self.kernel = kernel }

    deinit { releaseBuffers() }

    private func releaseBuffers() {
        inputStorage?.deallocate()
        inputList?.unsafeMutablePointer.deallocate()
        inputStorage = nil
        inputList = nil
    }

    /// Outside rendering (allocateRenderResources).
    func prepare(format: AVAudioFormat, maximumFrames: AUAudioFrameCount) {
        releaseBuffers()
        channelCount = min(Int(format.channelCount), KernelLimits.maximumChannels)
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
        kernel.prepare(sampleRate: format.sampleRate, channelCount: channelCount, maximumFrames: Int(maximumFrames))
    }

    // MARK: Render thread

    func render(frameCount: AUAudioFrameCount, timestamp: UnsafePointer<AudioTimeStamp>,
                output outputData: UnsafeMutablePointer<AudioBufferList>,
                pullInput: AURenderPullInputBlock?) -> AUAudioUnitStatus {
        guard let pullInput, let inputList, let inputStorage, frameCount <= maximumFrames else {
            return kAudioUnitErr_NoConnection
        }
        let sampleTime = Int64(timestamp.pointee.mSampleTime)
        kernel.willRender(sampleTime: sampleTime, frameCount: Int(frameCount))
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
        if isBypassed.load() != 0 {
            for channel in 0..<channels {
                guard let input = inputList[channel].mData, let output = outputList[channel].mData, input != output else { continue }
                output.assumingMemoryBound(to: Float.self).update(from: input.assumingMemoryBound(to: Float.self), count: frames)
            }
            return noErr
        }
        kernel.process(input: inputList, output: outputList, channels: channels, frames: frames, sampleTime: sampleTime)
        return noErr
    }
}

/// In-process Audio Unit (AUv3) hosting a `DSPKernel`, used through `AVAudioUnitEffect`.
/// One class serves every SoriDAW kernel; the component subtype selects the kernel.
final class KernelAudioUnit: AUAudioUnit {
    enum Kind: String, CaseIterable {
        case distortion = "sdst", chorus = "scho", limiter = "slim", gate = "sgat", gain = "sgan"

        var componentDescription: AudioComponentDescription {
            AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: fourCharCode(rawValue),
                                      componentManufacturer: fourCharCode("Sori"), componentFlags: 0, componentFlagsMask: 0)
        }

        func makeKernel() -> DSPKernel {
            switch self {
            case .distortion: DistortionKernel()
            case .chorus: ChorusKernel()
            case .limiter: LimiterKernel()
            case .gate: GateKernel()
            case .gain: GainKernel()
            }
        }
    }

    private static let registration: Void = {
        for kind in Kind.allCases {
            AUAudioUnit.registerSubclass(KernelAudioUnit.self, as: kind.componentDescription,
                                         name: "SoriDAW: \(kind)", version: 1)
        }
    }()

    /// Creates an `AVAudioUnitEffect` hosting a new instance of `kind`.
    static func makeNode(_ kind: Kind) -> AVAudioUnitEffect {
        _ = registration
        return AVAudioUnitEffect(audioComponentDescription: kind.componentDescription)
    }

    /// The kernel of a node made by `makeNode`.
    static func kernel(of node: AVAudioNode) -> DSPKernel? {
        ((node as? AVAudioUnit)?.auAudioUnit as? KernelAudioUnit)?.renderer.kernel
    }

    let renderer: KernelRenderer
    private var inputBus: AUAudioUnitBus
    private var outputBus: AUAudioUnitBus
    private var inputBusArray: AUAudioUnitBusArray!
    private var outputBusArray: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        inputBus = try AUAudioUnitBus(format: format)
        outputBus = try AUAudioUnitBus(format: format)
        let kind = Kind.allCases.first { $0.componentDescription.componentSubType == componentDescription.componentSubType } ?? .gain
        renderer = KernelRenderer(kernel: kind.makeKernel())
        try super.init(componentDescription: componentDescription, options: options)
        inputBus.maximumChannelCount = AUAudioChannelCount(KernelLimits.maximumChannels)
        outputBus.maximumChannelCount = AUAudioChannelCount(KernelLimits.maximumChannels)
        inputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [inputBus])
        outputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])
        maximumFramesToRender = KernelLimits.maximumFrames
    }

    override var inputBusses: AUAudioUnitBusArray { inputBusArray }
    override var outputBusses: AUAudioUnitBusArray { outputBusArray }
    override var canProcessInPlace: Bool { true }

    override var shouldBypassEffect: Bool {
        get { renderer.isBypassed.load() != 0 }
        set { renderer.isBypassed.store(newValue ? 1 : 0) }
    }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        guard inputBus.format.commonFormat == .pcmFormatFloat32, !inputBus.format.isInterleaved,
              inputBus.format.channelCount == outputBus.format.channelCount else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FormatNotSupported))
        }
        renderer.prepare(format: outputBus.format, maximumFrames: maximumFramesToRender)
    }

    override func reset() {
        super.reset()
        renderer.kernel.reset()
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let renderer = self.renderer
        return { _, timestamp, frameCount, _, outputData, _, pullInputBlock in
            renderer.render(frameCount: frameCount, timestamp: timestamp, output: outputData, pullInput: pullInputBlock)
        }
    }
}

func fourCharCode(_ code: String) -> FourCharCode {
    code.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
}
