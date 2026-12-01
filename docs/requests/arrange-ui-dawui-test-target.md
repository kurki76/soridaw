# 요청: DAWUI 테스트 타깃 추가 (arrange-ui → 리드)

`Package.swift`에 DAWUI 테스트 타깃이 없어 arrange-ui는 소유 경로 안에 테스트를 둘 수 없다.
아래 타깃을 추가하고 두 파일을 `Tests/DAWUITests/`에 넣어 주기를 요청한다.
(arrange-ui 작업 중 저장소 밖 임시 패키지에서 `@testable import DAWUI`로 17개 모두 통과 확인함.)

```swift
.testTarget(name: "DAWUITests", dependencies: ["DAWUI", "DAWCore"]),
```

테스트 범위: 마디.박.틱/시간 포맷, 스냅, 줌 배율·그리드 간격, 레인 가시 범위, 히트 테스트,
다중 리전 이동/복사(트랙 종류 검사·0 이전 클램프), 왼쪽 끝 트림 시 MIDI/오디오 내용 고정,
트랙 순서 이동, 재생헤드 자르기+실행 취소, 드래그 제스처(이동·길이 조절·러버밴드·더블클릭).
`TimelineInteraction`은 `NSEvent.modifierFlags`를 읽으므로 수정 키를 누르지 않은 상태에서 돌려야 한다.

