import XCTest
import DAWCore
@testable import DAWUI

/// Take rows under expanded regions: lookup, comp painting, active take and flatten.
@MainActor
final class ArrangeTakeTests: XCTestCase {
    private func makeSession() -> (SoriSession, UUID, [UUID]) {
        let store = ProjectStore()
        let tid = store.addTrack(kind: .instrument)
        let r = Region(name: "r", start: 3_840, length: 3_840,
                       content: .midi(notes: [MIDINote(pitch: 60, start: 0, length: 240)]))
        store.addRegion(r, toTrack: tid)
        let t2 = store.addTake(regionID: r.id, Take(name: "", content: .midi(notes: [MIDINote(pitch: 64, start: 1_920, length: 240)])))!
        let t1 = store.region(id: r.id)!.region.takes[0].id
        return (SoriSession(store: store, engine: SilentEngine(), ui: ArrangeViewState()), r.id, [t1, t2])
    }

    func testRegionLookupNeedsExpansionAndTake() {
        let (s, rid, _) = makeSession()
        let track = s.store.project.tracks[0]
        XCTAssertNil(TakeRows.region(at: 4_000, row: 0, in: track, expanded: []))
        XCTAssertEqual(TakeRows.region(at: 4_000, row: 1, in: track, expanded: [rid])?.id, rid)
        XCTAssertNil(TakeRows.region(at: 4_000, row: 2, in: track, expanded: [rid]))
        XCTAssertNil(TakeRows.region(at: 100, row: 0, in: track, expanded: [rid]))
    }

    func testPaintingACompSpan() {
        let (s, rid, takes) = makeSession()
        let region = s.store.region(id: rid)!.region
        XCTAssertEqual(region.activeTakeID, takes[1], "new take becomes active")
        XCTAssertEqual(TakeRows.badge(region), "2 테이크")
        // Paint take 1 over the first half (absolute ticks, clipped to the region).
        let comp = TakeRows.comp(region, adding: takes[0], from: 0, to: 3_840 + 1_920)
        s.store.setCompSegments(regionID: rid, comp)
        let comped = s.store.region(id: rid)!.region
        XCTAssertEqual(TakeRows.segments(of: takes[0], in: comped), [CompSegment(start: 0, length: 1_920, takeID: takes[0])])
        XCTAssertEqual(TakeRows.segments(of: takes[1], in: comped), [CompSegment(start: 1_920, length: 1_920, takeID: takes[1])])
        XCTAssertNil(comped.activeTakeID)
        XCTAssertEqual(TakeRows.badge(comped), "2 테이크 · 컴프")
        XCTAssertEqual(TakeRows.comp(comped, adding: takes[0], from: 0, to: 100), comped.compSegments, "outside the region: unchanged")
    }

    func testActiveTakeAndFlatten() {
        let (s, rid, takes) = makeSession()
        s.store.selection.regionIDs = [rid]
        XCTAssertEqual(s.selectedTakeRegion?.id, rid)
        s.toggleTakes(regionID: rid)
        XCTAssertTrue(s.ui.expandedTakeRegionIDs.contains(rid))
        s.store.setActiveTake(regionID: rid, takeID: takes[0])
        XCTAssertEqual(s.store.region(id: rid)?.region.activeTakeID, takes[0])
        s.flattenTakes(regionID: rid)
        XCTAssertFalse(s.ui.expandedTakeRegionIDs.contains(rid))
        let flat = s.store.project.tracks[0].regions
        XCTAssertEqual(flat.count, 1)
        XCTAssertTrue(flat[0].takes.isEmpty)
        XCTAssertEqual(s.store.selection.regionIDs, Set(flat.map(\.id)))
    }
}
