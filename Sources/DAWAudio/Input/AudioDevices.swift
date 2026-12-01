import CoreAudio
import DAWCore
import Foundation

/// CoreAudio (HAL) queries for input devices.
enum AudioDeviceCatalog {
    static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Every device with at least one input channel. The system default input comes first
    /// (the UI shows `inputDevices.first` as the default while `selectedInputDeviceID` is nil),
    /// the rest keep HAL order.
    static func inputDevices() -> [AudioInputDevice] {
        let devices = allDeviceIDs().compactMap { id -> AudioInputDevice? in
            let channels = inputChannelCount(of: id)
            guard channels > 0, let uid = uid(of: id) else { return nil }
            return AudioInputDevice(id: uid, name: name(of: id) ?? uid, channelCount: channels)
        }
        return defaultFirst(devices, defaultUID: defaultInputDeviceID().flatMap(uid(of:)))
    }

    /// Moves the device with `defaultUID` to the front, keeping the others in order.
    static func defaultFirst(_ devices: [AudioInputDevice], defaultUID: String?) -> [AudioInputDevice] {
        guard let defaultUID, let index = devices.firstIndex(where: { $0.id == defaultUID }) else { return devices }
        var ordered = devices
        ordered.insert(ordered.remove(at: index), at: 0)
        return ordered
    }

    static func allDeviceIDs() -> [AudioDeviceID] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return ids
    }

    static func defaultInputDeviceID() -> AudioDeviceID? {
        var address = address(kAudioHardwarePropertyDefaultInputDevice)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        allDeviceIDs().first { self.uid(of: $0) == uid }
    }

    static func uid(of device: AudioDeviceID) -> String? { stringProperty(kAudioDevicePropertyDeviceUID, of: device) }

    static func name(of device: AudioDeviceID) -> String? { stringProperty(kAudioObjectPropertyName, of: device) }

    static func inputChannelCount(of device: AudioDeviceID) -> Int {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope: kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func nominalSampleRate(of device: AudioDeviceID) -> Double? {
        var address = address(kAudioDevicePropertyNominalSampleRate)
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr, rate > 0 else { return nil }
        return rate
    }

    /// Input-side latency in frames: device latency + safety offset + first stream latency.
    static func inputLatencyFrames(of device: AudioDeviceID) -> UInt32 {
        var total: UInt32 = 0
        for selector in [kAudioDevicePropertyLatency, kAudioDevicePropertySafetyOffset] {
            total += uint32Property(selector, scope: kAudioObjectPropertyScopeInput, of: device) ?? 0
        }
        var address = address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        if AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size >= UInt32(MemoryLayout<AudioStreamID>.size) {
            var streams = [AudioStreamID](repeating: 0, count: Int(size) / MemoryLayout<AudioStreamID>.size)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &streams) == noErr, let first = streams.first {
                total += uint32Property(kAudioStreamPropertyLatency, scope: kAudioObjectPropertyScopeGlobal, of: first) ?? 0
            }
        }
        return total
    }

    static func bufferFrameSize(of device: AudioDeviceID) -> UInt32? {
        uint32Property(kAudioDevicePropertyBufferFrameSize, scope: kAudioObjectPropertyScopeGlobal, of: device)
    }

    private static func uint32Property(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope,
                                       of object: AudioObjectID) -> UInt32? {
        var address = address(selector, scope: scope)
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func stringProperty(_ selector: AudioObjectPropertySelector, of device: AudioDeviceID) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}

/// Calls `onChange` on the main queue when the device list or the default input changes.
final class AudioDeviceObserver {
    private let queue = DispatchQueue.main
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    init(onChange: @escaping @MainActor () -> Void) {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
            var address = AudioDeviceCatalog.address(selector)
            let block: AudioObjectPropertyListenerBlock = { _, _ in
                MainActor.assumeIsolated { onChange() }
            }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block) == noErr {
                listeners.append((address, block))
            }
        }
    }

    deinit {
        for (address, block) in listeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
        }
    }
}
