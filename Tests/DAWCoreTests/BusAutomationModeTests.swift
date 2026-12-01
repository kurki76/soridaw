import XCTest
@testable import DAWCore

@MainActor
final class BusAutomationModeTests: XCTestCase {
    func testSetBusAutomationModeIsOneUndoStepAndNoOpAddsNone() {
        let s = ProjectStore()
        let bus = s.addBus()
        s.undoManager.removeAllActions()
        XCTAssertEqual(s.bus(id: bus)?.automationMode, .read)

        s.setAutomationMode(busID: bus, .read)
        XCTAssertFalse(s.canUndo, "setting the current mode adds no step")

        s.setAutomationMode(busID: bus, .latch)
        XCTAssertEqual(s.bus(id: bus)?.automationMode, .latch)
        XCTAssertEqual(s.undoManager.undoActionName, "Automation Mode")
        s.setAutomationMode(busID: bus, .latch)
        s.undo()
        XCTAssertEqual(s.bus(id: bus)?.automationMode, .read)
        XCTAssertFalse(s.canUndo, "one step only")
        s.redo()
        XCTAssertEqual(s.bus(id: bus)?.automationMode, .latch)

        s.setAutomationMode(busID: UUID(), .touch)
        XCTAssertEqual(s.undoManager.undoActionName, "Automation Mode")
        s.undo()
        XCTAssertEqual(s.bus(id: bus)?.automationMode, .read, "unknown bus adds no step")
    }

    func testBeginWriteUsesBusMode() {
        let s = ProjectStore()
        let bus = s.addBus()
        let lane = s.addAutomationLane(owner: .bus(bus), target: .volume)!

        s.beginAutomationWrite(owner: .bus(bus), laneID: lane)
        XCTAssertEqual(s.automationWrite?.mode, .touch, "read → touch")
        s.cancelAutomationWrite()

        s.setAutomationMode(busID: bus, .latch)
        s.beginAutomationWrite(owner: .bus(bus), laneID: lane)
        XCTAssertEqual(s.automationWrite?.mode, .latch)
        s.writeAutomation(value: 0.25, at: 0)
        s.endAutomationWrite(at: 960)
        XCTAssertEqual(s.bus(id: bus)?.automation.first?.points.map(\.tick), [0, 960], "latch holds to stop")

        s.beginAutomationWrite(owner: .bus(bus), laneID: lane, mode: .touch)
        XCTAssertEqual(s.automationWrite?.mode, .touch, "explicit mode wins")
        s.cancelAutomationWrite()

        s.setAutomationMode(busID: bus, .off)
        s.beginAutomationWrite(owner: .bus(bus), laneID: lane)
        XCTAssertEqual(s.automationWrite?.mode, .touch)
        s.cancelAutomationWrite()
    }

    func testMasterDefaultsToTouch() {
        let s = ProjectStore()
        let lane = s.addAutomationLane(owner: .master, target: .volume)!
        s.beginAutomationWrite(owner: .master, laneID: lane)
        XCTAssertEqual(s.automationWrite?.mode, .touch)
        s.cancelAutomationWrite()
    }

    func testBusModeRoundTripsThroughJSON() throws {
        var b = Bus(name: "FX")
        b.automationMode = .touch
        let decoded = try JSONDecoder().decode(Bus.self, from: JSONEncoder().encode(b))
        XCTAssertEqual(decoded.automationMode, .touch)
    }
}
