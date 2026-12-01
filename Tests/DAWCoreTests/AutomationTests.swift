import XCTest
@testable import DAWCore

@MainActor
final class AutomationTests: XCTestCase {
    func testAddLaneValidatesOwnerAndTarget() {
        let (s, audio, _) = Fixture.store()
        let bus = s.addBus()
        let slot = EffectSlot(kind: .delay)
        s.updateTrack(id: audio) { $0.effects = [slot] }
        let send = s.addSend(trackID: audio, busID: bus)!
        s.undoManager.removeAllActions()

        XCTAssertNotNil(s.addAutomationLane(owner: .track(audio), target: .volume))
        XCTAssertNotNil(s.addAutomationLane(owner: .track(audio), target: .pan))
        XCTAssertNotNil(s.addAutomationLane(owner: .track(audio), target: .mute))
        XCTAssertNotNil(s.addAutomationLane(owner: .track(audio), target: .sendLevel(send)))
        XCTAssertNotNil(s.addAutomationLane(owner: .track(audio), target: .effect(slot.id, "time")))
        XCTAssertNotNil(s.addAutomationLane(owner: .bus(bus), target: .pan))
        XCTAssertNotNil(s.addAutomationLane(owner: .master, target: .volume))
        XCTAssertEqual(s.undoManager.undoActionName, "Add Automation Lane")
        s.undoManager.removeAllActions()

        XCTAssertNil(s.addAutomationLane(owner: .track(UUID()), target: .volume))
        XCTAssertNil(s.addAutomationLane(owner: .bus(UUID()), target: .volume))
        XCTAssertNil(s.addAutomationLane(owner: .master, target: .pan))
        XCTAssertNil(s.addAutomationLane(owner: .track(audio), target: .sendLevel(UUID())))
        XCTAssertNil(s.addAutomationLane(owner: .bus(bus), target: .sendLevel(send)))
        XCTAssertNil(s.addAutomationLane(owner: .track(audio), target: .effect(UUID(), "time")))
        XCTAssertNil(s.addAutomationLane(owner: .track(audio), target: .effect(slot.id, "")))
        XCTAssertNil(s.addAutomationLane(owner: .bus(bus), target: .effect(slot.id, "time")))
        let existing = s.automationLanes(owner: .track(audio)).first!.id
        XCTAssertEqual(s.addAutomationLane(owner: .track(audio), target: .volume), existing, "no duplicate lane")
        XCTAssertFalse(s.canUndo)
        XCTAssertEqual(s.automationLanes(owner: .track(audio)).count, 5)
        XCTAssertEqual(s.project.masterAutomation.count, 1)
        XCTAssertEqual(s.automationLanes(owner: .bus(UUID())), [])
    }

    func testRemoveLaneUndoRedo() {
        let (s, _, inst) = Fixture.store()
        let lane = s.addAutomationLane(owner: .track(inst), target: .volume)!
        s.removeAutomationLane(owner: .track(inst), laneID: lane)
        XCTAssertEqual(s.automationLanes(owner: .track(inst)), [])
        XCTAssertEqual(s.undoManager.undoActionName, "Delete Automation Lane")
        s.undo()
        XCTAssertNotNil(s.automationLane(owner: .track(inst), laneID: lane))
        s.redo()
        XCTAssertNil(s.automationLane(owner: .track(inst), laneID: lane))
        s.undoManager.removeAllActions()
        s.removeAutomationLane(owner: .track(inst), laneID: lane)
        XCTAssertFalse(s.canUndo)
    }

    func testSetPointsSortsClampsAndDropsNaN() {
        let s = ProjectStore()
        let lane = s.addAutomationLane(owner: .master, target: .volume)!
        s.setAutomationPoints(owner: .master, laneID: lane, [
            AutomationPoint(tick: 960, value: 2),
            AutomationPoint(tick: -5, value: 0.3, curve: .hold),
            AutomationPoint(tick: 480, value: .nan),
            AutomationPoint(tick: 960, value: -1),
        ])
        let points = s.automationLane(owner: .master, laneID: lane)!.points
        XCTAssertEqual(points, [AutomationPoint(tick: 0, value: 0.3, curve: .hold),
                                AutomationPoint(tick: 960, value: 1), AutomationPoint(tick: 960, value: 0)],
                       "stable for equal ticks (vertical jump)")
        XCTAssertEqual(s.undoManager.undoActionName, "Edit Automation")
        XCTAssertEqual(s.automationLane(owner: .master, laneID: lane)?.value(at: 500), 0.3)
        s.undo()
        XCTAssertEqual(s.automationLane(owner: .master, laneID: lane)?.points, [])
        s.redo()
        XCTAssertEqual(s.automationLane(owner: .master, laneID: lane)?.points.count, 3)
        s.undoManager.removeAllActions()
        s.setAutomationPoints(owner: .master, laneID: lane, points)
        s.setAutomationPoints(owner: .master, laneID: UUID(), points)
        XCTAssertFalse(s.canUndo)
    }

