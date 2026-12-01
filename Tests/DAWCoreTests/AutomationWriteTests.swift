import XCTest
@testable import DAWCore

@MainActor
final class AutomationWriteTests: XCTestCase {
    private func storeWithLane(points: [AutomationPoint] = []) -> (ProjectStore, UUID, UUID) {
        let (s, audio, _) = Fixture.store()
        let lane = s.addAutomationLane(owner: .track(audio), target: .volume)!
        if !points.isEmpty { s.setAutomationPoints(owner: .track(audio), laneID: lane, points) }
        s.undoManager.removeAllActions()
        return (s, audio, lane)
    }

    private func points(_ s: ProjectStore, _ track: UUID, _ lane: UUID) -> [AutomationPoint] {
        s.automationLane(owner: .track(track), laneID: lane)?.points ?? []
    }

    func testTouchWriteIsOneUndoStepAndReturnsToOriginal() {
        let (s, t, lane) = storeWithLane(points: [AutomationPoint(tick: 0, value: 0.5), AutomationPoint(tick: 1000, value: 0.5),
                                                   AutomationPoint(tick: 1100, value: 0.5), AutomationPoint(tick: 4000, value: 0.5)])
        var changes = 0
        s.onChange = { _ in changes += 1 }
        XCTAssertTrue(s.beginAutomationWrite(owner: .track(t), laneID: lane))
        XCTAssertTrue(s.isWritingAutomation)
        s.writeAutomation(value: 0.8, at: 960)
        s.writeAutomation(value: 0.9, at: 1440)
        s.writeAutomation(value: 1.5, at: 1920)
        XCTAssertEqual(changes, 3, "each write is applied live")
        XCTAssertFalse(s.canUndo, "nothing registered until the pass ends")
        s.endAutomationWrite()
        XCTAssertFalse(s.isWritingAutomation)
        let p = points(s, t, lane)
        XCTAssertEqual(p.map(\.tick), [0, 960, 1440, 1920, 1920 + ProjectStore.automationTouchReturnTicks, 4000])
        XCTAssertEqual(p.map(\.value), [0.5, 0.8, 0.9, 1, 0.5, 0.5])
        XCTAssertEqual(s.undoManager.undoActionName, "Write Automation")
        s.undo()
        XCTAssertEqual(points(s, t, lane).map(\.tick), [0, 1000, 1100, 4000])
        XCTAssertFalse(s.canUndo)
        s.redo()
        XCTAssertEqual(points(s, t, lane), p)
    }

    func testTouchOnEmptyLaneKeepsWrittenValues() {
        let (s, t, lane) = storeWithLane()
        s.beginAutomationWrite(owner: .track(t), laneID: lane)
        s.writeAutomation(value: 0.2, at: 0)
        s.writeAutomation(value: 0.4, at: 960)
        s.endAutomationWrite(at: 5000)
        XCTAssertEqual(points(s, t, lane), [AutomationPoint(tick: 0, value: 0.2), AutomationPoint(tick: 960, value: 0.4)])
    }

    func testLatchHoldsLastValueUntilStop() {
        let (s, t, lane) = storeWithLane(points: [AutomationPoint(tick: 0, value: 0.5), AutomationPoint(tick: 3000, value: 0.1),
                                                   AutomationPoint(tick: 9000, value: 0.7)])
        s.setAutomationMode(trackID: t, .latch)
        s.undoManager.removeAllActions()
        s.beginAutomationWrite(owner: .track(t), laneID: lane)
        s.writeAutomation(value: 0.9, at: 960)
        s.writeAutomation(value: 0.6, at: 1920)
        s.endAutomationWrite(at: 5000)
        XCTAssertEqual(points(s, t, lane), [
            AutomationPoint(tick: 0, value: 0.5), AutomationPoint(tick: 960, value: 0.9),
            AutomationPoint(tick: 1920, value: 0.6), AutomationPoint(tick: 5000, value: 0.6),
            AutomationPoint(tick: 9000, value: 0.7),
        ])
        s.undo()
        XCTAssertEqual(points(s, t, lane).map(\.tick), [0, 3000, 9000])
    }

    func testExplicitModeOverridesTrackMode() {
        let (s, t, lane) = storeWithLane(points: [AutomationPoint(tick: 0, value: 0.5)])
        s.setAutomationMode(trackID: t, .latch)
        s.beginAutomationWrite(owner: .track(t), laneID: lane, mode: .touch)
        s.writeAutomation(value: 1, at: 100)
        s.endAutomationWrite(at: 5000)
        XCTAssertEqual(points(s, t, lane).map(\.tick), [0, 100, 100 + ProjectStore.automationTouchReturnTicks])
    }

