import AVFoundation
import AudioToolbox
import XCTest
import DAWCore
@testable import DAWAudio

/// Locks `EffectMapping` to the effect table in docs/ARCHITECTURE.md (contract v2).
final class EffectMappingTableTests: XCTestCase {
    func testDefaultsMatchTheTable() {
        XCTAssertEqual(EffectMapping.defaults[.eq], ["lowGain": 0.5, "midGain": 0.5, "midFreq": 0.5, "highGain": 0.5])
        XCTAssertEqual(EffectMapping.defaults[.compressor],
                       ["threshold": 0.5, "ratio": 0.37, "attack": 0.5, "release": 0.5, "makeup": 0])
        XCTAssertEqual(EffectMapping.defaults[.delay], ["time": 0.8, "feedback": 0.4, "mix": 0.3])
        XCTAssertEqual(EffectMapping.defaults[.reverb], ["size": 0.5, "mix": 0.3])
        XCTAssertEqual(EffectMapping.defaults[.distortion], ["drive": 0.3, "tone": 0.5, "mix": 1, "output": 0.8])
        XCTAssertEqual(Set(EffectMapping.defaults.keys), Set(EffectKind.allCases), "every kind has defaults")
    }

    func testRangesMatchTheTable() {
        let ranges: [(String, (min: Double, max: Double), Double, Double)] = [
            ("eq.midFreq", EffectMapping.eqMidFrequencyRange, 200, 8_000),
            ("compressor.threshold", EffectMapping.thresholdRangeDB, -40, 0),
            ("compressor.ratio", EffectMapping.ratioRange, 1, 20),
            ("compressor.attack", EffectMapping.attackRangeSeconds, 0.0001, 0.2),
            ("compressor.release", EffectMapping.releaseRangeSeconds, 0.01, 3),
            ("delay.time", EffectMapping.delayTimeRangeSeconds, 0.001, 2),
            ("distortion.drive", EffectMapping.driveRangeDB, 0, 40),
            ("distortion.tone", EffectMapping.toneRangeHz, 1_000, 12_000),
            ("distortion.output", EffectMapping.outputRangeDB, -24, 6),
        ]
        for (name, range, low, high) in ranges {
            XCTAssertEqual(range.min, low, accuracy: 1e-12, name)
            XCTAssertEqual(range.max, high, accuracy: 1e-12, name)
        }
        XCTAssertEqual(EffectMapping.eqGain(0), -12)
        XCTAssertEqual(EffectMapping.eqGain(0.5), 0)
        XCTAssertEqual(EffectMapping.eqGain(1), 12)
        XCTAssertEqual(EffectMapping.delayMaxFeedbackPercent, 95)
        XCTAssertEqual(EffectMapping.makeupMaxDB, 24)
    }

    func testCurvesAndDocumentedDefaultValues() {
        // Log curve: value = lo * (hi/lo)^n.
        XCTAssertEqual(EffectMapping.logLerp(0.5, EffectMapping.eqMidFrequencyRange), 1_264.9, accuracy: 0.1)
        XCTAssertEqual(EffectMapping.compressorRatio(0.37), 3.03, accuracy: 0.01, "≈3:1")
        XCTAssertEqual(EffectMapping.compressorRatio(0), 1, accuracy: 1e-9)
        XCTAssertEqual(EffectMapping.compressorRatio(1), 20, accuracy: 1e-9)
        XCTAssertEqual(EffectMapping.lerp(0.5, EffectMapping.thresholdRangeDB), -20)
        XCTAssertEqual(EffectMapping.lerp(0.8, EffectMapping.outputRangeDB), 0, accuracy: 1e-9, "output default = 0 dB")
        XCTAssertEqual(EffectMapping.logLerp(0, EffectMapping.delayTimeRangeSeconds), 0.001, accuracy: 1e-12)
        XCTAssertEqual(EffectMapping.logLerp(1, EffectMapping.releaseRangeSeconds), 3, accuracy: 1e-9)
        XCTAssertEqual(EffectMapping.logLerp(0, EffectMapping.attackRangeSeconds), 0.0001, accuracy: 1e-12)
        XCTAssertEqual(EffectMapping.logLerp(1, EffectMapping.toneRangeHz), 12_000, accuracy: 1e-6)
        // Higher ratio → less head room (harder compression), monotonic.
        XCTAssertGreaterThan(EffectMapping.headRoom(forRatio: 2), EffectMapping.headRoom(forRatio: 10))
        XCTAssertEqual(EffectMapping.headRoom(forRatio: 1), EffectMapping.headRoomRangeDB.max)
    }