    func testAddAndRemovePoints() {
        let (s, audio, _) = Fixture.store()
        let lane = s.addAutomationLane(owner: .track(audio), target: .pan)!
        s.addAutomationPoint(owner: .track(audio), laneID: lane, AutomationPoint(tick: 1920, value: 0.2))
        s.addAutomationPoint(owner: .track(audio), laneID: lane, AutomationPoint(tick: 0, value: 0.5))
        s.addAutomationPoint(owner: .track(audio), laneID: lane, AutomationPoint(tick: 1920, value: 0.9))
        XCTAssertEqual(s.automationLane(owner: .track(audio), laneID: lane)?.points.map(\.value), [0.5, 0.9])
        XCTAssertEqual(s.undoManager.undoActionName, "Add Automation Point")
        s.addAutomationPoint(owner: .track(audio), laneID: lane, AutomationPoint(tick: 3840, value: 0))
        s.removeAutomationPoints(owner: .track(audio), laneID: lane, in: 1000...3840)
        XCTAssertEqual(s.automationLane(owner: .track(audio), laneID: lane)?.points.map(\.tick), [0])
        XCTAssertEqual(s.undoManager.undoActionName, "Delete Automation Points")
        s.undo()
        XCTAssertEqual(s.automationLane(owner: .track(audio), laneID: lane)?.points.map(\.tick), [0, 1920, 3840])
    }

    func testBusLanesAndEnable() {
        let s = ProjectStore()
        let bus = s.addBus()
        let lane = s.addAutomationLane(owner: .bus(bus), target: .volume)!
        s.setAutomationPoints(owner: .bus(bus), laneID: lane, [AutomationPoint(tick: 0, value: 0.25)])
        s.setAutomationLaneEnabled(owner: .bus(bus), laneID: lane, false)
        XCTAssertEqual(s.bus(id: bus)?.automation.first?.isEnabled, false)
        XCTAssertEqual(s.undoManager.undoActionName, "Disable Automation")
        s.undo()
        XCTAssertEqual(s.bus(id: bus)?.automation.first?.isEnabled, true)
        XCTAssertEqual(s.bus(id: bus)?.automation.first?.points.first?.value, 0.25)
    }

    func testAutomationModeOnTrack() {
        let (s, audio, _) = Fixture.store()
        s.setAutomationMode(trackID: audio, .latch)
        XCTAssertEqual(s.track(id: audio)?.automationMode, .latch)
        XCTAssertEqual(s.undoManager.undoActionName, "Automation Mode")
        s.undoManager.removeAllActions()
        s.setAutomationMode(trackID: audio, .latch)
        XCTAssertFalse(s.canUndo)
        s.setAutomationMode(trackID: audio, .off)
        s.undo()
        XCTAssertEqual(s.track(id: audio)?.automationMode, .latch)
    }

    func testRemoveTrackEffectDropsItsLanes() {
        let (s, audio, _) = Fixture.store()
        let a = EffectSlot(kind: .eq), b = EffectSlot(kind: .delay)
        s.updateTrack(id: audio) { $0.effects = [a, b] }
        _ = s.addAutomationLane(owner: .track(audio), target: .effect(a.id, "lowGain"))
        let keep = s.addAutomationLane(owner: .track(audio), target: .effect(b.id, "mix"))!
        s.removeTrackEffect(trackID: audio, slotID: a.id)
        XCTAssertEqual(s.track(id: audio)?.effects.map(\.id), [b.id])
        XCTAssertEqual(s.track(id: audio)?.automation.map(\.id), [keep])
        s.undo()
        XCTAssertEqual(s.track(id: audio)?.automation.count, 2)
    }

    func testAutomationStaysOnTrackWhenRegionsMoveOrCopy() {
        let (s, _, inst) = Fixture.store()
        let r = Fixture.midi(start: 0, length: 960)
        s.addRegion(r, toTrack: inst)
        let lane = s.addAutomationLane(owner: .track(inst), target: .volume)!
        s.setAutomationPoints(owner: .track(inst), laneID: lane, [AutomationPoint(tick: 0, value: 0.1),
                                                                   AutomationPoint(tick: 960, value: 0.9)])
        let before = s.automationLanes(owner: .track(inst))
        s.moveRegion(id: r.id, toTrack: inst, start: 3840)
        s.duplicateRegion(id: r.id)
        let clip = s.copyRegions(ids: [r.id])
        s.pasteRegions(clip, toTrack: inst, at: 7680)
        XCTAssertEqual(s.automationLanes(owner: .track(inst)), before)
    }
}