## Tests/DAWUITests/ArrangeLogicTests.swift
```swift
import XCTest
import DAWCore
@testable import DAWUI

final class ArrangeLogicTests: XCTestCase {
    let ts44 = TimeSignature()

    func testMusicalPosition() {
        XCTAssertEqual(MusicalPosition(tick: 0, timeSignature: ts44).formatted, "1.1.000")
        XCTAssertEqual(MusicalPosition(tick: 3840 + 960 * 2 + 480, timeSignature: ts44).formatted, "2.3.480")
        let ts68 = TimeSignature(numerator: 6, denominator: 8)
        XCTAssertEqual(MusicalGrid.beatTicks(ts68), 480)
        XCTAssertEqual(MusicalGrid.barTicks(ts68), 2880)
        XCTAssertEqual(MusicalPosition(tick: 2880 + 480 * 5 + 1, timeSignature: ts68).formatted, "2.6.001")
        XCTAssertEqual(MusicalPosition(tick: -5, timeSignature: ts44).formatted, "1.1.000")
    }

    func testClockAndDecibels() {
        XCTAssertEqual(TimeFormat.clock(seconds: 83.4567), "1:23.456")
        XCTAssertEqual(TimeFormat.clock(seconds: -1), "0:00.000")
        XCTAssertEqual(TimeFormat.decibels(gain: 1), "+0.0 dB")
        XCTAssertEqual(TimeFormat.decibels(gain: 0), "-∞ dB")
        XCTAssertEqual(TimeFormat.decibels(gain: 0.5), "-6.0 dB")
    }

    func testSnap() {
        XCTAssertEqual(SnapGrid.sixteenth.snap(250, ts44), 240)
        XCTAssertEqual(SnapGrid.sixteenth.snap(370, ts44), 480)
        XCTAssertEqual(SnapGrid.sixteenth.snap(370, ts44, bypass: true), 370)
        XCTAssertEqual(SnapGrid.bar.snap(2000, ts44), 3840)
        XCTAssertEqual(SnapGrid.off.snap(123, ts44), 123)
        XCTAssertEqual(SnapGrid.bar.floor(7000, ts44), 3840)
    }

    func testScaleRoundTripAndClamp() {
        let s = TimelineScale(pixelsPerQuarter: 40)
        XCTAssertEqual(s.x(960), 40)
        XCTAssertEqual(s.tick(40), 960)
        XCTAssertEqual(TimelineScale(pixelsPerQuarter: 1e9).pixelsPerQuarter, TimelineScale.maxPixelsPerQuarter)
        // grid step never closer than requested spacing
        for ppq in [2.0, 10, 40, 200, 480] {
            let sc = TimelineScale(pixelsPerQuarter: ppq)
            XCTAssertGreaterThanOrEqual(sc.width(sc.gridStep(ts44, minSpacing: 12)), 12)
        }
    }

    func testLaneLayout() {
        let l = LaneLayout(trackHeight: 50, trackCount: 64)
        XCTAssertEqual(l.trackIndex(atY: 0), 0)
        XCTAssertEqual(l.trackIndex(atY: 149), 2)
        XCTAssertNil(l.trackIndex(atY: 3200))
        XCTAssertNil(l.trackIndex(atY: -1))
        XCTAssertEqual(l.visibleTracks(top: 120, height: 100), 2..<5)
        XCTAssertEqual(l.visibleTracks(top: 3150, height: 500), 63..<64)
        XCTAssertEqual(LaneLayout(trackHeight: 50, trackCount: 0).visibleTracks(top: 0, height: 100), 0..<0)
    }

    private func project() -> Project {
        var p = Project()
        var a = Track(name: "A", kind: .instrument)
        a.regions = [Region(name: "r1", start: 960, length: 960, content: .midi(notes: [MIDINote(pitch: 60, start: 0, length: 240), MIDINote(pitch: 62, start: 480, length: 240)]))]
        var b = Track(name: "B", kind: .instrument)
        b.regions = [Region(name: "r2", start: 0, length: 960, content: .midi(notes: []))]
        let c = Track(name: "C", kind: .audio)
        p.tracks = [a, b, c]
        return p
    }

    func testPlacementsClampAndKind() {
        let p = project()
        let r1 = p.tracks[0].regions[0].id, r2 = p.tracks[1].regions[0].id
        let pl = RegionEdits.placements(in: p, ids: [r1, r2], deltaTicks: -5000, deltaTracks: 1)
        // clamp so earliest (r2 at 0) stays at 0
        XCTAssertEqual(pl[r1]?.start, 960)
        XCTAssertEqual(pl[r2]?.start, 0)
        XCTAssertEqual(pl[r1]?.trackIndex, 1)  // instrument -> instrument
        XCTAssertEqual(pl[r2]?.trackIndex, 1)  // target is audio: stays
    }

    func testMoveAndCopy() {
        var p = project()
        let r1 = p.tracks[0].regions[0].id
        let pl = RegionEdits.placements(in: p, ids: [r1], deltaTicks: 480, deltaTracks: 1)
        var copy = p
        let newIDs = RegionEdits.move(&copy, placements: pl, copy: true)
        XCTAssertEqual(copy.tracks[0].regions.count, 1)
        XCTAssertEqual(copy.tracks[1].regions.count, 2)
        XCTAssertFalse(newIDs.contains(r1))
        let moved = RegionEdits.move(&p, placements: pl, copy: false)
        XCTAssertEqual(moved, [r1])
        XCTAssertTrue(p.tracks[0].regions.isEmpty)
        XCTAssertEqual(p.tracks[1].regions.last?.start, 1440)
    }

    func testLeftEdgeKeepsContentAnchored() {
        var r = project().tracks[0].regions[0]
        RegionEdits.moveLeftEdge(&r, to: 1440, seconds: { Double($0) / 960 * 0.5 })
        XCTAssertEqual(r.start, 1440)
        XCTAssertEqual(r.length, 480)
        guard case let .midi(notes) = r.content else { return XCTFail() }
        XCTAssertEqual(notes.map(\.start), [0])   // first note trimmed, second now at 0
        var a = Region(name: "a", start: 960, length: 960, content: .audio(file: "f", offsetSeconds: 1))
        RegionEdits.moveLeftEdge(&a, to: 480, seconds: { Double($0) / 960 * 0.5 })
        XCTAssertEqual(a.start, 480); XCTAssertEqual(a.length, 1440)
        XCTAssertEqual(a.content, .audio(file: "f", offsetSeconds: 0.75))
    }

    func testMoveTrackAndCrossing() {
        var p = project()
        RegionEdits.moveTrack(&p, from: 0, to: 10)
        XCTAssertEqual(p.tracks.map(\.name), ["B", "C", "A"])
        XCTAssertEqual(RegionEdits.regionsCrossing(1500, in: p.tracks[2]).count, 1)
        XCTAssertEqual(RegionEdits.regionsCrossing(960, in: p.tracks[2]).count, 0)
    }

    func testHitTesting() {
        let p = project()
        let g = TimelineGeometry(scale: TimelineScale(pixelsPerQuarter: 40), lanes: LaneLayout(trackHeight: 50, trackCount: 3))
        let id = p.tracks[0].regions[0].id
        XCTAssertEqual(g.hit(CGPoint(x: 60, y: 20), in: p), .region(trackIndex: 0, regionID: id, zone: .body))
        XCTAssertEqual(g.hit(CGPoint(x: 41, y: 20), in: p), .region(trackIndex: 0, regionID: id, zone: .leftEdge))
        XCTAssertEqual(g.hit(CGPoint(x: 79, y: 20), in: p), .region(trackIndex: 0, regionID: id, zone: .rightEdge))
        XCTAssertEqual(g.hit(CGPoint(x: 200, y: 20), in: p), .lane(trackIndex: 0))
        XCTAssertEqual(g.hit(CGPoint(x: 200, y: 500), in: p), .empty)
        XCTAssertEqual(g.regions(intersecting: CGRect(x: 0, y: 0, width: 100, height: 100), in: p).count, 2)
    }

    @MainActor func testZoomKeepsAnchor() {
        let ui = ArrangeViewState()
        ui.scrollX = 300
        let before = ui.scale.tick(ui.scrollX + 200)
        ui.zoomHorizontally(by: 2, anchorX: 200)
        XCTAssertEqual(ui.scale.tick(ui.scrollX + 200), before, accuracy: 2)
        ui.zoomVertically(by: 100, anchorY: 0)
        XCTAssertEqual(ui.trackHeight, ArrangeViewState.maxTrackHeight)
    }

    @MainActor func testSessionSplitAndUndo() {
        let store = ProjectStore(project: project())
        let engine = SilentEngine()
        let s = SoriSession(store: store, engine: engine, ui: ArrangeViewState())
        store.selection.trackID = store.project.tracks[0].id
        engine.seek(to: 1440)
        s.splitAtPlayhead()
        XCTAssertEqual(store.project.tracks[0].regions.count, 2)
        s.undo()
        XCTAssertEqual(store.project.tracks[0].regions.count, 1)
        s.selectAllRegions()
        XCTAssertEqual(store.selection.regionIDs.count, 2)
        s.deleteSelection()
        XCTAssertEqual(store.project.endTick, 0)
        s.undo()
        XCTAssertEqual(store.project.endTick, 1920)
    }

    @MainActor func testSampleStressSize() {
        let p = SampleProjects.stress()
        XCTAssertEqual(p.tracks.count, 64)
        XCTAssertGreaterThanOrEqual(p.tracks.flatMap(\.regions).count, 1900)
    }
}
```

