import XCTest
@testable import DAWCore

@MainActor
final class MarkerTests: XCTestCase {
    func testAddMarkerTrimsNameDefaultsAndClamps() {
        let s = ProjectStore()
        let a = s.addMarker(name: "  Verse \n", at: 3840)
        let b = s.addMarker(name: "   ", at: -10)
        let c = s.addMarker(name: "End", at: .max)
        XCTAssertEqual(s.marker(id: a)?.name, "Verse")
        XCTAssertEqual(s.marker(id: a)?.tick, 3840)
        XCTAssertEqual(s.marker(id: b)?.name, "Marker 2")
        XCTAssertEqual(s.marker(id: b)?.tick, 0)
        XCTAssertEqual(s.marker(id: c)?.tick, maxTimelineTick)
        XCTAssertEqual(s.project.markers.map(\.id), [a, b, c], "stored in insertion order")
        XCTAssertEqual(s.undoManager.undoActionName, "Add Marker")
    }

    func testAddMarkerUndoRedo() {
        let s = ProjectStore()
        let id = s.addMarker(name: "Chorus", at: 960)
        s.undo()
        XCTAssertNil(s.marker(id: id))
        XCTAssertTrue(s.project.markers.isEmpty)
        s.redo()
        XCTAssertEqual(s.marker(id: id)?.name, "Chorus")
    }

    func testRenameMarker() {
        let s = ProjectStore()
        let id = s.addMarker(name: "A", at: 0)
        s.renameMarker(id: id, to: "  Intro ")
        XCTAssertEqual(s.marker(id: id)?.name, "Intro")
        XCTAssertEqual(s.undoManager.undoActionName, "Rename Marker")
        s.undoManager.removeAllActions()
        s.renameMarker(id: id, to: "  ")
        s.renameMarker(id: UUID(), to: "X")
        XCTAssertEqual(s.marker(id: id)?.name, "Intro")
        XCTAssertFalse(s.canUndo)
        s.renameMarker(id: id, to: "Outro")
        s.undo()
        XCTAssertEqual(s.marker(id: id)?.name, "Intro")
        s.redo()
        XCTAssertEqual(s.marker(id: id)?.name, "Outro")
    }

    func testMoveMarker() {
        let s = ProjectStore()
        let id = s.addMarker(name: "A", at: 960)
        s.moveMarker(id: id, to: 1920)
        XCTAssertEqual(s.marker(id: id)?.tick, 1920)
        XCTAssertEqual(s.undoManager.undoActionName, "Move Marker")
        s.moveMarker(id: id, to: -5)
        XCTAssertEqual(s.marker(id: id)?.tick, 0)
        s.undo()
        XCTAssertEqual(s.marker(id: id)?.tick, 1920)
        s.undo()
        XCTAssertEqual(s.marker(id: id)?.tick, 960)
        s.redo()
        XCTAssertEqual(s.marker(id: id)?.tick, 1920)
    }

    func testRemoveMarker() {
        let s = ProjectStore()
        let a = s.addMarker(name: "A", at: 0)
        let b = s.addMarker(name: "B", at: 960)
        s.undoManager.removeAllActions()
        s.removeMarker(id: UUID())
        XCTAssertFalse(s.canUndo)
        s.removeMarker(id: a)
        XCTAssertEqual(s.project.markers.map(\.id), [b])
        XCTAssertEqual(s.undoManager.undoActionName, "Delete Marker")
        s.undo()
        XCTAssertEqual(s.project.markers.map(\.id), [a, b])
        s.redo()
        XCTAssertEqual(s.project.markers.map(\.id), [b])
    }

    func testNavigationUsesTickOrder() {
        let s = ProjectStore()
        let late = s.addMarker(name: "Late", at: 7680)
        let early = s.addMarker(name: "Early", at: 960)
        let mid = s.addMarker(name: "Mid", at: 3840)
        let tie = s.addMarker(name: "Tie", at: 3840)
        XCTAssertEqual(s.sortedMarkers.map(\.id), [early, mid, tie, late])

        XCTAssertEqual(s.nextMarker(after: 0)?.id, early)
        XCTAssertEqual(s.nextMarker(after: 960)?.id, mid, "strictly after")
        XCTAssertEqual(s.nextMarker(after: 3840)?.id, late)
        XCTAssertNil(s.nextMarker(after: 7680))

        XCTAssertEqual(s.previousMarker(before: 10_000)?.id, late)
        XCTAssertEqual(s.previousMarker(before: 7680)?.id, tie, "strictly before; ties → last inserted")
        XCTAssertEqual(s.previousMarker(before: 3840)?.id, early)
        XCTAssertNil(s.previousMarker(before: 960))
    }

    func testNavigationWithoutMarkers() {
        let s = ProjectStore()
        XCTAssertNil(s.nextMarker(after: 0))
        XCTAssertNil(s.previousMarker(before: 100))
        XCTAssertTrue(s.sortedMarkers.isEmpty)
    }

    func testMarkersSurviveSaveAndOpen() throws {
        let dir = try Fixture.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ProjectStore()
        s.addMarker(name: "Bridge", at: 1920)
        let url = dir.appendingPathComponent("M.soridaw")
        try s.save(to: url)
        let opened = try ProjectStore.open(url)
        XCTAssertEqual(opened.project.markers, s.project.markers)
    }
}
