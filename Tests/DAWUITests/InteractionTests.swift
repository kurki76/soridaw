import XCTest
import DAWCore
@testable import DAWUI

@MainActor
final class InteractionTests: XCTestCase {
    // 40 px per quarter, 64 px tracks (ArrangeViewState defaults adjusted below)
    func make() -> (ProjectStore, ArrangeViewState, TimelineInteraction, UUID) {
        var p = Project()
        var a = Track(name: "A", kind: .instrument)
        a.regions = [Region(name: "r1", start: 960, length: 960, content: .midi(notes: []))]
        let b = Track(name: "B", kind: .instrument)
        p.tracks = [a, b]
        let ui = ArrangeViewState()
        ui.scale = TimelineScale(pixelsPerQuarter: 40)
        ui.trackHeight = 64
        return (ProjectStore(project: p), ui, TimelineInteraction(), a.regions[0].id)
    }

    func testDragMovesAcrossTracksWithSnapAndSingleUndo() {
        let (store, ui, it, id) = make()
        it.changed(start: CGPoint(x: 60, y: 30), current: CGPoint(x: 103, y: 95), store: store, ui: ui)
        if case .move = it.preview {} else { XCTFail("expected move preview") }
        XCTAssertEqual(store.project.tracks[0].regions.count, 1, "store untouched during drag")
        it.ended(start: CGPoint(x: 60, y: 30), current: CGPoint(x: 103, y: 95), store: store, ui: ui)
        XCTAssertEqual(store.project.tracks[1].regions.first?.id, id)
        XCTAssertEqual(store.project.tracks[1].regions.first?.start, 1920) // 43px ≈ 1032 ticks → 1/16 snap
        store.undoManager.undo()
        XCTAssertEqual(store.project.tracks[0].regions.first?.start, 960)
        XCTAssertEqual(it.preview, .none)
    }

    func testRightEdgeResize() {
        let (store, ui, it, id) = make()
        it.changed(start: CGPoint(x: 79, y: 30), current: CGPoint(x: 119, y: 30), store: store, ui: ui)
        it.ended(start: CGPoint(x: 79, y: 30), current: CGPoint(x: 119, y: 30), store: store, ui: ui)
        XCTAssertEqual(store.region(id: id)?.region.length, 1920)
    }

    func testRubberBandAndClickClears() {
        let (store, ui, it, id) = make()
        it.changed(start: CGPoint(x: 10, y: 200), current: CGPoint(x: 70, y: 10), store: store, ui: ui)
        XCTAssertEqual(store.selection.regionIDs, [id])
        it.ended(start: CGPoint(x: 10, y: 200), current: CGPoint(x: 70, y: 10), store: store, ui: ui)
        it.ended(start: CGPoint(x: 300, y: 30), current: CGPoint(x: 300, y: 30), store: store, ui: ui)
        XCTAssertTrue(store.selection.regionIDs.isEmpty)
    }

    func testDoubleClickOpensRegionAndCreatesMIDI() {
        let (store, ui, it, id) = make()
        var opened: UUID?
        it.onOpenRegion = { opened = $0 }
        for _ in 0..<2 { it.ended(start: CGPoint(x: 60, y: 30), current: CGPoint(x: 60, y: 30), store: store, ui: ui) }
        XCTAssertEqual(opened, id)
        for _ in 0..<2 { it.ended(start: CGPoint(x: 400, y: 100), current: CGPoint(x: 400, y: 100), store: store, ui: ui) }
        XCTAssertEqual(store.project.tracks[1].regions.first?.start, 7680) // 400px = 9600 ticks → bar 3
    }
}
