import XCTest
@testable import DAWCore

@MainActor
final class UndoGestureTests: XCTestCase {
    func testEachCommitIsItsOwnUndoStep() {
        let (s, _, inst) = Fixture.store()
        let r = Fixture.midi(start: 0, length: 960)
        s.addRegion(r, toTrack: inst)
        s.moveRegion(id: r.id, toTrack: inst, start: 960)
        s.moveRegion(id: r.id, toTrack: inst, start: 1920)
        XCTAssertEqual(s.undoManager.undoActionName, "Move Region")
        s.undo()
        XCTAssertEqual(s.region(id: r.id)?.region.start, 960)
        s.undo()
        XCTAssertEqual(s.region(id: r.id)?.region.start, 0)
        s.undo()
        XCTAssertNil(s.region(id: r.id))
        XCTAssertFalse(s.canUndo)
        s.redo(); s.redo(); s.redo()
        XCTAssertEqual(s.region(id: r.id)?.region.start, 1920)
        XCTAssertFalse(s.canRedo)
    }

    func testNoOpEditRegistersNothing() {
        let (s, _, inst) = Fixture.store()
        var calls = 0
        s.onChange = { _ in calls += 1 }
        s.updateTrack(id: inst) { _ in }
        s.updateTrack(id: UUID()) { $0.name = "x" }
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(s.canUndo)
    }

    func testOnChangeFiresForEditsAndUndo() {
        let (s, _, inst) = Fixture.store()
        var seen: [Project] = []
        s.onChange = { seen.append($0) }
        s.renameTrack(id: inst, to: "Lead")
        s.undo()
        XCTAssertEqual(seen.count, 2)
        XCTAssertEqual(seen.last, s.project)
        XCTAssertNotEqual(s.track(id: inst)?.name, "Lead")
    }

    func testGestureGroupsEditsIntoOneUndoStep() {
        let (s, _, inst) = Fixture.store()
        let r = Fixture.midi(start: 0, length: 960)
        s.addRegion(r, toTrack: inst)
        var calls = 0
        s.onChange = { _ in calls += 1 }

        s.beginGesture("Drag Region")
        XCTAssertTrue(s.isInGesture)
        for x in stride(from: Tick(100), through: 1000, by: 100) { s.moveRegion(id: r.id, toTrack: inst, start: x) }
        XCTAssertEqual(calls, 10, "engine still sees live edits")
        XCTAssertEqual(s.region(id: r.id)?.region.start, 1000)
        s.endGesture()
        XCTAssertFalse(s.isInGesture)
        XCTAssertEqual(s.undoManager.undoActionName, "Drag Region")

        s.undo()
        XCTAssertEqual(s.region(id: r.id)?.region.start, 0)
        s.redo()
        XCTAssertEqual(s.region(id: r.id)?.region.start, 1000)
        s.undo(); s.undo()
        XCTAssertNil(s.region(id: r.id), "previous step (add) is separate")
    }

    func testNestedGestureUsesOuterNameAndSingleStep() {
        let (s, _, inst) = Fixture.store()
        s.beginGesture("Outer")
        s.renameTrack(id: inst, to: "A")
        s.beginGesture("Inner")
        s.renameTrack(id: inst, to: "B")
        s.endGesture()
        XCTAssertTrue(s.isInGesture)
        s.endGesture()
        XCTAssertEqual(s.undoManager.undoActionName, "Outer")
        s.undo()
        XCTAssertEqual(s.track(id: inst)?.name, "Inst 1")
        XCTAssertFalse(s.canUndo)
    }

    func testGestureWithoutNetChangeRegistersNothing() {
        let (s, _, inst) = Fixture.store()
        s.beginGesture("Drag")
        s.renameTrack(id: inst, to: "Temp")
        s.renameTrack(id: inst, to: "Inst 1")
        s.endGesture()
        XCTAssertFalse(s.canUndo)
        s.beginGesture("Nothing")
        s.endGesture()
        XCTAssertFalse(s.canUndo)
    }

    func testCancelGestureRestoresProject() {
        let (s, _, inst) = Fixture.store()
        let before = s.project
        var last: Project?
        s.onChange = { last = $0 }
        s.beginGesture("Drag")
        s.beginGesture("Nested")
        s.renameTrack(id: inst, to: "Changed")
        s.cancelGesture()
        XCTAssertFalse(s.isInGesture)
        XCTAssertEqual(s.project, before)
        XCTAssertEqual(last, before)
        XCTAssertFalse(s.canUndo)
        s.cancelGesture() // no-op without gesture
        s.endGesture()    // no-op without gesture
        XCTAssertEqual(s.project, before)
    }

