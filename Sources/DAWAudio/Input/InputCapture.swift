import AudioToolbox
import CoreAudio
import DAWCore
import Foundation

/// Captures one input device with its own input-only AUHAL unit into an `InputRing`.
///
/// Kept separate from AVAudioEngine's I/O unit so the input device can differ from the
/// output device and switching inputs never restarts playback.
final class InputCapture {
    let deviceID: AudioDeviceID
    let ring: InputRing
    /// Input-side latency reported by the device, in seconds.
    let inputLatencySeconds: Double
    private let unit: AudioUnit
    private let context: CaptureContext

    /// Opens and starts `deviceID`. Throws `inputDeviceUnavailable` when it cannot be used.
    init(deviceID: AudioDeviceID) throws {
        let name = AudioDeviceCatalog.name(of: deviceID) ?? "Input \(deviceID)"
        let channels = AudioDeviceCatalog.inputChannelCount(of: deviceID)
        guard channels > 0, let sampleRate = AudioDeviceCatalog.nominalSampleRate(of: deviceID) else {
            throw EngineError.inputDeviceUnavailable(name)
        }
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else { throw EngineError.inputDeviceUnavailable(name) }
        var instance: AudioUnit?
        guard AudioComponentInstanceNew(component, &instance) == noErr, let instance else {
            throw EngineError.inputDeviceUnavailable(name)
        }
        unit = instance
        self.deviceID = deviceID
        ring = InputRing(channelCount: channels, sampleRate: sampleRate)
        inputLatencySeconds = Double(AudioDeviceCatalog.inputLatencyFrames(of: deviceID)) / sampleRate
        let maximumFrames = max(Int(AudioDeviceCatalog.bufferFrameSize(of: deviceID) ?? 0) * 2, 8_192)
        context = CaptureContext(unit: instance, ring: ring, channels: channels, maximumFrames: maximumFrames)
        do {
            try configure(channels: channels, sampleRate: sampleRate, maximumFrames: maximumFrames)
        } catch {
            // deinit disposes the unit.
            throw EngineError.inputDeviceUnavailable(name)
        }
    }

    deinit {
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }

    private func configure(channels: Int, sampleRate: Double, maximumFrames: Int) throws {
        var enable: UInt32 = 1, disable: UInt32 = 0
        try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1,
                                       &enable, UInt32(MemoryLayout<UInt32>.size)))
        try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0,
                                       &disable, UInt32(MemoryLayout<UInt32>.size)))
        var device = deviceID
        try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                       &device, UInt32(MemoryLayout<AudioDeviceID>.size)))
        var format = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32, mReserved: 0)
        try check(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1,
                                       &format, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)))
        var frames = UInt32(maximumFrames)
        try check(AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0,
                                       &frames, UInt32(MemoryLayout<UInt32>.size)))
        var callback = AURenderCallbackStruct(inputProc: captureCallback,
                                              inputProcRefCon: Unmanaged.passUnretained(context).toOpaque())
        try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0,
                                       &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)))
        try check(AudioUnitInitialize(unit))
        try check(AudioOutputUnitStart(unit))
    }

    private func check(_ status: OSStatus) throws {
        if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

/// State the I/O-thread callback needs; preallocated so the callback never allocates.
private final class CaptureContext {
    let unit: AudioUnit
    let ring: InputRing
    let maximumFrames: Int
    let list: UnsafeMutableAudioBufferListPointer
    private let storage: UnsafeMutablePointer<Float>

    init(unit: AudioUnit, ring: InputRing, channels: Int, maximumFrames: Int) {
        self.unit = unit
        self.ring = ring
        self.maximumFrames = maximumFrames
        storage = UnsafeMutablePointer<Float>.allocate(capacity: channels * maximumFrames)
        storage.initialize(repeating: 0, count: channels * maximumFrames)
        list = AudioBufferList.allocate(maximumBuffers: channels)
        for channel in 0..<channels {
            list[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 0,
                                        mData: UnsafeMutableRawPointer(storage + channel * maximumFrames))
        }
    }

    deinit {
        storage.deallocate()
        list.unsafeMutablePointer.deallocate()
    }

    /// I/O thread.
    func capture(flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, timestamp: UnsafePointer<AudioTimeStamp>,
                 bus: UInt32, frames: UInt32) -> OSStatus {
        guard Int(frames) <= maximumFrames else { return kAudioUnitErr_TooManyFramesToProcess }
        let byteSize = frames * UInt32(MemoryLayout<Float>.size)
        for channel in 0..<list.count {
            list[channel].mData = UnsafeMutableRawPointer(storage + channel * maximumFrames)
            list[channel].mDataByteSize = byteSize
        }
        let status = AudioUnitRender(unit, flags, timestamp, bus, frames, list.unsafeMutablePointer)
        guard status == noErr else { return status }
        let host = timestamp.pointee.mFlags.contains(.hostTimeValid) ? timestamp.pointee.mHostTime : 0
        ring.write(list, frames: Int(frames), hostTime: host)
        return noErr
    }
}

private func captureCallback(refCon: UnsafeMutableRawPointer, flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                             timestamp: UnsafePointer<AudioTimeStamp>, bus: UInt32, frames: UInt32,
                             data: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
    Unmanaged<CaptureContext>.fromOpaque(refCon).takeUnretainedValue()
        .capture(flags: flags, timestamp: timestamp, bus: bus, frames: frames)
}
