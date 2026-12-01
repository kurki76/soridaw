import XCTest
@testable import DAWCore

@MainActor
final class RecordingSettingsTests: XCTestCase {
    func testSetTrackInputIsUndoableAndSanitized() {
        let (s, a, _) = Fixture.store()
        s.setTrackInput(id: a, TrackInput(firstChannel: 2, isStereo: true))
        XCTAssertEqual(s.track(id: a)?.input, TrackInput(firstChannel: 2, isStereo: true))
        XCTAssertEqual(s.undoManager.undoActionName, "Track Input")
        s.setTrackInput(id: a, TrackInput(firstChannel: -3, isStereo: false))
        XCTAssertEqual(s.track(id: a)?.input, TrackInput(firstChannel: 0, isStereo: false))
        s.undo()
        XCTAssertEqual(s.track(id: a)?.input, TrackInput(firstChannel: 2, isStereo: true))
        s.undo()
        XCTAssertEqual(s.track(id: a)?.input, TrackInput())
        XCTAssertFalse(s.canUndo)
        s.redo()
        XCTAssertEqual(s.track(id: a)?.input.firstChannel, 2)
    }

    func testSetTrackInputIgnoresInstrumentAndUnknownTracks() {
        let (s, _, inst) = Fixture.store()
        s.setTrackInput(id: inst, TrackInput(firstChannel: 1, isStereo: true))
        s.setTrackInput(id: UUID(), TrackInput(firstChannel: 1, isStereo: true))
        XCTAssertEqual(s.track(id: inst)?.input, TrackInput())
        XCTAssertFalse(s.canUndo)
    }

    func testSameInputRegistersNoUndo() {
        let (s, a, _) = Fixture.store()
        s.setTrackInput(id: a, TrackInput(firstChannel: 1))
        s.undoManager.removeAllActions()
        s.setTrackInput(id: a, TrackInput(firstChannel: 1))
        XCTAssertFalse(s.canUndo)
    }

    func testSetInputMonitoring() {
        let (s, a, inst) = Fixture.store()
        s.setInputMonitoring(id: a, true)
        XCTAssertEqual(s.track(id: a)?.isInputMonitored, true)
        XCTAssertEqual(s.undoManager.undoActionName, "Monitor Input")
        s.setInputMonitoring(id: a, false)
        XCTAssertEqual(s.track(id: a)?.isInputMonitored, false)
        XCTAssertEqual(s.undoManager.undoActionName, "Stop Monitoring Input")
        s.undo()
        XCTAssertEqual(s.track(id: a)?.isInputMonitored, true)
        s.undo()
        XCTAssertEqual(s.track(id: a)?.isInputMonitored, false)
        s.redo()
        XCTAssertEqual(s.track(id: a)?.isInputMonitored, true)

        s.setInputMonitoring(id: inst, true)
        XCTAssertEqual(s.track(id: inst)?.isInputMonitored, false, "instrument tracks have no audio input")
    }

    func testSetCountInClampsAndUndoes() {
        let s = ProjectStore()
        s.setCountIn(bars: 2)
        XCTAssertEqual(s.project.countInBars, 2)
        XCTAssertEqual(s.undoManager.undoActionName, "Count-In")
        s.setCountIn(bars: 9)
        XCTAssertEqual(s.project.countInBars, ProjectStore.maxCountInBars)
        s.setCountIn(bars: -1)
        XCTAssertEqual(s.project.countInBars, 0)
        s.undo()
        XCTAssertEqual(s.project.countInBars, 4)
        s.undo()
        XCTAssertEqual(s.project.countInBars, 2)
        s.undo()
        XCTAssertEqual(s.project.countInBars, 0)
        XCTAssertFalse(s.canUndo)
        s.redo()
        XCTAssertEqual(s.project.countInBars, 2)
    }

    func testCountInNoOpRegistersNothing() {
        let s = ProjectStore()
        s.setCountIn(bars: 0)
        s.setCountIn(bars: -4)
        XCTAssertFalse(s.canUndo)
    }
}