## Tests/DAWUITests/InteractionTests.swift
```swift
import XCTest
import DAWCore
@testable import DAWUI

@MainActor
final class InteractionTests: XCTestCase {
    // 40 px per quarter, 64 px tracks (ArrangeViewState defaults adjusted below)
    func make() -> (ProjectStore, ArrangeViewState, TimelineInteraction, UUID) {
        var p = Project()
        var a = Track(name: "A", kind: .instrument)
        a.regions = [Region(name: "r1", start: 960, length: 960, content: .midi(notes: []))]
        let b = Track(name: "B", kind: .instrument)
        p.tracks = [a, b]
        let ui = ArrangeViewState()
        ui.scale = TimelineScale(pixelsPerQuarter: 40)
        ui.trackHeight = 64
        return (ProjectStore(project: p), ui, TimelineInteraction(), a.regions[0].id)
    }

    func testDragMovesAcrossTracksWithSnapAndSingleUndo() {
        let (store, ui, it, id) = make()
        it.changed(start: CGPoint(x: 60, y: 30), current: CGPoint(x: 103, y: 95), store: store, ui: ui)
        if case .move = it.preview {} else { XCTFail("expected move preview") }
        XCTAssertEqual(store.project.tracks[0].regions.count, 1, "store untouched during drag")
        it.ended(start: CGPoint(x: 60, y: 30), current: CGPoint(x: 103, y: 95), store: store, ui: ui)
        XCTAssertEqual(store.project.tracks[1].regions.first?.id, id)
        XCTAssertEqual(store.project.tracks[1].regions.first?.start, 1920) // 43px ≈ 1032 ticks → 1/16 snap
        store.undoManager.undo()
        XCTAssertEqual(store.project.tracks[0].regions.first?.start, 960)
        XCTAssertEqual(it.preview, .none)
    }

    func testRightEdgeResize() {
        let (store, ui, it, id) = make()
        it.changed(start: CGPoint(x: 79, y: 30), current: CGPoint(x: 119, y: 30), store: store, ui: ui)
        it.ended(start: CGPoint(x: 79, y: 30), current: CGPoint(x: 119, y: 30), store: store, ui: ui)
        XCTAssertEqual(store.region(id: id)?.region.length, 1920)
    }

    func testRubberBandAndClickClears() {
        let (store, ui, it, id) = make()
        it.changed(start: CGPoint(x: 10, y: 200), current: CGPoint(x: 70, y: 10), store: store, ui: ui)
        XCTAssertEqual(store.selection.regionIDs, [id])
        it.ended(start: CGPoint(x: 10, y: 200), current: CGPoint(x: 70, y: 10), store: store, ui: ui)
        it.ended(start: CGPoint(x: 300, y: 30), current: CGPoint(x: 300, y: 30), store: store, ui: ui)
        XCTAssertTrue(store.selection.regionIDs.isEmpty)
    }

    func testDoubleClickOpensRegionAndCreatesMIDI() {
        let (store, ui, it, id) = make()
        var opened: UUID?
        it.onOpenRegion = { opened = $0 }
        for _ in 0..<2 { it.ended(start: CGPoint(x: 60, y: 30), current: CGPoint(x: 60, y: 30), store: store, ui: ui) }
        XCTAssertEqual(opened, id)
        for _ in 0..<2 { it.ended(start: CGPoint(x: 400, y: 100), current: CGPoint(x: 400, y: 100), store: store, ui: ui) }
        XCTAssertEqual(store.project.tracks[1].regions.first?.start, 7680) // 400px = 9600 ticks → bar 3
    }
}
```
