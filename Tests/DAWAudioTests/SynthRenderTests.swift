import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

final class SynthRenderTests: XCTestCase {
    func testSineSynthPlaysA440() throws {
        let buffer = try Fixture.render(Fixture.project([Fixture.sineTrack(pitch: 69)]), to: ticksPerQuarter * 2)
        let samples = buffer.samples()
        let frequency = Analysis.frequency(samples[4_800..<40_000], sampleRate: Fixture.sampleRate)
        XCTAssertEqual(frequency, 440, accuracy: 0.5)
        XCTAssertEqual(buffer.samples(channel: 1), samples, "synth output is centred on both channels")
    }

    func testPitchMapsToEqualTemperament() throws {
        let buffer = try Fixture.render(Fixture.project([Fixture.sineTrack(pitch: 60)]), to: ticksPerQuarter * 2)
        let frequency = Analysis.frequency(buffer.samples()[4_800..<40_000], sampleRate: Fixture.sampleRate)
        XCTAssertEqual(frequency, 261.626, accuracy: 0.5)
    }

    func testMIDINoteStartsOnExactSample() throws {
        // Region at beat 2, note one 16th (240 ticks = 6000 samples) into the region.
        var track = Fixture.sineTrack()
        track.synth?.waveform = .square
        track.regions = [Region(name: "R", start: ticksPerQuarter * 2, length: ticksPerQuarter * 4,
                                content: .midi(notes: [MIDINote(pitch: 60, start: 240, length: 480)]))]
        let buffer = try Fixture.render(Fixture.project([track]), to: ticksPerQuarter * 4)
        let samples = buffer.samples()
        let onset = 2 * Fixture.samplesPerQuarter + 6_000
        // The oscillator starts at phase 0, so the very first sample may be 0; nothing may precede it.
        XCTAssertEqual(Analysis.peak(samples[..<onset]), 0)
        XCTAssertGreaterThan(Analysis.peak(samples[onset..<onset + 3]), 0)
    }

    func testNoteStopsAtRegionEnd() throws {
        var track = Fixture.sineTrack()
        // Note longer than the region: it must be cut at the region end (1 beat).
        track.regions = [Region(name: "R", start: 0, length: ticksPerQuarter,
                                content: .midi(notes: [MIDINote(pitch: 69, start: 0, length: ticksPerQuarter * 8)]))]
        let samples = try Fixture.render(Fixture.project([track]), to: ticksPerQuarter * 2).samples()
        XCTAssertGreaterThan(Analysis.peak(samples[10_000..<20_000]), 0.1)
        XCTAssertLessThan(Analysis.peak(samples[Fixture.samplesPerQuarter + 480..<samples.count]), 1e-4)
    }

    func testPolyphonyMixesSixteenVoices() throws {
        var track = Fixture.sineTrack()
        let notes = (0..<16).map { MIDINote(pitch: UInt8(48 + $0), velocity: 20, start: 0, length: ticksPerQuarter) }
        track.regions = [Region(name: "Chord", start: 0, length: ticksPerQuarter, content: .midi(notes: notes))]
        let samples = try Fixture.render(Fixture.project([track]), to: ticksPerQuarter).samples()
        for pitch in [48, 55, 63] {
            let frequency = SynthVoice.frequency(of: UInt8(pitch))
            XCTAssertGreaterThan(Analysis.magnitude(of: frequency, in: samples[2_000..<22_000], sampleRate: Fixture.sampleRate), 0.01,
                                 "pitch \(pitch) should sound")
        }
    }

    func testMutedRegionIsSilent() throws {
        var track = Fixture.sineTrack()
        track.regions[0].isMuted = true
        let samples = try Fixture.render(Fixture.project([track]), to: ticksPerQuarter).samples()
        XCTAssertEqual(Analysis.peak(samples[...]), 0)
    }

    func testEveryWaveformProducesTheRequestedPitch() throws {
        for waveform in SynthPatch.Waveform.allCases {
            var track = Fixture.sineTrack(pitch: 57)
            track.synth?.waveform = waveform
            track.synth?.cutoff = 1_000 // keeps the fundamental dominant for zero-crossing analysis
            let samples = try Fixture.render(Fixture.project([track]), to: ticksPerQuarter * 2).samples()
            XCTAssertEqual(Analysis.frequency(samples[4_800..<40_000], sampleRate: Fixture.sampleRate), 220, accuracy: 1,
                           "\(waveform)")
        }
    }

    func testLowPassAttenuatesHarmonics() throws {
        func harmonicLevel(cutoff: Double) throws -> Double {
            var track = Fixture.sineTrack(pitch: 45) // 110 Hz saw
            track.synth?.waveform = .saw
            track.synth?.cutoff = cutoff
            let samples = try Fixture.render(Fixture.project([track]), to: ticksPerQuarter * 2).samples()
            return Analysis.magnitude(of: 110 * 20, in: samples[4_800..<40_000], sampleRate: Fixture.sampleRate)
        }
        XCTAssertLessThan(try harmonicLevel(cutoff: 300), try harmonicLevel(cutoff: 12_000) * 0.05)
    }
}
