import XCTest
@testable import DAWCore

@MainActor
final class TakeTests: XCTestCase {
    private func audioTake(_ file: String, offset: Double = 0) -> Take {
        Take(name: "", content: .audio(file: file, offsetSeconds: offset))
    }

    /// Audio region at bar 2 (3840, 2 s long) with takes "Take 1" (a.wav), b.wav, c.wav.
    private func comped() -> (ProjectStore, Region, [UUID]) {
        let (s, audio, _) = Fixture.store()
        let r = Fixture.audio(start: 3840, length: 3840, file: "a.wav")
        s.addRegion(r, toTrack: audio)
        let b = s.addTake(regionID: r.id, audioTake("b.wav"))!
        let c = s.addTake(regionID: r.id, audioTake("c.wav"))!
        let a = s.region(id: r.id)!.region.takes[0].id
        s.undoManager.removeAllActions()
        return (s, r, [a, b, c])
    }

    func testFirstAddTakeWrapsContentAndActivatesNewTake() {
        let (s, audio, _) = Fixture.store()
        let r = Fixture.audio(start: 0, length: 1920, file: "a.wav")
        s.addRegion(r, toTrack: audio)
        let id = s.addTake(regionID: r.id, audioTake("b.wav"))!
        let region = s.region(id: r.id)!.region
        XCTAssertEqual(region.takes.map(\.name), ["Take 1", "Take 2"])
        XCTAssertEqual(region.takes[0].content, .audio(file: "a.wav", offsetSeconds: 0))
        XCTAssertEqual(region.activeTakeID, id)
        XCTAssertEqual(region.content, .audio(file: "b.wav", offsetSeconds: 0))
        XCTAssertEqual(s.undoManager.undoActionName, "Add Take")
        s.undo()
        XCTAssertEqual(s.region(id: r.id)?.region, r)
        s.redo()
        XCTAssertEqual(s.region(id: r.id)?.region.activeTakeID, id)
    }

    func testAddTakeRejectsWrongKindDuplicateAndMissing() {
        let (s, r, ids) = comped()
        XCTAssertNil(s.addTake(regionID: r.id, Take(name: "M", content: .midi(notes: []))))
        XCTAssertNil(s.addTake(regionID: r.id, Take(id: ids[1], name: "dup", content: .audio(file: "x.wav", offsetSeconds: 0))))
        XCTAssertNil(s.addTake(regionID: UUID(), audioTake("x.wav")))
        XCTAssertFalse(s.canUndo)
        let quiet = s.addTake(regionID: r.id, Take(name: " Keeper ", content: .audio(file: "d.wav", offsetSeconds: 0)), makeActive: false)!
        let region = s.region(id: r.id)!.region
        XCTAssertEqual(region.take(id: quiet)?.name, "Keeper")
        XCTAssertEqual(region.activeTakeID, ids[2], "previous active take still plays")
    }

    func testSetActiveTake() {
        let (s, r, ids) = comped()
        s.setActiveTake(regionID: r.id, takeID: ids[0])
        let region = s.region(id: r.id)!.region
        XCTAssertEqual(region.compSegments, [CompSegment(start: 0, length: 3840, takeID: ids[0])])
        XCTAssertEqual(region.content, .audio(file: "a.wav", offsetSeconds: 0))
        XCTAssertEqual(s.undoManager.undoActionName, "Select Take")
        s.undoManager.removeAllActions()
        s.setActiveTake(regionID: r.id, takeID: UUID())
        s.setActiveTake(regionID: r.id, takeID: ids[0])
        XCTAssertFalse(s.canUndo)
    }

    func testSetCompSegmentsSortsClipsPaintsAndMerges() {
        let (s, r, ids) = comped()
        let (a, b, c) = (ids[0], ids[1], ids[2])
        s.setCompSegments(regionID: r.id, [
            CompSegment(start: 2000, length: 5000, takeID: c),   // clipped at 3840
            CompSegment(start: -100, length: 1100, takeID: a),   // clipped at 0
            CompSegment(start: 500, length: 1000, takeID: b),    // paints over a and…
            CompSegment(start: 1500, length: 300, takeID: b),    // …merges with the previous b
            CompSegment(start: 0, length: 10, takeID: UUID()),   // unknown take
            CompSegment(start: 100, length: 0, takeID: a),       // empty
        ])
        XCTAssertEqual(s.region(id: r.id)?.region.compSegments, [
            CompSegment(start: 0, length: 500, takeID: a),
            CompSegment(start: 500, length: 1300, takeID: b),
            CompSegment(start: 2000, length: 1840, takeID: c),
        ])
        XCTAssertNil(s.region(id: r.id)?.region.activeTakeID)
        XCTAssertEqual(s.undoManager.undoActionName, "Comp")
        s.setCompSegments(regionID: r.id, [CompSegment(start: 1000, length: 500, takeID: a),
                                           CompSegment(start: 0, length: 3840, takeID: c)])
        XCTAssertEqual(s.region(id: r.id)?.region.activeTakeID, c, "later segment paints over")
        s.undo()
        XCTAssertEqual(s.region(id: r.id)?.region.compSegments.count, 3)
        s.undo()
        XCTAssertEqual(s.region(id: r.id)?.region.activeTakeID, c)
    }

