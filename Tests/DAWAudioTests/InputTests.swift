import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

/// Writes `frames` frames into `ring`, channel `c` sample `n` = `value(c, n)` (n absolute).
private func fill(_ ring: InputRing, frames: Int, block: Int = 512, hostTime: UInt64 = 0,
                  value: (Int, Int64) -> Float) {
    let list = AudioBufferList.allocate(maximumBuffers: ring.channelCount)
    let storage = UnsafeMutablePointer<Float>.allocate(capacity: ring.channelCount * block)
    defer { storage.deallocate(); list.unsafeMutablePointer.deallocate() }
    var done = 0
    while done < frames {
        let count = min(block, frames - done)
        let start = ring.written.load()
        for channel in 0..<ring.channelCount {
            let base = storage + channel * block
            for frame in 0..<count { base[frame] = value(channel, start + Int64(frame)) }
            list[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(count * 4), mData: UnsafeMutableRawPointer(base))
        }
        ring.write(list, frames: count, hostTime: hostTime)
        done += count
    }
}

final class InputChannelTests: XCTestCase {
    func testResolveMonoAndStereoWithFallback() {
        XCTAssertEqual(InputChannels.resolve(TrackInput(), deviceChannels: 2), [0])
        XCTAssertEqual(InputChannels.resolve(TrackInput(firstChannel: 1), deviceChannels: 2), [1])
        XCTAssertEqual(InputChannels.resolve(TrackInput(firstChannel: 5), deviceChannels: 2), [0], "out of range → 0")
        XCTAssertEqual(InputChannels.resolve(TrackInput(firstChannel: -1), deviceChannels: 2), [0])
        XCTAssertEqual(InputChannels.resolve(TrackInput(firstChannel: 2, isStereo: true), deviceChannels: 4), [2, 3])
        XCTAssertEqual(InputChannels.resolve(TrackInput(firstChannel: 3, isStereo: true), deviceChannels: 4), [0, 1],
                       "stereo pair past the last channel → 0/1")
        XCTAssertEqual(InputChannels.resolve(TrackInput(isStereo: true), deviceChannels: 1), [0, 0])
    }
}

final class InputDeviceOrderTests: XCTestCase {
    func testSystemDefaultInputIsListedFirst() {
        let devices = ["a", "b", "c"].map { AudioInputDevice(id: $0, name: $0, channelCount: 2) }
        XCTAssertEqual(AudioDeviceCatalog.defaultFirst(devices, defaultUID: "c").map(\.id), ["c", "a", "b"])
        XCTAssertEqual(AudioDeviceCatalog.defaultFirst(devices, defaultUID: nil).map(\.id), ["a", "b", "c"])
        XCTAssertEqual(AudioDeviceCatalog.defaultFirst(devices, defaultUID: "gone").map(\.id), ["a", "b", "c"])
        if let defaultID = AudioDeviceCatalog.defaultInputDeviceID(), let uid = AudioDeviceCatalog.uid(of: defaultID),
           AudioDeviceCatalog.inputChannelCount(of: defaultID) > 0 {
            XCTAssertEqual(AudioDeviceCatalog.inputDevices().first?.id, uid, "live catalog puts the default first")
        }
    }
}

final class InputRingTests: XCTestCase {
    func testWriteWrapsAndTracksPeaks() {
        let ring = InputRing(channelCount: 2, sampleRate: 48_000, minimumCapacity: 1_000)
        XCTAssertEqual(ring.capacity, 1_024)
        fill(ring, frames: 3_000) { channel, n in channel == 0 ? Float(n) : -Float(n) / 10_000 }
        XCTAssertEqual(ring.written.load(), 3_000)
        XCTAssertEqual(ring.sample(channel: 0, frame: 2_999), 2_999)
        XCTAssertEqual(ring.sample(channel: 1, frame: 2_500), -0.25)
        XCTAssertEqual(ring.peak(channel: 1), 0.2999, accuracy: 1e-6, "peak of the latest block")
        XCTAssertEqual(ring.peak(channel: 7), 0)
    }

    func testHostTimeOfFrame() throws {
        let ring = InputRing(channelCount: 1, sampleRate: 48_000)
        let host = AVAudioTime.hostTime(forSeconds: 100)
        fill(ring, frames: 512, hostTime: host) { _, _ in 0 }
        let later = try XCTUnwrap(ring.hostTime(ofFrame: 48_000))
        XCTAssertEqual(AVAudioTime.seconds(forHostTime: later), 101, accuracy: 1e-6)
    }

