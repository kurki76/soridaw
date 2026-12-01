import XCTest
import DAWCore
@testable import DAWUI

/// Bus & master automation section, shared lane editing, header pan touch/latch and latch auto-close.
@MainActor
final class ArrangeBusAutomationTests: XCTestCase {
    private func session() -> (SoriSession, track: UUID, bus: UUID) {
        let store = ProjectStore()
        let tid = store.addTrack(kind: .audio)
        let bus = store.addBus(name: "Verb")
        let ui = ArrangeViewState()
        ui.scale = TimelineScale(pixelsPerQuarter: 40)
        ui.snap = .off
        return (SoriSession(store: store, engine: SilentEngine(), ui: ui), tid, bus)
    }

    // MARK: Section model

    func testRowsListMasterThenBusesAndExpandSection() {
        let (s, _, bus) = session()
        XCTAssertFalse(s.ui.isBusAutomationExpanded)
        let busLane = s.showAutomationLane(owner: .bus(bus), target: .pan)!
        let masterLane = s.showAutomationLane(owner: .master, target: .volume)!
        XCTAssertTrue(s.ui.isBusAutomationExpanded, "adding a bus/master lane opens the section")
        XCTAssertTrue(s.ui.automationTrackIDs.isEmpty)
        let rows = ArrangeBusLanes.rows(in: s.store.project)
        XCTAssertEqual(rows, [ArrangeBusLaneRow(owner: .master, laneID: masterLane), ArrangeBusLaneRow(owner: .bus(bus), laneID: busLane)])
        XCTAssertEqual(ArrangeBusLanes.lane(rows[1], in: s.store.project)?.target, .pan)
        XCTAssertNil(s.showAutomationLane(owner: .master, target: .pan), "master takes volume only")
    }

    func testSectionHeightCapsAtThreeLanes() {
        let h = SoriLayout.automationLaneHeight
        XCTAssertEqual(ArrangeBusLanes.lanesHeight(rowCount: 5, isExpanded: false), 0)
        XCTAssertEqual(ArrangeBusLanes.lanesHeight(rowCount: 2, isExpanded: true), 2 * h)
        XCTAssertEqual(ArrangeBusLanes.lanesHeight(rowCount: 7, isExpanded: true), 3 * h)
        XCTAssertEqual(ArrangeBusLanes.lanesHeight(rowCount: 0, isExpanded: true), SoriLayout.takeRowHeight)
    }

    func testTargetsAndNamesPerOwner() {
        let (s, _, bus) = session()
        s.store.addBusEffect(EffectParameterSpec.defaultSlot(kind: .delay), toBus: bus)
        let p = s.store.project
        XCTAssertEqual(AutomationTargets.options(for: .master, project: p).map(\.target), [.volume])
        let busOptions = AutomationTargets.options(for: .bus(bus), project: p)
        XCTAssertEqual(busOptions.prefix(3).map(\.target), [.volume, .pan, .mute])
        XCTAssertFalse(busOptions.contains { if case .sendLevel = $0.target { true } else { false } }, "buses have no sends")
        XCTAssertGreaterThan(busOptions.count, 3, "bus effect parameters are offered")
        XCTAssertTrue(busOptions.allSatisfy { s.store.canAutomate($0.target, owner: .bus(bus)) })
        XCTAssertEqual(AutomationTargets.ownerName(.master, project: p), "마스터")
        XCTAssertEqual(AutomationTargets.ownerName(.bus(bus), project: p), "Verb")
        let slot = p.buses[0].effects[0]
        let effectTarget = busOptions.first { if case .effect = $0.target { true } else { false } }!.target
        XCTAssertTrue(AutomationTargets.name(effectTarget, owner: .bus(bus), project: p).hasPrefix(slot.kind.displayName))
    }

    // MARK: Editing (same gestures as track lanes)

