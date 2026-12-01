import XCTest
import DAWCore
@testable import DAWUI

/// Automation lanes: layout, curve geometry, editing commands and touch/latch writing.
@MainActor
final class ArrangeAutomationTests: XCTestCase {
    private func session() -> (SoriSession, UUID) {
        let store = ProjectStore()
        let tid = store.addTrack(kind: .audio)
        return (SoriSession(store: store, engine: SilentEngine(), ui: ArrangeViewState()), tid)
    }

    func testLaneLayoutWithSubRows() {
        let lane = UUID()
        let l = LaneLayout(trackHeight: 50, trackCount: 3,
                           subRows: [1: [.take(index: 0), .automation(laneID: lane)]])
        let take = SoriLayout.takeRowHeight, auto = SoriLayout.automationLaneHeight
        XCTAssertEqual(l.y(ofTrack: 2), 100 + take + auto)
        XCTAssertEqual(l.contentHeight, 150 + take + auto)
        XCTAssertEqual(l.blockHeight(ofTrack: 1), 50 + take + auto)
        XCTAssertEqual(l.row(atY: 60)?.track, 1)
        XCTAssertNil(l.row(atY: 60)?.row)
        XCTAssertEqual(l.row(atY: 100 + 2)?.row, .take(index: 0))
        XCTAssertEqual(l.row(atY: 100 + take + 2)?.row, .automation(laneID: lane))
        XCTAssertEqual(l.trackIndex(atY: 100 + take + auto + 1), 2)
        XCTAssertEqual(l.frame(of: .automation(laneID: lane), track: 1)?.y, 100 + take)
        XCTAssertEqual(l.visibleTracks(top: 110, height: 10), 1..<2)
        XCTAssertEqual(l.visibleTracks(top: 0, height: 10_000), 0..<3)
        XCTAssertEqual(l.visibleTracks(top: 10_000, height: 10), 0..<0)
    }

    func testViewStateBuildsRowsFromExpandedTakesAndShownLanes() {
        let (s, tid) = session()
        let laneID = s.showAutomationLane(trackID: tid, target: .pan)!
        var r = Region(name: "r", start: 0, length: 960, content: .audio(file: "a.wav", offsetSeconds: 0))
        s.store.addRegion(r, toTrack: tid)
        s.store.addTake(regionID: r.id, Take(name: "", content: .audio(file: "b.wav", offsetSeconds: 0)))
        r = s.store.region(id: r.id)!.region
        XCTAssertEqual(r.takes.count, 2)
        s.toggleTakes(regionID: r.id)
        let lanes = s.ui.lanes(for: s.store.project)
        XCTAssertEqual(lanes.rows(ofTrack: 0), [.take(index: 0), .take(index: 1), .automation(laneID: laneID)])
        s.toggleAutomationLanes(trackID: tid)
        XCTAssertEqual(s.ui.lanes(for: s.store.project).rows(ofTrack: 0).count, 2)
    }

    func testCurveVerticesFollowHoldAndLinear() {
        let points = [AutomationPoint(tick: 100, value: 0.2, curve: .hold),
                      AutomationPoint(tick: 200, value: 0.8),
                      AutomationPoint(tick: 300, value: 0.4)]
        let v = AutomationGeometry.vertices(points, from: 0, to: 400)
        XCTAssertEqual(v.map(\.tick), [0, 100, 200, 200, 300, 400])
        XCTAssertEqual(v.map(\.value), [0.2, 0.2, 0.2, 0.8, 0.4, 0.4])
        let mid = AutomationGeometry.vertices(points, from: 250, to: 260)
        XCTAssertEqual(mid.map(\.value), [0.6, 0.5600000000000001].map { $0 }, accuracy: 1e-9)
        XCTAssertTrue(AutomationGeometry.vertices([], from: 0, to: 10).isEmpty)
    }

    func testValueYAndPointMoveStayInOrder() {
        let geo = AutomationGeometry(scale: TimelineScale(pixelsPerQuarter: 40), top: 100, height: 50)
        XCTAssertEqual(geo.value(atY: geo.y(0.75)), 0.75, accuracy: 1e-9)
        XCTAssertEqual(geo.value(atY: 0), 1)
        let points = [AutomationPoint(tick: 0, value: 0), AutomationPoint(tick: 960, value: 0.5), AutomationPoint(tick: 1920, value: 1)]
        XCTAssertEqual(geo.pointIndex(near: CGPoint(x: 41, y: geo.y(0.5) + 2), in: points), 1)
        XCTAssertNil(geo.pointIndex(near: CGPoint(x: 60, y: geo.y(0.5)), in: points))
        let moved = AutomationGeometry.moved(points, index: 1, toTick: 5000, value: 2)
        XCTAssertEqual(moved[1].tick, 1920, "clamped to the next point")
        XCTAssertEqual(moved[1].value, 1)
    }

