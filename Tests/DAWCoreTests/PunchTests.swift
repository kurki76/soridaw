import XCTest
@testable import DAWCore

@MainActor
final class PunchTests: XCTestCase {
    func testSetPunchIsOneUndoStep() {
        let (s, _, _) = Fixture.store()
        s.setPunch(PunchSettings(isEnabled: true, start: 960, end: 3840))
        XCTAssertEqual(s.project.punch, PunchSettings(isEnabled: true, start: 960, end: 3840))
        XCTAssertEqual(s.undoManager.undoActionName, "Punch Range")
        s.undo()
        XCTAssertEqual(s.project.punch, PunchSettings())
        XCTAssertFalse(s.canUndo)
        s.redo()
        XCTAssertEqual(s.project.punch.start, 960)
    }

    func testUnchangedPunchAddsNoUndo() {
        let (s, _, _) = Fixture.store()
        s.setPunch(PunchSettings())
        XCTAssertFalse(s.canUndo)
        s.setPunch(PunchSettings(isEnabled: true, start: 10, end: 20))
        s.undoManager.removeAllActions()
        s.setPunch(PunchSettings(isEnabled: true, start: 20, end: 10)) // normalises to the same value
        XCTAssertFalse(s.canUndo)
    }

    func testReversedRangeIsSwapped() {
        let (s, _, _) = Fixture.store()
        s.setPunch(PunchSettings(isEnabled: true, start: 5000, end: 1000))
        XCTAssertEqual(s.project.punch.start, 1000)
        XCTAssertEqual(s.project.punch.end, 5000)
    }

    func testEmptyRangeGetsMinimumLength() {
        let (s, _, _) = Fixture.store()
        s.setPunch(PunchSettings(isEnabled: true, start: 480, end: 480))
        XCTAssertEqual(s.project.punch.start, 480)
        XCTAssertEqual(s.project.punch.end, 481)
        s.setPunch(PunchSettings(start: maxTimelineTick + 5, end: maxTimelineTick + 9))
        XCTAssertEqual(s.project.punch.start, maxTimelineTick - 1)
        XCTAssertEqual(s.project.punch.end, maxTimelineTick)
    }

    func testNegativeTicksAreClamped() {
        let (s, _, _) = Fixture.store()
        s.setPunch(PunchSettings(isEnabled: true, start: -100, end: 200))
        XCTAssertEqual(s.project.punch, PunchSettings(isEnabled: true, start: 0, end: 200))
        s.setPunch(PunchSettings(isEnabled: false, start: -100, end: -50))
        XCTAssertEqual(s.project.punch, PunchSettings(isEnabled: false, start: 0, end: 1))
    }

    func testPunchSurvivesSaveAndOpen() throws {
        let (s, _, _) = Fixture.store()
        s.setPunch(PunchSettings(isEnabled: true, start: 1920, end: 7680))
        let dir = try Fixture.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("P.soridaw")
        try s.save(to: url)
        let s2 = try ProjectStore.open(url)
        XCTAssertEqual(s2.project.punch, PunchSettings(isEnabled: true, start: 1920, end: 7680))
    }
}
