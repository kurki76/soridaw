import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

final class MixerRenderTests: XCTestCase {
    private let window = 4_800..<40_000
    /// Goertzel leakage from the other track's tone stays well below this; an audible track is > 0.1.
    private let silent = 3e-3

    private func level(_ tracks: [Track], master: Double = 1, pitch: UInt8) throws -> Double {
        var project = Fixture.project(tracks)
        project.masterVolume = master
        let samples = try Fixture.render(project, to: ticksPerQuarter * 2).samples()
        return Analysis.magnitude(of: SynthVoice.frequency(of: pitch), in: samples[window], sampleRate: Fixture.sampleRate)
    }

    func testMuteSilencesOnlyThatTrack() throws {
        var a = Fixture.sineTrack(pitch: 69, name: "A")
        let b = Fixture.sineTrack(pitch: 76, name: "B")
        XCTAssertGreaterThan(try level([a, b], pitch: 69), 0.1)
        a.isMuted = true
        XCTAssertLessThan(try level([a, b], pitch: 69), silent)
        XCTAssertGreaterThan(try level([a, b], pitch: 76), 0.1)
    }

    func testSoloSilencesOtherTracks() throws {
        var a = Fixture.sineTrack(pitch: 69, name: "A")
        let b = Fixture.sineTrack(pitch: 76, name: "B")
        a.isSoloed = true
        XCTAssertGreaterThan(try level([a, b], pitch: 69), 0.1)
        XCTAssertLessThan(try level([a, b], pitch: 76), silent)
    }

    func testMuteWinsOverSolo() throws {
        var a = Fixture.sineTrack(pitch: 69, name: "A")
        a.isSoloed = true
        a.isMuted = true
        XCTAssertLessThan(try level([a], pitch: 69), 1e-4)
    }

    func testVolumeIsLinearGain() throws {
        var track = Fixture.sineTrack(pitch: 69)
        let unity = try level([track], pitch: 69)
        track.volume = 0.5
        XCTAssertEqual(try level([track], pitch: 69) / unity, 0.5, accuracy: 0.01)
        track.volume = 2
        XCTAssertEqual(try level([track], pitch: 69) / unity, 2, accuracy: 0.02)
    }

    func testMasterVolumeScalesOutput() throws {
        let track = Fixture.sineTrack(pitch: 69)
        let unity = try level([track], pitch: 69)
        XCTAssertEqual(try level([track], master: 0.25, pitch: 69) / unity, 0.25, accuracy: 0.01)
    }

    func testPanMovesSignalBetweenChannels() throws {
        var track = Fixture.sineTrack(pitch: 69)
        track.pan = -1
        let buffer = try Fixture.render(Fixture.project([track]), to: ticksPerQuarter)
        XCTAssertGreaterThan(Analysis.rms(buffer.samples(channel: 0)[window.clamped(to: 0..<24_000)]), 0.05)
        XCTAssertLessThan(Analysis.rms(buffer.samples(channel: 1)[window.clamped(to: 0..<24_000)]), 1e-3)
    }
}

final class AudioRegionRenderTests: XCTestCase {
    private var bundle: URL!