    func testSingleFullSegmentMirrorsContent() {
        let (s, r, ids) = comped()
        s.setCompSegments(regionID: r.id, [CompSegment(start: 0, length: 3840, takeID: ids[1])])
        XCTAssertEqual(s.region(id: r.id)?.region.content, .audio(file: "b.wav", offsetSeconds: 0))
    }

    func testRemoveTake() {
        let (s, r, ids) = comped()
        s.setCompSegments(regionID: r.id, [CompSegment(start: 0, length: 1920, takeID: ids[0]),
                                           CompSegment(start: 1920, length: 1920, takeID: ids[1])])
        s.removeTake(regionID: r.id, takeID: ids[1])
        var region = s.region(id: r.id)!.region
        XCTAssertEqual(region.takes.map(\.id), [ids[0], ids[2]])
        XCTAssertEqual(region.compSegments, [CompSegment(start: 0, length: 1920, takeID: ids[0])])
        XCTAssertEqual(s.undoManager.undoActionName, "Delete Take")
        s.removeTake(regionID: r.id, takeID: ids[0])
        region = s.region(id: r.id)!.region
        XCTAssertEqual(region.activeTakeID, ids[2], "last remaining take becomes active")
        s.removeTake(regionID: r.id, takeID: ids[2])
        region = s.region(id: r.id)!.region
        XCTAssertEqual(region.takes, [])
        XCTAssertEqual(region.compSegments, [])
        XCTAssertEqual(region.content, .audio(file: "c.wav", offsetSeconds: 0))
        s.undoManager.removeAllActions()
        s.removeTake(regionID: r.id, takeID: ids[2])
        XCTAssertFalse(s.canUndo)
        s.undoManager.removeAllActions()
    }

    func testRenameTake() {
        let (s, r, ids) = comped()
        s.renameTake(regionID: r.id, takeID: ids[1], to: "  Best ")
        XCTAssertEqual(s.region(id: r.id)?.region.take(id: ids[1])?.name, "Best")
        s.renameTake(regionID: r.id, takeID: ids[1], to: " ")
        XCTAssertEqual(s.region(id: r.id)?.region.take(id: ids[1])?.name, "Best")
        s.undo()
        XCTAssertEqual(s.region(id: r.id)?.region.take(id: ids[1])?.name, "Take 2")
    }