    func testClickAddsPointDragMovesItDoubleClickDeletes() {
        let (s, _, bus) = session()
        let lane = s.showAutomationLane(owner: .bus(bus), target: .volume)!
        let row = ArrangeBusLaneRow(owner: .bus(bus), laneID: lane)
        let h = SoriLayout.automationLaneHeight
        let geo = AutomationGeometry(scale: s.ui.scale, top: 0, height: h)
        let drag = ArrangeBusLaneInteraction()
        func click(_ p: CGPoint, at now: TimeInterval) {
            drag.ended(row, start: p, height: h, store: s.store, ui: s.ui, bypassSnap: false, now: now, doubleClickInterval: 0.5)
        }
        func points() -> [AutomationPoint] { s.store.automationLane(owner: .bus(bus), laneID: lane)!.points }

        click(CGPoint(x: 40, y: geo.y(0.5)), at: 0)
        XCTAssertEqual(points().map(\.tick), [960])
        XCTAssertEqual(points()[0].value, 0.5, accuracy: 1e-9)
        XCTAssertEqual(s.ui.automationSelection, AutomationSelection(owner: .bus(bus), laneID: lane, pointIndex: 0))

        // Drag the point right by one beat and up: one undo step.
        let start = CGPoint(x: 40, y: geo.y(0.5))
        drag.changed(row, start: start, current: CGPoint(x: 80, y: geo.y(0.75)), height: h, store: s.store, ui: s.ui, bypassSnap: false)
        XCTAssertEqual(points().map(\.tick), [960], "store untouched while dragging")
        drag.ended(row, start: start, height: h, store: s.store, ui: s.ui, bypassSnap: false, now: 1, doubleClickInterval: 0.5)
        XCTAssertEqual(points().map(\.tick), [1_920])
        XCTAssertEqual(points()[0].value, 0.75, accuracy: 1e-9)
        s.store.undo()
        XCTAssertEqual(points().map(\.tick), [960])
        s.store.redo()

        // Double-click the point deletes it.
        let at = CGPoint(x: 80, y: geo.y(0.75))
        click(at, at: 10)
        click(at, at: 10.2)
        XCTAssertTrue(points().isEmpty)
        XCTAssertNil(s.ui.automationSelection)
    }

    func testDeleteKeyErasesRangeOnMasterLane() {
        let (s, _, _) = session()
        let lane = s.showAutomationLane(owner: .master, target: .volume)!
        s.store.setAutomationPoints(owner: .master, laneID: lane, [0, 960, 1_920, 2_880].map { AutomationPoint(tick: $0, value: 0.4) })
        let row = ArrangeBusLaneRow(owner: .master, laneID: lane)
        let drag = ArrangeBusLaneInteraction()
        let h = SoriLayout.automationLaneHeight
        drag.changed(row, start: CGPoint(x: 30, y: 5), current: CGPoint(x: 90, y: 5), height: h, store: s.store, ui: s.ui, bypassSnap: false)
        drag.ended(row, start: CGPoint(x: 30, y: 5), height: h, store: s.store, ui: s.ui, bypassSnap: false, now: 0, doubleClickInterval: 0.5)
        XCTAssertEqual(s.ui.automationSelection?.range, 720...2_160)
        s.setAutomationCurve(.hold)
        XCTAssertEqual(s.store.automationLane(owner: .master, laneID: lane)?.points.map(\.curve), [.linear, .hold, .hold, .linear])
        s.deleteSelectionOrMarker()
        XCTAssertEqual(s.store.automationLane(owner: .master, laneID: lane)?.points.map(\.tick), [0, 2_880])
    }

    // MARK: Header pan touch / latch

    func testPanDragMath() {
        XCTAssertEqual(TrackHeaderPanControl.dragged(from: 0, dx: 30), 0.5, accuracy: 1e-9)
        XCTAssertEqual(TrackHeaderPanControl.dragged(from: 0.5, dx: 500), 1)
        XCTAssertEqual(TrackHeaderPanControl.dragged(from: 0, dx: 1), 0, "centre detent")
        XCTAssertEqual(TrackHeaderPanControl.label(-0.35), "L35")
        XCTAssertEqual(TrackHeaderPanControl.label(0), "C")
    }