    func testEqualValuesAreThinnedAndScrubBackOverwrites() {
        let (s, t, lane) = storeWithLane()
        s.beginAutomationWrite(owner: .track(t), laneID: lane)
        for tick in stride(from: Tick(0), through: 960, by: 96) { s.writeAutomation(value: 0.3, at: tick) }
        XCTAssertEqual(points(s, t, lane).map(\.tick), [0, 960])
        s.writeAutomation(value: 0.7, at: 1200)
        s.writeAutomation(value: 0.1, at: 500)
        XCTAssertEqual(points(s, t, lane).map(\.tick), [0, 500])
        s.endAutomationWrite()
        XCTAssertEqual(points(s, t, lane).map(\.value), [0.3, 0.1])
    }

    func testCancelRestoresAndRegistersNothing() {
        let (s, t, lane) = storeWithLane(points: [AutomationPoint(tick: 0, value: 0.5)])
        let before = s.project
        s.beginAutomationWrite(owner: .track(t), laneID: lane)
        s.writeAutomation(value: 1, at: 0)
        s.cancelAutomationWrite()
        XCTAssertEqual(s.project, before)
        XCTAssertFalse(s.canUndo)
        XCTAssertFalse(s.isWritingAutomation)
    }

    func testPassWithoutWritesAddsNoStep() {
        let (s, t, lane) = storeWithLane()
        s.beginAutomationWrite(owner: .track(t), laneID: lane)
        s.endAutomationWrite(at: 1000)
        XCTAssertFalse(s.canUndo)
    }

    func testUnknownLaneAndStrayCalls() {
        let (s, t, lane) = storeWithLane()
        XCTAssertFalse(s.beginAutomationWrite(owner: .track(t), laneID: UUID()))
        XCTAssertFalse(s.isInGesture)
        s.writeAutomation(value: 1, at: 0)
        s.endAutomationWrite()
        s.cancelAutomationWrite()
        XCTAssertEqual(points(s, t, lane), [])
        XCTAssertFalse(s.canUndo)
    }

    func testUndoDuringWriteEndsThePass() {
        let (s, t, lane) = storeWithLane()
        s.beginAutomationWrite(owner: .track(t), laneID: lane)
        s.writeAutomation(value: 0.4, at: 0)
        s.undo() // ends the gesture (registering it) then undoes it
        XCTAssertEqual(points(s, t, lane), [])
        XCTAssertFalse(s.isWritingAutomation)
        s.writeAutomation(value: 0.9, at: 10)
        XCTAssertEqual(points(s, t, lane), [], "stale session ignored")
    }

    func testBusAndMasterWrites() {
        let s = ProjectStore()
        let lane = s.addAutomationLane(owner: .master, target: .volume)!
        s.beginAutomationWrite(owner: .master, laneID: lane, mode: .latch)
        s.writeAutomation(value: 0.25, at: 0)
        s.endAutomationWrite(at: 960)
        XCTAssertEqual(s.project.masterAutomation.first?.points.map(\.tick), [0, 960])
        let bus = s.addBus()
        let bl = s.addAutomationLane(owner: .bus(bus), target: .pan)!
        s.beginAutomationWrite(owner: .bus(bus), laneID: bl)
        s.writeAutomation(value: .nan, at: 0)
        s.writeAutomation(value: 0.75, at: 0)
        s.endAutomationWrite()
        XCTAssertEqual(s.bus(id: bus)?.automation.first?.points, [AutomationPoint(tick: 0, value: 0.75)])
    }

    func testBeginWhileWritingEndsPreviousPass() {
        let (s, t, lane) = storeWithLane()
        let pan = s.addAutomationLane(owner: .track(t), target: .pan)!
        s.undoManager.removeAllActions()
        s.beginAutomationWrite(owner: .track(t), laneID: lane)
        s.writeAutomation(value: 0.1, at: 0)
        s.beginAutomationWrite(owner: .track(t), laneID: pan)
        s.writeAutomation(value: 0.9, at: 0)
        s.endAutomationWrite()
        XCTAssertEqual(points(s, t, lane).map(\.value), [0.1])
        XCTAssertEqual(points(s, t, pan).map(\.value), [0.9])
        s.undo()
        XCTAssertEqual(points(s, t, pan), [])
        XCTAssertEqual(points(s, t, lane).map(\.value), [0.1])
    }
}