    func testFlattenAudioCompSplitsIntoRegions() {
        let (s, r, ids) = comped()
        s.updateTrack(id: s.project.tracks[0].id) { t in t.regions[0].fadeInSeconds = 0.1; t.regions[0].fadeOutSeconds = 0.2 }
        s.setCompSegments(regionID: r.id, [CompSegment(start: 0, length: 960, takeID: ids[0]),
                                           CompSegment(start: 1920, length: 1920, takeID: ids[1])])
        s.selection.regionIDs = [r.id]
        let result = s.flattenComp(regionID: r.id)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.first, r.id)
        let regions = s.project.tracks[0].regions
        XCTAssertEqual(regions.map(\.start), [3840, 3840 + 1920])
        XCTAssertEqual(regions.map(\.length), [960, 1920])
        XCTAssertEqual(regions[0].content, .audio(file: "a.wav", offsetSeconds: 0))
        XCTAssertEqual(regions[1].content, .audio(file: "b.wav", offsetSeconds: 1))
        XCTAssertEqual(regions.map(\.fadeInSeconds), [0.1, 0])
        XCTAssertEqual(regions.map(\.fadeOutSeconds), [0, 0.2])
        XCTAssertTrue(regions.allSatisfy { $0.takes.isEmpty && $0.compSegments.isEmpty })
        XCTAssertEqual(s.selection.regionIDs, Set(result))
        XCTAssertEqual(s.undoManager.undoActionName, "Flatten Comp")
        s.undo()
        XCTAssertEqual(s.project.tracks[0].regions.count, 1)
        XCTAssertEqual(s.project.tracks[0].regions[0].takes.count, 3)
    }

    func testFlattenMIDICompMergesNotes() {
        let (s, _, inst) = Fixture.store()
        let r = Fixture.midi(start: 0, length: 3840, notes: [MIDINote(pitch: 60, start: 0, length: 100),
                                                              MIDINote(pitch: 61, start: 2000, length: 100)])
        s.addRegion(r, toTrack: inst)
        let b = s.addTake(regionID: r.id, Take(name: "", content: .midi(notes: [
            MIDINote(pitch: 70, start: 100, length: 100), MIDINote(pitch: 71, start: 2500, length: 100)])))!
        let a = s.region(id: r.id)!.region.takes[0].id
        s.setCompSegments(regionID: r.id, [CompSegment(start: 0, length: 1920, takeID: a),
                                           CompSegment(start: 1920, length: 1920, takeID: b)])
        XCTAssertEqual(s.flattenComp(regionID: r.id), [r.id])
        let notes = Fixture.notes(of: s, r.id)
        XCTAssertEqual(notes.map(\.pitch), [60, 71])
        XCTAssertEqual(Set(notes.map(\.id)).count, 2)
        XCTAssertEqual(s.region(id: r.id)?.region.takes, [])
        s.undo()
        XCTAssertEqual(s.region(id: r.id)?.region.takes.count, 2)
    }

    func testFlattenWithoutTakesIsNoOp() {
        let (s, _, inst) = Fixture.store()
        let r = Fixture.midi(start: 0, length: 960)
        s.addRegion(r, toTrack: inst)
        s.undoManager.removeAllActions()
        XCTAssertEqual(s.flattenComp(regionID: r.id), [])
        XCTAssertEqual(s.flattenComp(regionID: UUID()), [])
        XCTAssertFalse(s.canUndo)
    }

    func testSplitCutsTakesAndComp() {
        let (s, r, ids) = comped()
        s.setCompSegments(regionID: r.id, [CompSegment(start: 0, length: 1920, takeID: ids[0]),
                                           CompSegment(start: 1920, length: 1920, takeID: ids[1])])
        s.splitRegion(id: r.id, at: 3840 + 960)
        let (left, right) = (s.project.tracks[0].regions[0], s.project.tracks[0].regions[1])
        XCTAssertEqual(left.compSegments, [CompSegment(start: 0, length: 960, takeID: ids[0])])
        XCTAssertEqual(right.compSegments, [CompSegment(start: 0, length: 960, takeID: ids[0]),
                                            CompSegment(start: 960, length: 1920, takeID: ids[1])])
        XCTAssertEqual(right.take(id: ids[1])?.content, .audio(file: "b.wav", offsetSeconds: 0.5))
        XCTAssertEqual(right.takes.map(\.id), ids, "take ids are kept")
    }

    func testResizeKeepsActiveTakeCoveringRegion() {
        let (s, r, ids) = comped()
        s.resizeRegion(id: r.id, start: 3840, length: 7680)
        XCTAssertEqual(s.region(id: r.id)?.region.activeTakeID, ids[2])
        s.resizeRegion(id: r.id, start: 3840, length: 960)
        XCTAssertEqual(s.region(id: r.id)?.region.compSegments, [CompSegment(start: 0, length: 960, takeID: ids[2])])
        s.setCompSegments(regionID: r.id, [CompSegment(start: 0, length: 480, takeID: ids[0]),
                                           CompSegment(start: 480, length: 480, takeID: ids[1])])
        s.resizeRegion(id: r.id, start: 3840, length: 600)
        XCTAssertEqual(s.region(id: r.id)?.region.compSegments, [CompSegment(start: 0, length: 480, takeID: ids[0]),
                                                                 CompSegment(start: 480, length: 120, takeID: ids[1])])
    }

    func testTakesSurviveCopyPasteWithFreshNoteIDs() {
        let (s, _, inst) = Fixture.store()
        let r = Fixture.midi(start: 0, length: 960, notes: [MIDINote(pitch: 60, start: 0, length: 10)])
        s.addRegion(r, toTrack: inst)
        _ = s.addTake(regionID: r.id, Take(name: "", content: .midi(notes: [MIDINote(pitch: 62, start: 0, length: 10)])))
        let ids = s.pasteRegions(s.copyRegions(ids: [r.id]), toTrack: inst, at: 3840)
        let copy = s.region(id: ids[0])!.region, original = s.region(id: r.id)!.region
        XCTAssertEqual(copy.takes.map(\.id), original.takes.map(\.id))
        XCTAssertEqual(copy.activeTakeID, original.activeTakeID)
        guard case let .midi(a) = copy.takes[1].content, case let .midi(b) = original.takes[1].content else { return XCTFail() }
        XCTAssertNotEqual(a[0].id, b[0].id)
    }

    func testTempoChangeRemapsAudioCompSegments() {
        let (s, audio, _) = Fixture.store()
        let a = Fixture.audio(start: 0, length: 3840)
        s.addRegion(a, toTrack: audio)
        let t2 = s.addTake(regionID: a.id, Take(name: "", content: .audio(file: "b.wav", offsetSeconds: 0)))!
        let t1 = s.region(id: a.id)!.region.takes[0].id
        s.setCompSegments(regionID: a.id, [CompSegment(start: 0, length: 1920, takeID: t1),
                                           CompSegment(start: 1920, length: 1920, takeID: t2)])
        s.setTempo(60)
        let r = s.region(id: a.id)!.region
        XCTAssertEqual(r.length, 1920)
        XCTAssertEqual(r.compSegments, [CompSegment(start: 0, length: 960, takeID: t1),
                                        CompSegment(start: 960, length: 960, takeID: t2)])
    }
}
