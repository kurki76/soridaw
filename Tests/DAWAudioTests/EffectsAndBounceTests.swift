import AVFoundation
import AudioToolbox
import XCTest
import DAWCore
@testable import DAWAudio

final class MetronomeRenderTests: XCTestCase {
    func testClicksOnEveryBeatWithAccentedDownbeat() throws {
        var settings = TransportSettings()
        settings.isMetronomeOn = true
        let samples = try Fixture.render(Fixture.project([]), to: ticksPerQuarter * 5, settings: settings).samples()
        let q = Fixture.samplesPerQuarter
        var peaks: [Float] = []
        for beat in 0..<5 {
            XCTAssertEqual(Analysis.peak(samples[beat * q + 2_000..<(beat + 1) * q]), 0, "silence between clicks")
            XCTAssertGreaterThan(Analysis.peak(samples[beat * q..<beat * q + 3]), 0, "click starts on beat \(beat)")
            peaks.append(Analysis.peak(samples[beat * q..<beat * q + 1_000]))
        }
        XCTAssertGreaterThan(peaks[0], peaks[1] * 1.3, "bar downbeat is accented")
        XCTAssertGreaterThan(peaks[4], peaks[3] * 1.3, "next bar downbeat is accented")
    }

    func testMetronomeOffIsSilent() throws {
        let samples = try Fixture.render(Fixture.project([]), to: ticksPerQuarter * 2).samples()
        XCTAssertEqual(Analysis.peak(samples[...]), 0)
    }
}

final class EffectRenderTests: XCTestCase {
    private func render(_ effects: [EffectSlot], pitch: UInt8 = 69, beats: Int64 = 2) throws -> [Float] {
        var track = Fixture.sineTrack(pitch: pitch, length: ticksPerQuarter / 4)
        track.effects = effects
        return try Fixture.render(Fixture.project([track]), to: ticksPerQuarter * beats).samples()
    }

    func testEveryEffectKindBuildsAndPasses() throws {
        for kind in EffectKind.allCases {
            let samples = try render([EffectSlot(kind: kind)])
            XCTAssertGreaterThan(Analysis.peak(samples[...]), 0.01, "\(kind) passes signal")
            XCTAssertFalse(samples.contains { !$0.isFinite }, "\(kind) output is finite")
        }
    }

    func testDelayAddsEcho() throws {
        // time 0 → 10 ms… use a known delay: t=0.5 → logLerp(0.01, 2) ≈ 0.141 s
        let delay = EffectSlot(kind: .delay, parameters: ["time": 0.5, "feedback": 0, "mix": 0.5])
        let dry = try render([])
        let wet = try render([delay])
        // Note lasts 6000 samples; the echo appears after it ends.
        let echoWindow = 9_000..<12_000
        XCTAssertLessThan(Analysis.peak(dry[echoWindow]), 1e-4)
        XCTAssertGreaterThan(Analysis.peak(wet[echoWindow]), 0.02)
    }

    func testBypassedEffectIsTransparent() throws {
        let bypassed = EffectSlot(kind: .reverb, isBypassed: true, parameters: ["mix": 1])
        let dry = try render([])
        let wet = try render([bypassed])
        XCTAssertLessThan(Analysis.peak(wet[12_000..<48_000]), 1e-4, "no reverb tail when bypassed")
        XCTAssertEqual(Analysis.rms(wet[0..<6_000]), Analysis.rms(dry[0..<6_000]), accuracy: 1e-3)
    }

    func testReverbAddsTail() throws {
        let reverb = EffectSlot(kind: .reverb, parameters: ["size": 0.9, "mix": 0.8])
        XCTAssertGreaterThan(Analysis.peak(try render([reverb])[12_000..<48_000]), 1e-3)
    }

    func testEQLowShelfCutsBass() throws {
        let cut = EffectSlot(kind: .eq, parameters: ["lowGain": 0, "midGain": 0.5, "highGain": 0.5])
        let dry = Analysis.rms(try render([], pitch: 33)[1_000..<5_000]) // 55 Hz
        let eq = Analysis.rms(try render([cut], pitch: 33)[1_000..<5_000])
        XCTAssertLessThan(eq, dry * 0.5)
    }

    func testParameterMapping() {
        XCTAssertEqual(EffectMapping.eqGain(0.5), 0)
        XCTAssertEqual(EffectMapping.eqGain(1), 12)
        XCTAssertEqual(EffectMapping.logLerp(0, EffectMapping.delayTimeRangeSeconds), 0.01, accuracy: 1e-9)
        XCTAssertEqual(EffectMapping.logLerp(1, EffectMapping.delayTimeRangeSeconds), 2, accuracy: 1e-9)
        XCTAssertEqual(EffectMapping.reverbPreset(size: 0), .smallRoom)
        XCTAssertEqual(EffectMapping.reverbPreset(size: 1), .cathedral)
        XCTAssertEqual(EffectMapping.value("mix", in: EffectSlot(kind: .delay, parameters: ["mix": 7])), 1, "clamped")
        XCTAssertEqual(EffectMapping.value("mix", in: EffectSlot(kind: .delay)), 0.3, "documented default")
    }

    func testCompressorParametersReachTheAudioUnit() throws {
        let unit = EffectUnit(slot: EffectSlot(kind: .compressor, parameters: ["threshold": 0, "makeup": 0.5]))
        XCTAssertEqual(try XCTUnwrap(unit.dynamicsParameter(AudioUnitParameterID(kDynamicsProcessorParam_Threshold))), -40, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(unit.dynamicsParameter(AudioUnitParameterID(kDynamicsProcessorParam_OverallGain))), 12, accuracy: 0.01)
    }
}

final class BounceTests: XCTestCase {
    func testBounceWritesExactLength24BitWAV() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bounce-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let project = Fixture.project([Fixture.sineTrack()])
        try OfflineRenderer.bounce(project: project, bundleURL: nil, to: url, from: ticksPerQuarter, to: ticksPerQuarter * 5)

        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.length, AVAudioFramePosition(4 * Fixture.samplesPerQuarter))
        XCTAssertEqual(file.fileFormat.sampleRate, 48_000)
        XCTAssertEqual(file.fileFormat.channelCount, 2)
        XCTAssertEqual(file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int, 24)
        XCTAssertEqual(file.fileFormat.settings[AVLinearPCMIsFloatKey] as? Bool, false)
        XCTAssertEqual(url.pathExtension, "wav")

        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let samples = buffer.samples()
        XCTAssertEqual(Analysis.frequency(samples[4_800..<40_000], sampleRate: 48_000), 440, accuracy: 0.5)
        XCTAssertLessThan(Analysis.peak(samples[3 * Fixture.samplesPerQuarter + 480..<samples.count]), 1e-4,
                          "note ends at tick 3840 → silence after it in the bounce")
    }

    @MainActor
    func testLiveEngineBounceUsesLoadedProject() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bounce-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = LiveAudioEngine()
        engine.load(project: Fixture.project([Fixture.sineTrack()]), bundleURL: nil)
        try await engine.bounce(to: url, from: 0, to: ticksPerQuarter * 2)
        XCTAssertEqual(try AVAudioFile(forReading: url).length, AVAudioFramePosition(2 * Fixture.samplesPerQuarter))
    }

    func testEmptyRangeFails() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bounce-\(UUID().uuidString).wav")
        XCTAssertThrowsError(try OfflineRenderer.bounce(project: Project(), bundleURL: nil, to: url, from: 960, to: 960))
    }
}