    func testTargetsAndFormatting() {
        let (s, tid) = session()
        let bus = s.store.addBus(name: "Verb")
        _ = s.store.addSend(trackID: tid, busID: bus)
        s.store.updateTrack(id: tid) { $0.effects = [EffectParameterSpec.defaultSlot(kind: .delay)] }
        let track = s.store.track(id: tid)!
        let options = AutomationTargets.options(for: track, project: s.store.project)
        XCTAssertEqual(options.prefix(3).map(\.target), [.volume, .pan, .mute])
        XCTAssertTrue(options.contains { $0.name == "센드 → Verb" })
        XCTAssertTrue(options.allSatisfy { s.store.canAutomate($0.target, owner: .track(tid)) })
        XCTAssertEqual(AutomationTargets.format(0.5, target: .volume, track: track), "+0.0 dB")
        XCTAssertEqual(AutomationTargets.format(0.25, target: .pan, track: track), "L50")
        XCTAssertEqual(AutomationTargets.format(1, target: .mute, track: track), "뮤트")
        XCTAssertEqual(AutomationTargets.currentValue(.volume, track: track), 0.5)
    }

    func testEraseRangeAndPointAndCurve() {
        let (s, tid) = session()
        let lane = s.showAutomationLane(trackID: tid, target: .volume)!
        s.store.setAutomationPoints(owner: .track(tid), laneID: lane,
                                    [0, 960, 1920, 2880].map { AutomationPoint(tick: $0, value: 0.5) })
        s.ui.automationSelection = AutomationSelection(trackID: tid, laneID: lane, pointIndex: 0)
        s.setAutomationCurve(.hold)
        XCTAssertEqual(s.selectedAutomationCurve, .hold)
        s.ui.automationSelection = AutomationSelection(trackID: tid, laneID: lane, range: 900...2000)
        s.deleteSelectionOrMarker()
        XCTAssertEqual(s.store.automationLane(owner: .track(tid), laneID: lane)?.points.map(\.tick), [0, 2880])
        XCTAssertNil(s.ui.automationSelection)
        s.ui.automationSelection = AutomationSelection(trackID: tid, laneID: lane, pointIndex: 1)
        XCTAssertTrue(s.eraseAutomationSelection())
        XCTAssertEqual(s.store.automationLane(owner: .track(tid), laneID: lane)?.points.map(\.tick), [0])
        XCTAssertFalse(s.eraseAutomationSelection())
    }

    func testTouchWriteFromHeaderVolumeIsOneUndoStep() {
        let (s, tid) = session()
        XCTAssertFalse(s.beginVolumeAutomationWrite(trackID: tid), "read mode does not write")
        s.store.setAutomationMode(trackID: tid, .touch)
        let engine = s.engine as! SilentEngine
        engine.seek(to: 960)
        XCTAssertTrue(s.beginVolumeAutomationWrite(trackID: tid))
        XCTAssertTrue(s.ui.automationTrackIDs.contains(tid))
        s.writeVolumeAutomation(trackID: tid, gain: 1.0)
        engine.seek(to: 1920)
        s.writeVolumeAutomation(trackID: tid, gain: 0.5)
        s.releaseVolumeAutomationWrite()
        XCTAssertFalse(s.store.isWritingAutomation)
        let lane = s.store.track(id: tid)!.automation.first { $0.target == .volume }!
        XCTAssertEqual(lane.points.map(\.tick), [960, 1920])
        XCTAssertEqual(lane.points.map(\.value), [0.5, 0.25])
        XCTAssertEqual(s.store.track(id: tid)?.volume, 1, "static volume untouched")
        s.store.undo()
        XCTAssertEqual(s.store.track(id: tid)!.automation.first?.points.count ?? 0, 0)
    }

    func testLatchPassStaysOpenWhilePlayingUntilStop() {
        let (s, tid) = session()
        s.store.setAutomationMode(trackID: tid, .latch)
        let engine = s.engine as! SilentEngine
        engine.play()
        XCTAssertTrue(s.beginVolumeAutomationWrite(trackID: tid))
        s.writeVolumeAutomation(trackID: tid, gain: 1.6)
        s.releaseVolumeAutomationWrite()
        XCTAssertTrue(s.store.isWritingAutomation, "latch holds while playing")
        engine.seek(to: 3840)
        s.stop()
        XCTAssertFalse(s.store.isWritingAutomation)
        let points = s.store.track(id: tid)!.automation.first!.points
        XCTAssertEqual(points.last?.tick, 3840)
        XCTAssertEqual(points.last?.value ?? 0, 0.8, accuracy: 1e-9)
    }

    func testHitTestingReturnsSubRows() {
        let laneID = UUID()
        var p = Project()
        p.tracks = [Track(name: "A", kind: .audio)]
        let lanes = LaneLayout(trackHeight: 50, trackCount: 1, subRows: [0: [.automation(laneID: laneID)]])
        let g = TimelineGeometry(scale: TimelineScale(pixelsPerQuarter: 40), lanes: lanes)
        XCTAssertEqual(g.hit(CGPoint(x: 10, y: 60), in: p), .subRow(trackIndex: 0, row: .automation(laneID: laneID)))
        XCTAssertEqual(g.hit(CGPoint(x: 10, y: 10), in: p), .lane(trackIndex: 0))
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
