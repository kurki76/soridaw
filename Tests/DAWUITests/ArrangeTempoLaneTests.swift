import XCTest
import DAWCore
@testable import DAWUI

/// Tempo & meter lane flags, hit-testing and edits.
@MainActor
final class ArrangeTempoLaneTests: XCTestCase {
    private let scale = TimelineScale(pixelsPerQuarter: 40)   // 960 ticks = 40 px

    private func project() -> Project {
        var p = Project(tempoBPM: 100)
        p.tempoChanges = [TempoChange(tick: 7_680, bpm: 140)]
        p.meterChanges = [MeterChange(bar: 4, timeSignature: TimeSignature(numerator: 3, denominator: 4))]
        return p
    }

    func testFlagsIncludeInitialValues() {
        let p = project()
        XCTAssertEqual(TempoLane.tempoFlags(p), [.init(tick: 0, bpm: 100), .init(tick: 7_680, bpm: 140)])
        XCTAssertEqual(TempoLane.meterFlags(p).map(\.bar), [0, 4])
        XCTAssertEqual(TempoLane.meterFlags(p).last?.tick, 15_360)
        XCTAssertEqual(TempoLane.tempoLabel(120), "♩ 120")
        XCTAssertEqual(TempoLane.tempoLabel(92.5), "♩ 92.50")
        XCTAssertEqual(TempoLane.meterLabel(TimeSignature(numerator: 7, denominator: 8)), "7/8")
    }

    func testHitTesting() {
        let p = project()
        XCTAssertEqual(TempoLane.hitTempo(x: 5, in: p, scale: scale), 0)
        XCTAssertEqual(TempoLane.hitTempo(x: 322, in: p, scale: scale), 7_680)
        XCTAssertNil(TempoLane.hitTempo(x: 200, in: p, scale: scale))
        XCTAssertEqual(TempoLane.hitMeter(x: 642, in: p, scale: scale), 4)
        XCTAssertNil(TempoLane.hitMeter(x: 400, in: p, scale: scale))
    }

    func testNearestBarAndMovingMeter() {
        let p = project()
        XCTAssertEqual(TempoLane.nearestBar(3_840 * 2 + 100, in: p), 2)
        XCTAssertEqual(TempoLane.nearestBar(3_840 * 2 + 3_000, in: p), 3)
        XCTAssertEqual(TempoLane.movingMeter(in: p, from: 4, to: 6), [MeterChange(bar: 6, timeSignature: TimeSignature(numerator: 3, denominator: 4))])
        XCTAssertNil(TempoLane.movingMeter(in: p, from: 0, to: 2), "the initial signature does not move")
        XCTAssertNil(TempoLane.movingMeter(in: p, from: 4, to: 4))
    }

    func testStoreEditsFromTheLane() {
        let store = ProjectStore()
        store.addTempoChange(at: 3_840, bpm: 90)
        store.moveTempoChange(at: 3_840, to: 7_680)
        XCTAssertEqual(TempoLane.tempoFlags(store.project).map(\.tick), [0, 7_680])
        store.addMeterChange(atBar: 2, TimeSignature(numerator: 6, denominator: 8))
        if let moved = TempoLane.movingMeter(in: store.project, from: 2, to: 3) { store.setMeterChanges(moved) }
        XCTAssertEqual(store.project.meterChanges.map(\.bar), [3])
        XCTAssertEqual(SnapGrid.bar.snap(3_840 * 3 + 2_000, in: store.project), 3_840 * 3 + 2_880, "6/8 bar after the change")
    }
}
