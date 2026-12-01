import XCTest
@testable import DAWCore

@MainActor
final class OverlapTests: XCTestCase {
    func testSliceMIDIAndAudio() {
        let p = Project(tempoBPM: 120)
        let notes = [MIDINote(pitch: 60, start: 0, length: 10), MIDINote(pitch: 61, start: 500, length: 10),
                     MIDINote(pitch: 62, start: 960, length: 10)]
        let m = Fixture.midi(start: 1000, length: 1920, notes: notes)
        let mid = m.slice(from: 1400, to: 1960, in: p)!
        XCTAssertEqual(mid.id, m.id)
        XCTAssertEqual(mid.start, 1400); XCTAssertEqual(mid.length, 560)
        guard case let .midi(kept) = mid.content else { return XCTFail() }
        XCTAssertEqual(kept.map(\.pitch), [61]); XCTAssertEqual(kept.first?.start, 100)
        XCTAssertNil(m.slice(from: 0, to: 1000, in: p))
        XCTAssertNil(m.slice(from: 3000, to: 4000, in: p))
        XCTAssertEqual(m.slice(from: 0, to: 99_999, in: p), m)

        let a = Fixture.audio(start: 0, length: 3840, offset: 0.5)
        XCTAssertEqual(a.slice(from: 960, to: 3840, in: p)?.content, .audio(file: "a.wav", offsetSeconds: 1.0))
    }

    func testOverlapsAndEnd() {
        let a = Fixture.midi(start: 0, length: 960), b = Fixture.midi(start: 960, length: 10)
        XCTAssertEqual(a.end, 960)
        XCTAssertFalse(a.overlaps(b), "touching is not overlapping")
        XCTAssertTrue(a.overlaps(Fixture.midi(start: 959, length: 10)))
    }

    func testAddRegionTrimsTailOfEarlierRegion() {
        let (s, _, inst) = Fixture.store()
        let old = Fixture.midi(start: 0, length: 1920)
        s.addRegion(old, toTrack: inst)
        s.addRegion(Fixture.midi(start: 960, length: 1920), toTrack: inst)
        XCTAssertEqual(s.region(id: old.id)?.region.length, 960)
    }

    func testAddRegionTrimsHeadOfLaterRegion() {
        let (s, a, _) = Fixture.store()
        let old = Fixture.audio(start: 960, length: 1920)
        s.addRegion(old, toTrack: a)
        s.addRegion(Fixture.audio(start: 0, length: 1920, file: "b.wav"), toTrack: a)
        let r = s.region(id: old.id)!.region
        XCTAssertEqual(r.start, 1920); XCTAssertEqual(r.length, 960)
        XCTAssertEqual(r.content, .audio(file: "a.wav", offsetSeconds: 0.5))
    }

    func testAddRegionRemovesFullyCoveredRegion() {
        let (s, _, inst) = Fixture.store()
        let old = Fixture.midi(start: 960, length: 960)
        s.addRegion(old, toTrack: inst)
        s.selection.regionIDs = [old.id]
        s.addRegion(Fixture.midi(start: 0, length: 3840), toTrack: inst)
        XCTAssertNil(s.region(id: old.id))
        XCTAssertTrue(s.selection.regionIDs.isEmpty, "selection pruned")
        s.undo()
        XCTAssertNotNil(s.region(id: old.id), "trim and add are one undo step")
    }

    func testAddRegionInsideSplitsCoveringRegion() {
        let (s, _, inst) = Fixture.store()
        let big = Fixture.midi(start: 0, length: 3840, notes: [MIDINote(pitch: 60, start: 3000, length: 10)])
        s.addRegion(big, toTrack: inst)
        let small = Fixture.midi(start: 960, length: 960)
        s.addRegion(small, toTrack: inst)
        let regions = s.track(id: inst)!.regions
        XCTAssertEqual(regions.count, 3)
        XCTAssertEqual(regions[0].id, big.id); XCTAssertEqual(regions[0].length, 960)
        XCTAssertEqual(regions[1].start, 1920); XCTAssertEqual(regions[1].length, 1920)
        XCTAssertNotEqual(regions[1].id, big.id)
        guard case let .midi(n) = regions[1].content else { return XCTFail() }
        XCTAssertEqual(n.first?.start, 1080)
        XCTAssertEqual(regions[2].id, small.id)
    }

    func testOtherTracksAreUntouched() {
        let (s, _, inst) = Fixture.store()
        let inst2 = s.addTrack(kind: .instrument)
        let other = Fixture.midi(start: 0, length: 3840)
        s.addRegion(other, toTrack: inst2)
        s.addRegion(Fixture.midi(start: 0, length: 3840), toTrack: inst)
        XCTAssertEqual(s.region(id: other.id)?.region, other)
    }

    func testAllowPolicyKeepsOverlaps() {
        let (s, _, inst) = Fixture.store(policy: .allow)
        let old = Fixture.midi(start: 0, length: 1920)
        s.addRegion(old, toTrack: inst)
        let new = Fixture.midi(start: 960, length: 1920)
        s.addRegion(new, toTrack: inst)
        XCTAssertEqual(s.region(id: old.id)?.region.length, 1920)
        s.resolveOverlaps(keeping: new.id)
        XCTAssertEqual(s.region(id: old.id)?.region.length, 960)
        XCTAssertEqual(s.undoManager.undoActionName, "Resolve Overlaps")
        let before = s.project
        s.resolveOverlaps(keeping: UUID())
        XCTAssertEqual(s.project, before)
    }

    func testResizeAndMoveTrim() {
        let (s, _, inst) = Fixture.store()
        let a = Fixture.midi(start: 0, length: 960), b = Fixture.midi(start: 1920, length: 960)
        s.addRegion(a, toTrack: inst); s.addRegion(b, toTrack: inst)
        s.resizeRegion(id: a.id, start: 0, length: 2400)
        XCTAssertEqual(s.region(id: b.id)?.region.start, 2400)
        s.moveRegion(id: b.id, toTrack: inst, start: 1920)
        XCTAssertEqual(s.region(id: a.id)?.region.length, 1920)
    }

    func testMutateRegionDoesNotTrim() {
        let (s, _, inst) = Fixture.store()
        let a = Fixture.midi(start: 0, length: 960), b = Fixture.midi(start: 960, length: 960)
        s.addRegion(a, toTrack: inst); s.addRegion(b, toTrack: inst)
        s.mutateRegion(id: a.id, actionName: "Custom") { $0.length = 1920 }
        XCTAssertEqual(s.region(id: b.id)?.region.start, 960)
    }

    func testWinnersDoNotTrimEachOther() {
        var t = Track(name: "T", kind: .instrument)
        let a = Fixture.midi(start: 0, length: 960), b = Fixture.midi(start: 480, length: 960)
        t.regions = [a, b]
        XCTAssertEqual(t.resolvingOverlaps(winners: [a.id, b.id], in: Project()).regions, [a, b])
        XCTAssertEqual(t.resolvingOverlaps(winners: [], in: Project()).regions, [a, b])
    }
}
