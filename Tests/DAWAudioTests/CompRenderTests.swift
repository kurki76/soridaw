import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

/// Comp playback: segments from takes, crossfades where takes meet, silent gaps.
final class CompRenderTests: XCTestCase {
    private var bundle: URL!
    private let q = Fixture.samplesPerQuarter
    private let half = Int(CompPlanner.crossfadeSeconds * 48_000 / 2)

    override func setUpWithError() throws {
        bundle = try Fixture.makeBundle()
        try Fixture.writeWAV(named: "a.wav", in: bundle, frames: 48_000 * 2) { _ in 0.25 }
        try Fixture.writeWAV(named: "b.wav", in: bundle, frames: 48_000 * 2) { _ in 0.5 }
        try Fixture.writeWAV(named: "ramp.wav", in: bundle, frames: 48_000 * 3) { Float($0 + 1) / 1e6 }
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: bundle) }

    private func render(_ region: Region, beats: Tick = 3) throws -> [Float] {
        var track = Track(name: "Vox", kind: .audio)
        track.regions = [region]
        return try Fixture.render(Fixture.project([track]), bundleURL: bundle, to: ticksPerQuarter * beats).samples()
    }

    private func region(takes: [Take], segments: [(Tick, Tick, Int)]) -> Region {
        var region = Region(name: "Comp", start: 0, length: ticksPerQuarter * 2, content: takes[0].content)
        region.takes = takes
        region.compSegments = segments.map { CompSegment(start: $0.0, length: $0.1, takeID: takes[$0.2].id) }
        return region
    }

    func testSegmentsPlayTheirTakesWithACrossfade() throws {
        let a = Take(name: "1", content: .audio(file: "a.wav", offsetSeconds: 0))
        let b = Take(name: "2", content: .audio(file: "b.wav", offsetSeconds: 0))
        let samples = try render(region(takes: [a, b], segments: [(0, ticksPerQuarter, 0), (ticksPerQuarter, ticksPerQuarter, 1)]))
        XCTAssertEqual(samples[100], 0.25, accuracy: 1e-6)
        XCTAssertEqual(samples[q - half - 1], 0.25, accuracy: 1e-6)
        XCTAssertEqual(samples[q + half], 0.5, accuracy: 1e-6)
        XCTAssertEqual(samples[2 * q - 1], 0.5, accuracy: 1e-6)
        XCTAssertEqual(samples[2 * q], 0, "region end")
        // The crossfade is smooth: no step larger than the equal-power curve allows.
        let zone = samples[(q - half - 2)...(q + half + 2)]
        let steps = zip(zone.dropFirst(), zone).map { abs($0 - $1) }
        XCTAssertLessThan(steps.max() ?? 1, 0.01)
        XCTAssertGreaterThan(samples[q], 0.45, "equal power: no dip at the boundary")
    }

    func testGapsAreSilentWithDeclickedEdges() throws {
        let a = Take(name: "1", content: .audio(file: "a.wav", offsetSeconds: 0))
        let b = Take(name: "2", content: .audio(file: "b.wav", offsetSeconds: 0))
        let samples = try render(region(takes: [a, b], segments: [(0, ticksPerQuarter / 2, 0), (ticksPerQuarter, ticksPerQuarter, 1)]))
        XCTAssertEqual(samples[q / 2 - half - 1], 0.25, accuracy: 1e-6)
        XCTAssertLessThan(samples[q / 2 - 1], 0.01, "fades out into the gap")
        XCTAssertEqual(Analysis.peak(samples[(q / 2)..<q]), 0, "gap is silent")
        XCTAssertLessThan(samples[q], 0.01, "fades in after the gap")
        XCTAssertEqual(samples[q + half], 0.5, accuracy: 1e-6)
    }

    func testSegmentsUseTakeOffsetsRelativeToTheRegion() throws {
        // Two takes of the same file 1 s apart (like cycle passes); comp the second half from take 2.
        let first = Take(name: "1", content: .audio(file: "ramp.wav", offsetSeconds: 0))
        let second = Take(name: "2", content: .audio(file: "ramp.wav", offsetSeconds: 1))
        let samples = try render(region(takes: [first, second], segments: [(0, ticksPerQuarter, 0),
                                                                             (ticksPerQuarter, ticksPerQuarter, 1)]))
        XCTAssertEqual(samples[1_000], Float(1_001) / 1e6, accuracy: 1e-7)
        XCTAssertEqual(samples[q + 1_000], Float(48_000 + q + 1_001) / 1e6, accuracy: 1e-7)
    }

    func testSameTakeAcrossSegmentsIsSeamless() throws {
        let take = Take(name: "1", content: .audio(file: "ramp.wav", offsetSeconds: 0))
        let samples = try render(region(takes: [take], segments: [(0, ticksPerQuarter, 0), (ticksPerQuarter, ticksPerQuarter, 0)]))
        for frame in [q - 1, q, q + 1] { XCTAssertEqual(samples[frame], Float(frame + 1) / 1e6, accuracy: 1e-7) }
    }

    func testMissingTakeLeavesSilence() throws {
        let a = Take(name: "1", content: .audio(file: "a.wav", offsetSeconds: 0))
        var comp = region(takes: [a], segments: [(0, ticksPerQuarter, 0)])
        comp.compSegments.append(CompSegment(start: ticksPerQuarter, length: ticksPerQuarter, takeID: UUID()))
        let samples = try render(comp)
        XCTAssertEqual(Analysis.peak(samples[(q + 10)..<(2 * q)]), 0)
    }

    func testMIDICompPlaysNotesFromSegments() {
        let first = Take(name: "1", content: .midi(notes: [MIDINote(pitch: 60, start: 0, length: 1_920),
                                                           MIDINote(pitch: 62, start: 960, length: 240)]))
        let second = Take(name: "2", content: .midi(notes: [MIDINote(pitch: 70, start: 100, length: 100),
                                                            MIDINote(pitch: 72, start: 1_000, length: 100)]))
        var region = Region(name: "R", start: 0, length: 1_920, content: first.content)
        region.takes = [first, second]
        region.compSegments = [CompSegment(start: 0, length: 960, takeID: first.id),
                               CompSegment(start: 960, length: 960, takeID: second.id)]
        var track = Track(name: "S", kind: .instrument)
        track.regions = [region]
        let events = NoteSequenceBuilder.events(for: track, tempo: TempoMap(sampleRate: 48_000, tempoBPM: 120))
        let ons = events.filter(\.isOn)
        XCTAssertEqual(ons.map(\.pitch), [60, 72], "take 1 before the boundary, take 2 after")
        XCTAssertEqual(events.first { !$0.isOn && $0.pitch == 60 }?.time, 24_000, "cut at the segment end")
    }
}
