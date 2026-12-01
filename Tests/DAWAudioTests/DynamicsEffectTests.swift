import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

/// Chorus, limiter and gate (contract v3 effect table) rendered offline.
final class DynamicsEffectTests: XCTestCase {
    private var bundle: URL!

    override func setUpWithError() throws { bundle = try Fixture.makeBundle() }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: bundle) }

    private func render(file: String, effects: [EffectSlot], beats: Tick = 4) throws -> AVAudioPCMBuffer {
        var track = Track(name: "A", kind: .audio)
        track.regions = [Region(name: "R", start: 0, length: ticksPerQuarter * beats, content: .audio(file: file, offsetSeconds: 0))]
        track.effects = effects
        return try Fixture.render(Fixture.project([track]), bundleURL: bundle, to: ticksPerQuarter * beats)
    }

    private func writeSine(_ name: String, frequency: Double = 1_000, amplitude: (Int) -> Float) throws {
        try Fixture.writeWAV(named: name, in: bundle, frames: 48_000 * 2) {
            Float(sin(2 * Double.pi * frequency * Double($0) / 48_000)) * amplitude($0)
        }
    }

    func testTableMappings() {
        XCTAssertEqual(EffectMapping.defaults[.chorus], ["rate": 0.4, "depth": 0.5, "mix": 0.5])
        XCTAssertEqual(EffectMapping.defaults[.limiter], ["ceiling": 0.9, "release": 0.3])
        XCTAssertEqual(EffectMapping.defaults[.gate], ["threshold": 0.4, "attack": 0.3, "release": 0.4])
        XCTAssertEqual(EffectMapping.native(.chorus, key: 0, 0), 0.05, accuracy: 1e-12)
        XCTAssertEqual(EffectMapping.native(.chorus, key: 0, 1), 5, accuracy: 1e-12)
        XCTAssertEqual(EffectMapping.native(.limiter, key: 0, 0), pow(10, -12.0 / 20), accuracy: 1e-12)
        XCTAssertEqual(EffectMapping.native(.limiter, key: 0, 0.9), pow(10, -1.2 / 20), accuracy: 1e-12)
        XCTAssertEqual(EffectMapping.native(.limiter, key: 1, 0), 0.01, accuracy: 1e-12)
        XCTAssertEqual(EffectMapping.native(.limiter, key: 1, 1), 1, accuracy: 1e-12)
        XCTAssertEqual(EffectMapping.native(.gate, key: 0, 0.4), pow(10, -48.0 / 20), accuracy: 1e-12)
        XCTAssertEqual(EffectMapping.native(.gate, key: 1, 0), 0.0001, accuracy: 1e-12)
        XCTAssertEqual(EffectMapping.native(.gate, key: 1, 1), 0.05, accuracy: 1e-12)
        XCTAssertEqual(EffectMapping.native(.gate, key: 2, 1), 2, accuracy: 1e-12)
        let unit = EffectUnit(slot: EffectSlot(kind: .limiter, parameters: ["ceiling": 0.5]))
        XCTAssertEqual(unit.kernelParameters?[0] ?? 0, pow(10, -6.0 / 20), accuracy: 1e-9)
    }

    func testLimiterHoldsTheCeiling() throws {
        try writeSine("loud.wav") { _ in 0.95 }
        // Ceiling 0 → -12 dB.
        let samples = try render(file: "loud.wav", effects: [EffectSlot(kind: .limiter, parameters: ["ceiling": 0, "release": 0.3])])
            .samples()
        let ceiling = Float(pow(10, -12.0 / 20))
        XCTAssertLessThanOrEqual(Analysis.peak(samples[...]), ceiling + 1e-6)
        XCTAssertEqual(Analysis.peak(samples[24_000..<48_000]), ceiling, accuracy: 0.01, "steady tone sits at the ceiling")
    }

    func testLimiterLeavesQuietSignalAlone() throws {
        try writeSine("quiet.wav") { _ in 0.1 }
        let samples = try render(file: "quiet.wav", effects: [EffectSlot(kind: .limiter)]).samples()
        XCTAssertEqual(Analysis.peak(samples[24_000..<48_000]), 0.1, accuracy: 1e-3)
    }

    func testGateSilencesBelowThresholdAndPassesAbove() throws {
        // First second at -60 dB, second at -6 dB; threshold 0.5 → -40 dB.
        try writeSine("steps.wav", frequency: 440) { $0 < 48_000 ? 0.001 : 0.5 }
        let samples = try render(file: "steps.wav", effects: [EffectSlot(kind: .gate, parameters: ["threshold": 0.5])]).samples()
        XCTAssertEqual(Analysis.peak(samples[10_000..<47_000]), 0, accuracy: 1e-6, "closed below the threshold")
        XCTAssertEqual(Analysis.peak(samples[60_000..<90_000]), 0.5, accuracy: 0.01, "open above it")
    }

    func testGateReleaseFadesOut() throws {
        // Loud for 0.5 s, then a -30 dB tail below the -24 dB threshold.
        try writeSine("tail.wav", frequency: 440) { $0 < 24_000 ? 0.5 : 0.03 }
        let fast = try render(file: "tail.wav", effects: [EffectSlot(kind: .gate, parameters: ["threshold": 0.7, "release": 0])]).samples()
        let slow = try render(file: "tail.wav", effects: [EffectSlot(kind: .gate, parameters: ["threshold": 0.7, "release": 1])]).samples()
        XCTAssertEqual(Analysis.peak(fast[30_000..<40_000]), 0, accuracy: 1e-6, "10 ms release has closed")
        XCTAssertGreaterThan(Analysis.peak(slow[30_000..<40_000]), 0.02, "2 s release is still open")
    }

    func testChorusMixZeroIsDryAndModulationMovesPitch() throws {
        try writeSine("tone.wav") { _ in 0.5 }
        let dry = try render(file: "tone.wav", effects: [EffectSlot(kind: .chorus, parameters: ["mix": 0])]).samples()
        let source = try render(file: "tone.wav", effects: []).samples()
        XCTAssertEqual(dry[5_000], source[5_000], accuracy: 1e-6)

        let wet = try render(file: "tone.wav", effects: [EffectSlot(kind: .chorus, parameters: ["rate": 1, "depth": 1, "mix": 1])])
            .samples()
        var frequencies: [Double] = []
        for start in stride(from: 4_800, to: 48_000, by: 960) {
            frequencies.append(Analysis.frequency(wet[start..<(start + 960)], sampleRate: 48_000))
        }
        // 5 Hz sweep of ±8 ms → about ±250 Hz around 1 kHz.
        XCTAssertGreaterThan(frequencies.max()! - frequencies.min()!, 200)
        XCTAssertEqual(frequencies.reduce(0, +) / Double(frequencies.count), 1_000, accuracy: 30)
    }

    func testBypassedNewEffectsAreTransparent() throws {
        try writeSine("loud.wav") { _ in 0.95 }
        let source = try render(file: "loud.wav", effects: []).samples()
        for kind in [EffectKind.chorus, .limiter, .gate] {
            let samples = try render(file: "loud.wav", effects: [EffectSlot(kind: kind, isBypassed: true, parameters: ["ceiling": 0])])
                .samples()
            XCTAssertEqual(samples[30_000], source[30_000], accuracy: 1e-6, "\(kind)")
        }
    }
}