    func testTakeWritesMonoOrStereoChannels() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("takes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ring = InputRing(channelCount: 4, sampleRate: 44_100)
        fill(ring, frames: 1_000) { _, _ in 0 } // before the take
        let first = ring.written.load()
        let mono = try AudioTake(trackID: UUID(), url: folder.appendingPathComponent("m.wav"), storedName: "m.wav",
                                 channels: InputChannels.resolve(TrackInput(firstChannel: 2), deviceChannels: 4),
                                 ring: ring, firstFrame: first)
        let stereo = try AudioTake(trackID: UUID(), url: folder.appendingPathComponent("s.wav"), storedName: "s.wav",
                                   channels: InputChannels.resolve(TrackInput(firstChannel: 0, isStereo: true), deviceChannels: 4),
                                   ring: ring, firstFrame: first)
        fill(ring, frames: 3_000) { channel, _ in Float(channel + 1) / 10 }
        mono.drain()
        fill(ring, frames: 1_410) { channel, _ in Float(channel + 1) / 10 }
        XCTAssertEqual(mono.finish().frames, 4_410)
        XCTAssertEqual(stereo.finish().frames, 4_410)

        let monoFile = try AVAudioFile(forReading: folder.appendingPathComponent("m.wav"))
        XCTAssertEqual(monoFile.fileFormat.channelCount, 1)
        XCTAssertEqual(monoFile.fileFormat.sampleRate, 44_100)
        XCTAssertEqual(monoFile.length, 4_410)
        let monoBuffer = AVAudioPCMBuffer(pcmFormat: monoFile.processingFormat, frameCapacity: 4_410)!
        try monoFile.read(into: monoBuffer)
        XCTAssertEqual(monoBuffer.samples()[100], 0.3, accuracy: 1e-5, "device channel 2")

        let stereoFile = try AVAudioFile(forReading: folder.appendingPathComponent("s.wav"))
        XCTAssertEqual(stereoFile.fileFormat.channelCount, 2)
        let stereoBuffer = AVAudioPCMBuffer(pcmFormat: stereoFile.processingFormat, frameCapacity: 4_410)!
        try stereoFile.read(into: stereoBuffer)
        XCTAssertEqual(stereoBuffer.samples(channel: 0)[4_000], 0.1, accuracy: 1e-5)
        XCTAssertEqual(stereoBuffer.samples(channel: 1)[4_000], 0.2, accuracy: 1e-5)
        XCTAssertEqual(stereoFile.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int, 24)
    }
}

final class InputMonitorRenderTests: XCTestCase {
    private func monitoredTrack(monitored: Bool = true, armed: Bool = true, input: TrackInput = TrackInput()) -> Track {
        var track = Track(name: "Mic", kind: .audio)
        track.isRecordArmed = armed
        track.isInputMonitored = monitored
        track.input = input
        return track
    }

    private func render(_ tracks: [Track], ring: InputRing, frames: Tick = ticksPerQuarter / 4) throws -> AVAudioPCMBuffer {
        let rings = SnapshotBox(ring)
        let renderer = try OfflineRenderer(project: Fixture.project(tracks), bundleURL: nil, inputRings: rings)
        // The test ring does not grow while rendering: one big cycle keeps the monitor from re-syncing.
        renderer.cycleFrames = OfflineRenderer.maximumFrameCount
        return try renderer.renderBuffer(from: 0, to: frames)
    }

    private func constantRing() -> InputRing {
        let ring = InputRing(channelCount: 2, sampleRate: 48_000)
        fill(ring, frames: 20_000) { channel, _ in channel == 0 ? 0.25 : 0.5 }
        return ring
    }

    func testArmedMonitoredTrackPlaysInputThroughItsStrip() throws {
        var track = monitoredTrack(input: TrackInput(firstChannel: 1))
        track.volume = 0.5
        let buffer = try render([track], ring: constantRing())
        XCTAssertEqual(buffer.samples(channel: 0)[1_000], 0.25, accuracy: 1e-5, "channel 1 (0.5) at volume 0.5")
        XCTAssertEqual(buffer.samples(channel: 1)[1_000], 0.25, accuracy: 1e-5, "mono input feeds both sides")
    }

    func testStereoInputKeepsChannelsApart() throws {
        let buffer = try render([monitoredTrack(input: TrackInput(firstChannel: 0, isStereo: true))], ring: constantRing())
        XCTAssertEqual(buffer.samples(channel: 0)[1_000], 0.25, accuracy: 1e-5)
        XCTAssertEqual(buffer.samples(channel: 1)[1_000], 0.5, accuracy: 1e-5)
    }

    func testMonitoringNeedsArmAndMonitorFlag() throws {
        for track in [monitoredTrack(monitored: false), monitoredTrack(armed: false)] {
            let buffer = try render([track], ring: constantRing())
            XCTAssertEqual(Analysis.peak(buffer.samples()[...]), 0)
        }
        var muted = monitoredTrack()
        muted.isMuted = true
        XCTAssertEqual(Analysis.peak(try render([muted], ring: constantRing()).samples()[...]), 0, "track mute applies")
    }

    func testMonitorPassesThroughEffects() throws {
        var track = monitoredTrack()
        track.effects = [EffectSlot(kind: .distortion, parameters: ["drive": 0, "mix": 0, "output": 0])] // -24 dB
        let buffer = try render([track], ring: constantRing())
        XCTAssertEqual(buffer.samples()[2_000], 0.25 * Float(pow(10, -24.0 / 20)), accuracy: 1e-4)
    }