    override func setUpWithError() throws { bundle = try Fixture.makeBundle() }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: bundle) }

    private func audioTrack(_ regions: [Region]) -> Track {
        var track = Track(name: "Audio", kind: .audio)
        track.regions = regions
        return track
    }

    /// File whose sample n has value (n+1)/1e6 → reveals exactly which file frame played.
    private func writeRamp(frames: Int = 96_000, sampleRate: Double = Fixture.sampleRate) throws {
        try Fixture.writeWAV(named: "ramp.wav", in: bundle, frames: frames, sampleRate: sampleRate) { Float($0 + 1) / 1e6 }
    }

    func testRegionStartsOnExactSample() throws {
        try writeRamp()
        let region = Region(name: "R", start: ticksPerQuarter, length: ticksPerQuarter,
                            content: .audio(file: "ramp.wav", offsetSeconds: 0))
        let samples = try Fixture.render(Fixture.project([audioTrack([region])]), bundleURL: bundle,
                                         to: ticksPerQuarter * 3).samples()
        XCTAssertEqual(Analysis.firstIndex(above: 0, in: samples), Fixture.samplesPerQuarter)
        XCTAssertEqual(samples[Fixture.samplesPerQuarter], 1e-6, accuracy: 1e-9)
        // The region is one beat long: playback stops exactly at its end.
        XCTAssertEqual(samples[2 * Fixture.samplesPerQuarter - 1], Float(Fixture.samplesPerQuarter) / 1e6, accuracy: 1e-6)
        XCTAssertEqual(samples[2 * Fixture.samplesPerQuarter], 0)
    }

    func testOffsetSecondsSkipsIntoFile() throws {
        try writeRamp()
        let region = Region(name: "R", start: 0, length: ticksPerQuarter,
                            content: .audio(file: "ramp.wav", offsetSeconds: 0.25))
        let samples = try Fixture.render(Fixture.project([audioTrack([region])]), bundleURL: bundle, to: ticksPerQuarter).samples()
        XCTAssertEqual(samples[0], Float(12_000 + 1) / 1e6, accuracy: 1e-7)
    }

    func testStartingInsideRegionPlaysFromMatchingFrame() throws {
        try writeRamp()
        let region = Region(name: "R", start: 0, length: ticksPerQuarter * 2, content: .audio(file: "ramp.wav", offsetSeconds: 0))
        let samples = try Fixture.render(Fixture.project([audioTrack([region])]), bundleURL: bundle,
                                         from: ticksPerQuarter, to: ticksPerQuarter * 2).samples()
        XCTAssertEqual(samples[0], Float(Fixture.samplesPerQuarter + 1) / 1e6, accuracy: 1e-7)
    }

    func testAudioAndSynthAreSampleAligned() throws {
        try Fixture.writeWAV(named: "dc.wav", in: bundle, frames: 48_000) { _ in 0.5 }
        let audio = audioTrack([Region(name: "R", start: ticksPerQuarter, length: ticksPerQuarter,
                                       content: .audio(file: "dc.wav", offsetSeconds: 0))])
        var synth = Fixture.sineTrack()
        synth.regions[0].start = ticksPerQuarter
        synth.pan = 1
        var audioLeft = audio
        audioLeft.pan = -1
        let buffer = try Fixture.render(Fixture.project([audioLeft, synth]), bundleURL: bundle, to: ticksPerQuarter * 2)
        XCTAssertEqual(Analysis.firstIndex(above: 1e-6, in: buffer.samples(channel: 0)), Fixture.samplesPerQuarter)
        let synthRight = buffer.samples(channel: 1)
        XCTAssertEqual(Analysis.peak(synthRight[..<Fixture.samplesPerQuarter]), 0)
        XCTAssertGreaterThan(Analysis.peak(synthRight[Fixture.samplesPerQuarter..<Fixture.samplesPerQuarter + 3]), 0)
    }

    func testResamplesFilesAtOtherRates() throws {
        try Fixture.writeWAV(named: "tone.wav", in: bundle, frames: 44_100, sampleRate: 44_100) {
            Float(sin(2 * Double.pi * 1_000 * Double($0) / 44_100)) * 0.5
        }
        let region = Region(name: "R", start: 0, length: ticksPerQuarter * 2, content: .audio(file: "tone.wav", offsetSeconds: 0))
        let samples = try Fixture.render(Fixture.project([audioTrack([region])]), bundleURL: bundle, to: ticksPerQuarter * 2).samples()
        XCTAssertEqual(Analysis.frequency(samples[2_000..<40_000], sampleRate: Fixture.sampleRate), 1_000, accuracy: 1)
    }

    func testMissingFileReportsUnreadable() throws {
        let region = Region(name: "R", start: 0, length: ticksPerQuarter, content: .audio(file: "nope.wav", offsetSeconds: 0))
        XCTAssertThrowsError(try Fixture.render(Fixture.project([audioTrack([region])]), bundleURL: bundle, to: ticksPerQuarter)) {
            guard case EngineError.audioFileUnreadable("nope.wav") = $0 else { return XCTFail("\($0)") }
        }
    }

    func testCycleLoopReplaysRegion() throws {
        try writeRamp()
        let region = Region(name: "R", start: 0, length: ticksPerQuarter * 4, content: .audio(file: "ramp.wav", offsetSeconds: 0))
        var settings = TransportSettings()
        settings.isCycleEnabled = true
        settings.cycleStart = ticksPerQuarter
        settings.cycleEnd = ticksPerQuarter * 2
        // Start at 0, play 4 beats: beat 0, then beat 1 three times.
        let samples = try Fixture.render(Fixture.project([audioTrack([region])]), bundleURL: bundle,
                                         to: ticksPerQuarter * 4, settings: settings).samples()
        let q = Fixture.samplesPerQuarter
        for pass in 1...3 {
            XCTAssertEqual(samples[pass * q], Float(q + 1) / 1e6, accuracy: 1e-7, "pass \(pass) starts at cycle start")
            XCTAssertEqual(samples[pass * q + q - 1], Float(2 * q) / 1e6, accuracy: 1e-7, "pass \(pass) ends at cycle end")
        }
    }

    func testOverlappingRegionsLaterStartWins() throws {
        try Fixture.writeWAV(named: "a.wav", in: bundle, frames: 96_000) { _ in 0.25 }
        try Fixture.writeWAV(named: "b.wav", in: bundle, frames: 96_000) { _ in 0.5 }
        let first = Region(name: "A", start: 0, length: ticksPerQuarter * 2, content: .audio(file: "a.wav", offsetSeconds: 0))
        let second = Region(name: "B", start: ticksPerQuarter, length: ticksPerQuarter, content: .audio(file: "b.wav", offsetSeconds: 0))
        let samples = try Fixture.render(Fixture.project([audioTrack([second, first])]), bundleURL: bundle,
                                         to: ticksPerQuarter * 2).samples()
        XCTAssertEqual(samples[100], 0.25, accuracy: 1e-6)
        XCTAssertEqual(samples[Fixture.samplesPerQuarter + 100], 0.5, accuracy: 1e-6)
    }
}
