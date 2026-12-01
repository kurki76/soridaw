import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

final class TempoMapTests: XCTestCase {
    /// 120 BPM, then 60 BPM from beat 4, then 240 BPM from beat 8; 4/4 then 3/4 from bar 2.
    private func mappedProject() -> Project {
        var project = Fixture.project([])
        project.tempoChanges = [TempoChange(tick: ticksPerQuarter * 4, bpm: 60), TempoChange(tick: ticksPerQuarter * 8, bpm: 240)]
        project.meterChanges = [MeterChange(bar: 2, timeSignature: TimeSignature(numerator: 3, denominator: 4))]
        return project
    }

    func testSamplesMatchProjectSeconds() {
        let project = mappedProject()
        let tempo = TempoMap(project: project)
        let grid = BeatGrid(tempo: tempo)
        for tick in stride(from: Tick(0), to: ticksPerQuarter * 16, by: 137) {
            let expected = Int64((project.seconds(at: tick) * 48_000).rounded())
            XCTAssertEqual(tempo.samples(at: tick), expected, "tick \(tick)")
            XCTAssertEqual(grid.sample(atTick: tick), expected, "grid tick \(tick)")
            XCTAssertEqual(tempo.tick(atSample: expected), tick, "inverse at tick \(tick)")
        }
        XCTAssertEqual(tempo.samples(at: ticksPerQuarter * 4), 96_000)
        XCTAssertEqual(tempo.samples(at: ticksPerQuarter * 5), 144_000, "one beat at 60 BPM = 1 s")
        XCTAssertEqual(tempo.samples(at: ticksPerQuarter * 9), 288_000 + 12_000, "one beat at 240 BPM = 0.25 s")
    }

    func testChangeAtTickZeroReplacesInitialTempo() {
        var project = Fixture.project([])
        project.tempoChanges = [TempoChange(tick: 0, bpm: 60)]
        XCTAssertEqual(TempoMap(project: project).samples(at: ticksPerQuarter), 48_000)
    }

    func testMeterSegmentsFollowBars() {
        let tempo = TempoMap(project: mappedProject())
        XCTAssertEqual(tempo.meters.map(\.tick), [0, ticksPerQuarter * 8])
        XCTAssertEqual(tempo.beatsPerBar(at: ticksPerQuarter * 9), 3)
        XCTAssertEqual(tempo.beatsPerBar(at: 0), 4)
    }

    func testBeatGridAccentsFollowMeterChanges() {
        let tempo = TempoMap(project: mappedProject())
        let grid = BeatGrid(tempo: tempo)
        var beats: [(Tick, Bool)] = []
        var cursor: Int64 = 0
        for _ in 0..<14 {
            let beat = grid.nextBeat(atOrAfter: cursor)
            beats.append((tempo.tick(atSample: beat.sample), beat.isAccent))
            cursor = beat.sample + 1
        }
        let q = ticksPerQuarter
        XCTAssertEqual(beats.map(\.0), (0..<14).map { Tick($0) * q })
        // Bars of 4 until beat 8, then bars of 3: accents at 0, 4, 8, 11.
        XCTAssertEqual(beats.filter(\.1).map(\.0), [0, 4 * q, 8 * q, 11 * q])
    }

    func testMetronomeRendersAtMappedBeats() throws {
        var settings = TransportSettings()
        settings.isMetronomeOn = true
        let project = mappedProject()
        let renderer = try OfflineRenderer(project: project, bundleURL: nil)
        // The click is mixed after the master bus: render the raw engine output.
        let samples = try renderer.renderBuffer(from: 0, to: ticksPerQuarter * 10, settings: settings).samples()
        let tempo = TempoMap(project: project)
        for beat in [3, 4, 5, 8, 9] {
            let at = Int(tempo.samples(at: Tick(beat) * ticksPerQuarter))
            XCTAssertEqual(Analysis.peak(samples[(at - 200)..<at]), 0, "silence before beat \(beat)")
            XCTAssertGreaterThan(Analysis.peak(samples[at..<(at + 3)]), 0, "click at beat \(beat)")
        }
    }

    func testNotesFollowTempoChanges() throws {
        var track = Fixture.sineTrack(start: ticksPerQuarter * 5, length: ticksPerQuarter)
        track.regions[0].start = ticksPerQuarter * 5
        var project = mappedProject()
        project.tracks = [track]
        let samples = try Fixture.render(project, to: ticksPerQuarter * 7).samples()
        // Beat 5 at 96 000 + 48 000 (60 BPM).
        XCTAssertEqual(Analysis.peak(samples[..<144_000]), 0)
        XCTAssertGreaterThan(Analysis.peak(samples[144_000..<144_003]), 0)
        XCTAssertEqual(Analysis.peak(samples[192_100..<196_000]), 0, accuracy: 1e-3, "note ends one 60 BPM beat later")
    }

    func testAudioRegionsStartAtMappedSamples() throws {
        let bundle = try Fixture.makeBundle()
        defer { try? FileManager.default.removeItem(at: bundle) }
        try Fixture.writeWAV(named: "dc.wav", in: bundle, frames: 48_000) { _ in 0.5 }
        var track = Track(name: "A", kind: .audio)
        track.regions = [Region(name: "R", start: ticksPerQuarter * 9, length: ticksPerQuarter,
                                content: .audio(file: "dc.wav", offsetSeconds: 0))]
        var project = mappedProject()
        project.tracks = [track]
        let samples = try Fixture.render(project, bundleURL: bundle, to: ticksPerQuarter * 11).samples()
        XCTAssertEqual(Analysis.firstIndex(above: 1e-6, in: samples), 300_000)
    }
}