    func testMonitorConvertsDeviceRate() throws {
        // 441 Hz at 44.1 kHz input must still be 441 Hz at the 48 kHz engine rate.
        let ring = InputRing(channelCount: 1, sampleRate: 44_100)
        fill(ring, frames: 40_000) { _, n in Float(sin(2 * Double.pi * 441 * Double(n) / 44_100)) * 0.5 }
        let samples = try render([monitoredTrack()], ring: ring).samples()
        XCTAssertEqual(Analysis.frequency(samples[100..<3_900], sampleRate: 48_000), 441, accuracy: 1)
    }

    func testSilentRingRendersSilence() throws {
        XCTAssertEqual(Analysis.peak(try render([monitoredTrack()], ring: InputRing.silent).samples()[...]), 0)
    }
}

@MainActor
final class InputDeviceEngineTests: XCTestCase {
    func testArmedAudioTrackMeterShowsInputLevel() {
        let engine = LiveAudioEngine()
        engine.isInputCaptureEnabled = false
        var track = Track(name: "Mic", kind: .audio)
        track.isRecordArmed = true
        track.input = TrackInput(firstChannel: 1, isStereo: true)
        var project = Fixture.project([track])
        engine.load(project: project, bundleURL: nil)
        let ring = InputRing(channelCount: 3, sampleRate: 48_000)
        fill(ring, frames: 512) { channel, _ in [0.1, 0.4, 0.7][channel] }
        engine.inputRings.publish(ring)
        let level = engine.meter(for: track.id)
        XCTAssertEqual(level.peakLeft, 0.4, accuracy: 1e-6)
        XCTAssertEqual(level.peakRight, 0.7, accuracy: 1e-6)

        project.tracks[0].isRecordArmed = false
        engine.load(project: project, bundleURL: nil)
        XCTAssertEqual(engine.meter(for: track.id), MeterLevel(), "disarmed: track output meter again")
    }

    func testDeviceListAndSelection() throws {
        let engine = LiveAudioEngine()
        engine.isInputCaptureEnabled = false
        XCTAssertEqual(engine.inputDevices, AudioDeviceCatalog.inputDevices())
        XCTAssertNil(engine.selectedInputDeviceID, "follows the system default")
        XCTAssertThrowsError(try engine.selectInputDevice(id: "no-such-device")) {
            guard case EngineError.inputDeviceUnavailable = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertNil(engine.selectedInputDeviceID, "falls back to the default")
        XCTAssertTrue(engine.inputDevices.allSatisfy { $0.channelCount > 0 && !$0.id.isEmpty })

        try XCTSkipIf(engine.inputDevices.isEmpty, "No input devices on this machine")
        let device = engine.inputDevices[0]
        try engine.selectInputDevice(id: device.id)
        XCTAssertEqual(engine.selectedInputDeviceID, device.id)
        try engine.selectInputDevice(id: nil)
        XCTAssertNil(engine.selectedInputDeviceID)
    }

    func testVanishedSelectedDeviceFallsBackAndReports() {
        let engine = LiveAudioEngine()
        engine.isInputCaptureEnabled = false
        var reported: EngineError?
        engine.onError = { reported = $0 }
        engine.selectedInputDeviceID = "unplugged-device"
        engine.handleInputDevicesChange()
        XCTAssertNil(engine.selectedInputDeviceID)
        guard case .inputDeviceUnavailable("unplugged-device")? = reported else { return XCTFail("\(String(describing: reported))") }
    }
}

/// Needs an input device and microphone permission: run with SORIDAW_HARDWARE_TESTS=1.
@MainActor
final class InputHardwareTests: XCTestCase {
    private func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func testStereoTrackRecordsTwoChannelWAV() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORIDAW_HARDWARE_TESTS"] == "1",
                          "Set SORIDAW_HARDWARE_TESTS=1 to run hardware input tests")
        let bundle = try Fixture.makeBundle()
        defer { try? FileManager.default.removeItem(at: bundle) }
        let engine = LiveAudioEngine()
        var mono = Track(name: "Mono", kind: .audio)
        mono.isRecordArmed = true
        var stereo = Track(name: "Stereo", kind: .audio)
        stereo.isRecordArmed = true
        stereo.isInputMonitored = true
        stereo.input = TrackInput(firstChannel: 0, isStereo: true)
        engine.load(project: Fixture.project([mono, stereo]), bundleURL: bundle)
        try engine.startRecording()
        spin(1)
        let regions = engine.stopRecording()
        for (track, channels) in [(mono, 1), (stereo, 2)] {
            let region = try XCTUnwrap(regions[track.id])
            guard case let .audio(file, _) = region.content else { return XCTFail("expected audio") }
            let wav = try AVAudioFile(forReading: bundle.appendingPathComponent("audio/\(file)"))
            XCTAssertEqual(Int(wav.fileFormat.channelCount), channels)
            XCTAssertGreaterThan(wav.length, 0)
        }
    }
}