    func testTouchWriteFromHeaderPan() {
        let (s, tid, _) = session()
        XCTAssertFalse(s.beginPanAutomationWrite(trackID: tid), "read mode does not write")
        s.store.setAutomationMode(trackID: tid, .touch)
        let engine = s.engine as! SilentEngine
        engine.seek(to: 960)
        XCTAssertTrue(s.beginPanAutomationWrite(trackID: tid))
        XCTAssertTrue(s.ui.automationTrackIDs.contains(tid), "the pan lane is shown")
        s.writePanAutomation(trackID: tid, pan: -1)
        engine.seek(to: 1_920)
        s.writePanAutomation(trackID: tid, pan: 0.5)
        s.releasePanAutomationWrite()
        XCTAssertFalse(s.store.isWritingAutomation)
        let lane = s.store.track(id: tid)!.automation.first { $0.target == .pan }!
        XCTAssertEqual(lane.points.map(\.tick), [960, 1_920])
        XCTAssertEqual(lane.points.map(\.value), [0, 0.75])
        XCTAssertEqual(s.store.track(id: tid)?.pan, 0, "static pan untouched")
        s.store.undo()
        XCTAssertNil(s.store.track(id: tid)!.automation.first { $0.target == .pan }?.points.first)
    }

    func testBusWriteUsesBusModeAndMasterHasNone() {
        let (s, _, bus) = session()
        XCTAssertFalse(s.beginAutomationWrite(owner: .master, target: .volume))
        XCTAssertFalse(s.beginAutomationWrite(owner: .bus(bus), target: .volume))
        s.store.setAutomationMode(busID: bus, .touch)
        XCTAssertTrue(s.beginAutomationWrite(owner: .bus(bus), target: .volume))
        s.writeAutomation(value: 0.3)
        s.releaseAutomationWrite()
        XCTAssertEqual(s.store.bus(id: bus)?.automation.first?.points.map(\.value), [0.3])
    }

    // MARK: Latch closes when the transport stops by itself

    func testHeldLatchPassClosesWhenPlaybackStopsByItself() {
        let (s, tid, _) = session()
        s.store.setAutomationMode(trackID: tid, .latch)
        let engine = s.engine as! SilentEngine
        engine.play()
        XCTAssertTrue(s.beginPanAutomationWrite(trackID: tid))
        s.writePanAutomation(trackID: tid, pan: 1)
        s.releasePanAutomationWrite()
        XCTAssertTrue(s.ui.isLatchPassHeld)
        XCTAssertFalse(s.closeLatchPassIfStopped(), "still playing: keep holding")
        XCTAssertTrue(s.store.isWritingAutomation)

        engine.seek(to: 7_680)
        engine.stop()   // end of song — not a user stop through the session
        XCTAssertTrue(s.closeLatchPassIfStopped())
        XCTAssertFalse(s.store.isWritingAutomation)
        XCTAssertFalse(s.ui.isLatchPassHeld)
        let points = s.store.track(id: tid)!.automation.first { $0.target == .pan }!.points
        XCTAssertEqual(points.last?.tick, 7_680, "held value runs to where playback stopped")
        XCTAssertEqual(points.last?.value, 1)
        XCTAssertFalse(s.closeLatchPassIfStopped(), "nothing left to close")
    }

    func testStoppedTransportDoesNotCloseAPassStillHeldByTheUser() {
        let (s, tid, _) = session()
        s.store.setAutomationMode(trackID: tid, .latch)
        XCTAssertTrue(s.beginVolumeAutomationWrite(trackID: tid))   // stopped, control still held
        s.writeVolumeAutomation(trackID: tid, gain: 1)
        XCTAssertFalse(s.closeLatchPassIfStopped())
        XCTAssertTrue(s.store.isWritingAutomation)
        s.releaseVolumeAutomationWrite()   // not playing → ends on release
        XCTAssertFalse(s.store.isWritingAutomation)
    }

    func testNewWriteFinishesAHeldLatchPass() {
        let (s, tid, _) = session()
        s.store.setAutomationMode(trackID: tid, .latch)
        (s.engine as! SilentEngine).play()
        XCTAssertTrue(s.beginVolumeAutomationWrite(trackID: tid))
        s.writeVolumeAutomation(trackID: tid, gain: 1)
        s.releaseVolumeAutomationWrite()
        XCTAssertTrue(s.ui.isLatchPassHeld)
        XCTAssertTrue(s.beginPanAutomationWrite(trackID: tid))
        XCTAssertFalse(s.ui.isLatchPassHeld)
        XCTAssertEqual(s.ui.automationWriteOwner, .track(tid))
        s.stop()
        XCTAssertFalse(s.store.isWritingAutomation)
        XCTAssertEqual(s.store.track(id: tid)!.automation.count, 2)
    }
}
