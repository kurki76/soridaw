import XCTest
import DAWCore
@testable import DAWUI

/// Ruler, grid and snap following `Project.meterMap`, and the left-edge trim path.
@MainActor
final class ArrangeMeterTests: XCTestCase {
    /// 4/4 for bars 1–2, then 7/8 from bar 3 (0-based bar 2 starts at tick 7680).
    private func project() -> Project {
        var p = Project()
        p.meterChanges = [MeterChange(bar: 2, timeSignature: TimeSignature(numerator: 7, denominator: 8))]
        return p
    }

    func testSnapFollowsMeterChanges() {
        let p = project()
        // 7/8 bar is 3360 ticks: bar 3 = 7680, bar 4 = 11040.
        XCTAssertEqual(SnapGrid.bar.snap(10_000, in: p), 11_040)
        XCTAssertEqual(SnapGrid.beat.snap(7_680 + 500, in: p), 7_680 + 480, "eighth-note beats in 7/8")
        XCTAssertEqual(SnapGrid.bar.snap(10_000, in: p, bypass: true), 10_000)
        XCTAssertEqual(SnapGrid.sixteenth.snap(-50, in: p), 0)
        XCTAssertEqual(SnapGrid.bar.snap(10_000, p.meterMap, mode: .floor), 7_680)
    }

    func testMusicalPositionFollowsMeterChanges() {
        XCTAssertEqual(MusicalPosition(tick: 7_680 + 480 * 3, project: project()).formatted, "3.4.000")
        XCTAssertEqual(MusicalPosition(tick: 11_040, project: project()).formatted, "4.1.000")
    }

    func testGridLinesRestartAtEachBar() {
        let scale = TimelineScale(pixelsPerQuarter: 40)   // beat (quarter) = 40 px, eighth = 20 px
        let lines = GridLines.lines(project().meterMap, scale: scale, from: 7_680, to: 11_040, minSpacing: 12)
        let bars = lines.filter { $0.kind == .bar }.map(\.tick)
        XCTAssertEqual(bars, [7_680, 11_040])
        XCTAssertEqual(lines.first { $0.tick == 7_680 + 480 }?.kind, .beat, "7/8 beats are eighths")
        // Far out, only every 2ⁿ-th bar.
        let far = GridLines.lines(Project().meterMap, scale: TimelineScale(pixelsPerQuarter: 2), from: 0, to: 3_840 * 16, minSpacing: 12)
        XCTAssertTrue(far.allSatisfy { $0.kind == .bar && $0.barIndex % 2 == 0 })
        XCTAssertEqual(GridLines.labelEvery(Project().meterMap, scale: TimelineScale(pixelsPerQuarter: 2)), 8)
    }

    func testLeftTrimUsesTrimRegionAndKeepsControllers() {
        let store = ProjectStore()
        let tid = store.addTrack(kind: .instrument)
        var r = Region(name: "m", start: 0, length: 3_840,
                       content: .midi(notes: [MIDINote(pitch: 60, start: 1_920, length: 240)]))
        r.midiControllers = [MIDIControlEvent(tick: 1_920, kind: .pitchBend, value: 0.5)]
        store.addRegion(r, toTrack: tid)
        store.trimRegion(id: r.id, start: 960, end: 3_840)
        let trimmed = store.region(id: r.id)!.region
        XCTAssertEqual(trimmed.start, 960)
        guard case let .midi(notes) = trimmed.content else { return XCTFail() }
        XCTAssertEqual(notes.map(\.start), [960])
        XCTAssertTrue(trimmed.midiControllers.contains { $0.tick == 960 && $0.kind == .pitchBend })
    }
}