    func testCancelUnchangedGestureDoesNotNotify() {
        let (s, _, _) = Fixture.store()
        var calls = 0
        s.onChange = { _ in calls += 1 }
        s.beginGesture("Drag")
        s.cancelGesture()
        XCTAssertEqual(calls, 0)
    }

    func testUndoEndsOpenGestureFirst() {
        let (s, _, inst) = Fixture.store()
        s.renameTrack(id: inst, to: "First")
        s.beginGesture("Drag")
        s.renameTrack(id: inst, to: "Second")
        s.undo()
        XCTAssertFalse(s.isInGesture)
        XCTAssertEqual(s.track(id: inst)?.name, "First")
        s.beginGesture("Drag")
        s.redo() // ends the empty gesture, then redoes
        XCTAssertEqual(s.track(id: inst)?.name, "Second")
        s.undo(); s.undo(); s.undo() // extra undo is safe
        XCTAssertEqual(s.track(id: inst)?.name, "Inst 1")
        s.redo(); s.redo(); s.redo()
        XCTAssertEqual(s.track(id: inst)?.name, "Second")
    }

    func testUndoPrunesSelection() {
        let (s, _, inst) = Fixture.store()
        let r = Fixture.midi(start: 0, length: 960)
        s.addRegion(r, toTrack: inst)
        s.selection.regionIDs = [r.id]
        s.undo()
        XCTAssertTrue(s.selection.regionIDs.isEmpty)
        let t = s.addTrack(kind: .audio)
        XCTAssertEqual(s.selection.trackID, t)
        s.undo()
        XCTAssertNil(s.selection.trackID)
    }

    func testDeferredOverlapResolutionDuringGesture() {
        let (s, _, inst) = Fixture.store()
        let victim = Fixture.midi("V", start: 960, length: 960)
        let dragged = Fixture.midi("D", start: 0, length: 480)
        s.addRegion(victim, toTrack: inst)
        s.addRegion(dragged, toTrack: inst)

        s.beginGesture("Drag")
        s.moveRegion(id: dragged.id, toTrack: inst, start: 1200) // passes over the victim
        XCTAssertEqual(s.region(id: victim.id)?.region.length, 960, "not trimmed mid-drag")
        s.moveRegion(id: dragged.id, toTrack: inst, start: 3000) // ends clear of it
        s.endGesture()
        XCTAssertEqual(s.region(id: victim.id)?.region, victim)

        s.beginGesture("Drag")
        s.moveRegion(id: dragged.id, toTrack: inst, start: 1500)
        s.endGesture()
        XCTAssertEqual(s.region(id: victim.id)?.region.length, 540, "trimmed once, at the end")
        s.undo()
        XCTAssertEqual(s.region(id: victim.id)?.region, victim)
        XCTAssertEqual(s.region(id: dragged.id)?.region.start, 3000)
    }

    func testGestureEndingInPlaceStillResolvesOverlap() {
        // Drag starts on top of an overlapping pair added with .allow; ending resolves it.
        let (s, _, inst) = Fixture.store(policy: .allow)
        let a = Fixture.midi(start: 0, length: 960), b = Fixture.midi(start: 480, length: 960)
        s.addRegion(a, toTrack: inst); s.addRegion(b, toTrack: inst)
        s.overlapPolicy = .trimUnderlying
        s.beginGesture("Nudge")
        s.moveRegion(id: b.id, toTrack: inst, start: 480) // no net move
        s.endGesture()
        XCTAssertEqual(s.region(id: a.id)?.region.length, 480)
        XCTAssertEqual(s.undoManager.undoActionName, "Nudge")
    }

    func testDirectUndoManagerUndoDuringGestureAbandonsGesture() {
        let (s, _, inst) = Fixture.store()
        s.renameTrack(id: inst, to: "First")
        s.beginGesture("Drag")
        s.renameTrack(id: inst, to: "Dragging")
        s.undoManager.undo() // bypasses store.undo()
        XCTAssertFalse(s.isInGesture)
        XCTAssertEqual(s.track(id: inst)?.name, "Inst 1")
        s.endGesture() // stale; must not clobber
        XCTAssertEqual(s.track(id: inst)?.name, "Inst 1")
        s.redo()
        XCTAssertEqual(s.track(id: inst)?.name, "First")
    }
}
