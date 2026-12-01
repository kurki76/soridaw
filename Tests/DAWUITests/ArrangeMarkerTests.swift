import XCTest
import DAWCore
@testable import DAWUI

/// Marker lane hit-testing, drag math and navigation.
@MainActor
final class ArrangeMarkerTests: XCTestCase {
    private let scale = TimelineScale(pixelsPerQuarter: 40)   // 960 ticks = 40 px

    func testHitPrefersLaterMarkerAndMissesGaps() {
        let a = Marker(name: "Intro", tick: 0), b = Marker(name: "Verse", tick: 960)
        XCTAssertEqual(MarkerLane.hit(x: 10, markers: [a, b], scale: scale), a.id)
        XCTAssertEqual(MarkerLane.hit(x: 42, markers: [a, b], scale: scale), b.id, "overlapping flag: later wins")
        XCTAssertEqual(MarkerLane.hit(x: 37, markers: [a, b], scale: scale), b.id, "small reach left of the line")
        XCTAssertNil(MarkerLane.hit(x: 400, markers: [a, b], scale: scale))
    }

    func testDragSnapsAndClamps() {
        let ts = TimeSignature()
        XCTAssertEqual(MarkerLane.draggedTick(from: 960, dx: 43, scale: scale, snap: .sixteenth, timeSignature: ts), 1920)
        XCTAssertEqual(MarkerLane.draggedTick(from: 960, dx: 43, scale: scale, snap: .bar, timeSignature: ts), 3840, "1992 rounds to the nearest bar line")
        XCTAssertEqual(MarkerLane.draggedTick(from: 960, dx: 43, scale: scale, snap: .sixteenth, timeSignature: ts, bypassSnap: true), 1992)
        XCTAssertEqual(MarkerLane.draggedTick(from: 960, dx: -500, scale: scale, snap: .off, timeSignature: ts), 0)
    }

    func testDraggedTickCommitsThroughMoveMarker() {
        let store = ProjectStore()
        let id = store.addMarker(name: "A", at: 960)
        let tick = MarkerLane.draggedTick(from: 960, dx: 80, scale: scale, snap: .beat, timeSignature: store.project.timeSignature)
        store.moveMarker(id: id, to: tick)
        XCTAssertEqual(store.marker(id: id)?.tick, 2880)
        store.undo()
        XCTAssertEqual(store.marker(id: id)?.tick, 960)
    }

    func testAddAtPlayheadAndNavigate() {
        let engine = SilentEngine()
        let s = SoriSession(store: ProjectStore(), engine: engine, ui: ArrangeViewState())
        engine.seek(to: 1920); s.addMarkerAtPlayhead()
        engine.seek(to: 7680); s.addMarkerAtPlayhead()
        XCTAssertEqual(s.store.sortedMarkers.map(\.tick), [1920, 7680])
        XCTAssertEqual(s.ui.selectedMarkerID, s.store.sortedMarkers.last?.id)

        engine.seek(to: 0)
        s.goToNextMarker(); XCTAssertEqual(engine.transport.position, 1920)
        s.goToNextMarker(); XCTAssertEqual(engine.transport.position, 7680)
        s.goToNextMarker(); XCTAssertEqual(engine.transport.position, 7680, "no marker after the last")
        s.goToPreviousMarker(); XCTAssertEqual(engine.transport.position, 1920)

        s.removeSelectedMarker()
        XCTAssertEqual(s.store.sortedMarkers.map(\.tick), [1920])
    }
}
