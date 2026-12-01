import XCTest
@testable import DAWCore

@MainActor
final class BusTests: XCTestCase {
    func testAddBusNamesColorsAndUndo() {
        let s = ProjectStore()
        let a = s.addBus(name: "  Reverb ")
        let b = s.addBus()
        XCTAssertEqual(s.bus(id: a)?.name, "Reverb")
        XCTAssertEqual(s.bus(id: b)?.name, "Bus 2")
        XCTAssertEqual(s.bus(id: b)?.colorIndex, 1)
        XCTAssertEqual(s.undoManager.undoActionName, "Add Bus")
        s.undo()
        XCTAssertNil(s.bus(id: b))
        s.redo()
        XCTAssertEqual(s.project.buses.map(\.id), [a, b])
    }

    func testUpdateBusClampsAndKeepsID() {
        let s = ProjectStore()
        let id = s.addBus(name: "FX")
        s.updateBus(id: id) { b in
            b.id = UUID(); b.volume = 5; b.pan = -3; b.colorIndex = -1; b.name = "   "; b.isMuted = true
        }
        let b = s.bus(id: id)!
        XCTAssertEqual(b.volume, 2); XCTAssertEqual(b.pan, -1)
        XCTAssertEqual(b.colorIndex, ProjectStore.trackColorCount - 1)
        XCTAssertEqual(b.name, "FX")
        XCTAssertTrue(b.isMuted)
        s.updateBus(id: id) { $0.volume = .nan }
        XCTAssertEqual(s.bus(id: id)?.volume, 2)
        s.renameBus(id: id, to: " Delay ")
        XCTAssertEqual(s.bus(id: id)?.name, "Delay")
        XCTAssertEqual(s.undoManager.undoActionName, "Rename Bus")
        s.undoManager.removeAllActions()
        s.renameBus(id: id, to: " ")
        s.updateBus(id: UUID()) { $0.volume = 0 }
        s.updateBus(id: id) { _ in }
        XCTAssertFalse(s.canUndo)
        s.undoManager.removeAllActions()
    }

    func testMoveBus() {
        let s = ProjectStore()
        let a = s.addBus(), b = s.addBus(), c = s.addBus()
        s.moveBus(id: a, to: 99)
        XCTAssertEqual(s.project.buses.map(\.id), [b, c, a])
        s.moveBus(id: a, to: -1)
        XCTAssertEqual(s.project.buses.map(\.id), [a, b, c])
        s.undo()
        XCTAssertEqual(s.project.buses.map(\.id), [b, c, a])
    }

    func testBusEffectsAddRemoveReorderEdit() {
        let s = ProjectStore()
        let bus = s.addBus()
        let rev = EffectSlot(kind: .reverb), comp = EffectSlot(kind: .compressor), eq = EffectSlot(kind: .eq)
        s.addBusEffect(rev, toBus: bus)
        s.addBusEffect(comp, toBus: bus, at: 0)
        s.addBusEffect(eq, toBus: bus, at: 50)
        XCTAssertEqual(s.bus(id: bus)?.effects.map(\.id), [comp.id, rev.id, eq.id])
        XCTAssertEqual(s.undoManager.undoActionName, "Add Effect")
        s.undoManager.removeAllActions()
        s.addBusEffect(rev, toBus: bus)
        s.addBusEffect(EffectSlot(kind: .gate), toBus: UUID())
        XCTAssertFalse(s.canUndo, "duplicate slot / missing bus ignored")

        s.moveBusEffect(busID: bus, slotID: eq.id, to: 0)
        XCTAssertEqual(s.bus(id: bus)?.effects.map(\.id), [eq.id, comp.id, rev.id])
        s.updateBusEffect(busID: bus, slotID: rev.id) { slot in
            slot.parameters = ["mix": 2, "size": -1, "bad": .nan]; slot.isBypassed = true; slot.kind = .gate
        }
        let edited = s.bus(id: bus)!.effects[2]
        XCTAssertEqual(edited.parameters, ["mix": 1, "size": 0])
        XCTAssertTrue(edited.isBypassed)
        XCTAssertEqual(edited.kind, .reverb)

        let lane = s.addAutomationLane(owner: .bus(bus), target: .effect(rev.id, "mix"))
        XCTAssertNotNil(lane)
        s.removeBusEffect(busID: bus, slotID: rev.id)
        XCTAssertEqual(s.bus(id: bus)?.effects.map(\.id), [eq.id, comp.id])
        XCTAssertEqual(s.bus(id: bus)?.automation, [], "lane of the removed slot is dropped")
        s.undo()
        XCTAssertEqual(s.bus(id: bus)?.automation.count, 1)
        XCTAssertEqual(s.bus(id: bus)?.effects.count, 3)
    }