    func testMissingKeysUseDefaultsAndValuesAreClamped() {
        for (kind, values) in EffectMapping.defaults {
            for (key, value) in values {
                XCTAssertEqual(EffectMapping.value(key, in: EffectSlot(kind: kind)), value, "\(kind).\(key)")
            }
        }
        XCTAssertEqual(EffectMapping.value("drive", in: EffectSlot(kind: .distortion, parameters: ["drive": -3])), 0)
        XCTAssertEqual(EffectMapping.value("drive", in: EffectSlot(kind: .distortion, parameters: ["drive": .nan])), 0.5)
    }

    func testCompressorTableReachesTheAudioUnit() throws {
        let unit = EffectUnit(slot: EffectSlot(kind: .compressor, parameters: ["attack": 0, "release": 1]))
        let attack = try XCTUnwrap(unit.dynamicsParameter(AudioUnitParameterID(kDynamicsProcessorParam_AttackTime)))
        let release = try XCTUnwrap(unit.dynamicsParameter(AudioUnitParameterID(kDynamicsProcessorParam_ReleaseTime)))
        // The table minimum (0.1 ms) is below the dynamics processor's own floor; it is clamped there.
        let floor = try XCTUnwrap(unit.node.auAudioUnit.parameterTree?.parameter(
            withAddress: AUParameterAddress(kDynamicsProcessorParam_AttackTime))?.minValue)
        XCTAssertEqual(attack, max(0.0001, floor), accuracy: 1e-6)
        XCTAssertEqual(release, 3, accuracy: 1e-4)
    }

    func testDelayTableReachesTheAudioUnit() throws {
        let unit = EffectUnit(slot: EffectSlot(kind: .delay))
        let delay = try XCTUnwrap(unit.node as? AVAudioUnitDelay)
        XCTAssertEqual(delay.delayTime, 0.001 * pow(2_000, 0.8), accuracy: 1e-6)
        XCTAssertEqual(delay.feedback, 38, accuracy: 1e-4)
        XCTAssertEqual(delay.wetDryMix, 30, accuracy: 1e-4)
    }
}

final class DistortionRenderTests: XCTestCase {
    private func render(_ parameters: [String: Double]?, bypassed: Bool = false) throws -> [Float] {
        var track = Fixture.sineTrack(pitch: 69, velocity: 64)
        if let parameters { track.effects = [EffectSlot(kind: .distortion, isBypassed: bypassed, parameters: parameters)] }
        return try Fixture.render(Fixture.project([track]), to: ticksPerQuarter * 2).samples()
    }

    private func harmonicRatio(_ samples: [Float]) -> Double {
        let window = samples[4_800..<28_800]
        let fundamental = Analysis.magnitude(of: 440, in: window, sampleRate: 48_000)
        let third = Analysis.magnitude(of: 1_320, in: window, sampleRate: 48_000)
        return third / max(fundamental, 1e-12)
    }

    func testDriveZeroMixZeroIsTheDrySignal() throws {
        let dry = try render(nil)
        let wet = try render(["drive": 0, "mix": 0, "tone": 0.5, "output": 0.8])
        XCTAssertGreaterThan(Analysis.peak(dry[...]), 0.1)
        let difference = zip(dry, wet).map { abs($0 - $1) }.max() ?? 1
        XCTAssertLessThan(difference, 1e-4)
    }

    func testRaisingDriveAddsHarmonics() throws {
        let clean = harmonicRatio(try render(["drive": 0, "mix": 1, "tone": 1, "output": 0.8]))
        let driven = harmonicRatio(try render(["drive": 1, "mix": 1, "tone": 1, "output": 0.8]))
        XCTAssertGreaterThan(driven, 0.1, "40 dB drive clips hard")
        XCTAssertGreaterThan(driven, clean * 5)
    }

    func testToneLowPassesTheDistortedSignal() throws {
        let bright = harmonicRatio(try render(["drive": 1, "mix": 1, "tone": 1]))
        let dark = harmonicRatio(try render(["drive": 1, "mix": 1, "tone": 0]))
        XCTAssertLessThan(dark, bright * 0.8)
    }

    func testOutputGainScalesTheResult() throws {
        let unity = Analysis.rms(try render(["drive": 0, "mix": 0, "output": 0.8])[4_800..<28_800])
        let quiet = Analysis.rms(try render(["drive": 0, "mix": 0, "output": 0])[4_800..<28_800])
        XCTAssertEqual(Double(quiet / unity), pow(10, -24.0 / 20), accuracy: 0.005)
    }

    func testBypassedDistortionIsTransparent() throws {
        let dry = try render(nil)
        let bypassed = try render(["drive": 1, "mix": 1, "output": 1], bypassed: true)
        XCTAssertLessThan(zip(dry, bypassed).map { abs($0 - $1) }.max() ?? 1, 1e-4)
    }
}