    func testSendsAddEditRemove() {
        let (s, audio, _) = Fixture.store()
        let bus = s.addBus()
        XCTAssertNil(s.addSend(trackID: audio, busID: UUID()))
        XCTAssertNil(s.addSend(trackID: UUID(), busID: bus))
        let send = s.addSend(trackID: audio, busID: bus, level: 9)!
        XCTAssertEqual(s.track(id: audio)?.sends, [Send(id: send, busID: bus, level: 2, isPreFader: false)])
        XCTAssertEqual(s.undoManager.undoActionName, "Add Send")
        s.undoManager.removeAllActions()
        XCTAssertEqual(s.addSend(trackID: audio, busID: bus), send, "one send per bus")
        XCTAssertFalse(s.canUndo)

        s.setSend(trackID: audio, sendID: send, level: 0.8)
        XCTAssertEqual(s.track(id: audio)?.sends.first?.level, 0.8)
        s.setSend(trackID: audio, sendID: send, preFader: true)
        XCTAssertEqual(s.track(id: audio)?.sends.first?.isPreFader, true)
        XCTAssertEqual(s.track(id: audio)?.sends.first?.level, 0.8)
        s.setSend(trackID: audio, sendID: send, level: -1)
        XCTAssertEqual(s.track(id: audio)?.sends.first?.level, 0)
        XCTAssertEqual(s.undoManager.undoActionName, "Edit Send")
        s.undo(); s.undo()
        XCTAssertEqual(s.track(id: audio)?.sends.first?.level, 0.8)
        XCTAssertEqual(s.track(id: audio)?.sends.first?.isPreFader, false)

        let bus2 = s.addBus()
        s.setSendBus(trackID: audio, sendID: send, busID: bus2)
        XCTAssertEqual(s.track(id: audio)?.sends.first?.busID, bus2)
        s.setSendBus(trackID: audio, sendID: send, busID: UUID())
        XCTAssertEqual(s.track(id: audio)?.sends.first?.busID, bus2)

        let lane = s.addAutomationLane(owner: .track(audio), target: .sendLevel(send))!
        s.removeSend(trackID: audio, sendID: send)
        XCTAssertEqual(s.track(id: audio)?.sends, [])
        XCTAssertNil(s.automationLane(owner: .track(audio), laneID: lane))
        s.undo()
        XCTAssertNotNil(s.automationLane(owner: .track(audio), laneID: lane))
    }

    func testTrackOutputRejectsUnknownBus() {
        let (s, audio, _) = Fixture.store()
        let bus = s.addBus()
        s.setTrackOutput(id: audio, busID: bus)
        XCTAssertEqual(s.track(id: audio)?.outputBusID, bus)
        XCTAssertEqual(s.undoManager.undoActionName, "Track Output")
        s.undoManager.removeAllActions()
        s.setTrackOutput(id: audio, busID: UUID())
        XCTAssertEqual(s.track(id: audio)?.outputBusID, bus)
        XCTAssertFalse(s.canUndo)
        s.setTrackOutput(id: audio, busID: nil)
        XCTAssertNil(s.track(id: audio)?.outputBusID)
        s.undo()
        XCTAssertEqual(s.track(id: audio)?.outputBusID, bus)
    }

    func testRemoveBusCleansSendsOutputsAndLanes() {
        let (s, audio, inst) = Fixture.store()
        let keep = s.addBus(name: "Keep"), gone = s.addBus(name: "Gone")
        let sendGone = s.addSend(trackID: audio, busID: gone)!
        let sendKeep = s.addSend(trackID: audio, busID: keep)!
        _ = s.addSend(trackID: inst, busID: gone)
        s.setTrackOutput(id: inst, busID: gone)
        s.setTrackOutput(id: audio, busID: keep)
        _ = s.addAutomationLane(owner: .track(audio), target: .sendLevel(sendGone))
        let keptLane = s.addAutomationLane(owner: .track(audio), target: .sendLevel(sendKeep))!
        let before = s.project
        s.removeBus(id: gone)
        XCTAssertEqual(s.project.buses.map(\.id), [keep])
        XCTAssertEqual(s.track(id: audio)?.sends.map(\.id), [sendKeep])
        XCTAssertEqual(s.track(id: inst)?.sends, [])
        XCTAssertNil(s.track(id: inst)?.outputBusID)
        XCTAssertEqual(s.track(id: audio)?.outputBusID, keep)
        XCTAssertEqual(s.track(id: audio)?.automation.map(\.id), [keptLane])
        XCTAssertEqual(s.undoManager.undoActionName, "Delete Bus")
        s.undo()
        XCTAssertEqual(s.project, before)
        s.redo()
        XCTAssertEqual(s.project.buses.count, 1)
        s.undoManager.removeAllActions()
        s.removeBus(id: gone)
        XCTAssertFalse(s.canUndo)
    }

    func testBusesRoundTripThroughSave() throws {
        let (s, audio, _) = Fixture.store()
        let bus = s.addBus(name: "Verb")
        s.addBusEffect(EffectSlot(kind: .reverb, parameters: ["mix": 0.4]), toBus: bus)
        _ = s.addSend(trackID: audio, busID: bus, level: 0.7, preFader: true)
        s.setTrackOutput(id: audio, busID: bus)
        let dir = try Fixture.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Song.soridaw")
        try s.save(to: url)
        XCTAssertEqual(try ProjectStore.open(url).project, s.project)
    }
}
