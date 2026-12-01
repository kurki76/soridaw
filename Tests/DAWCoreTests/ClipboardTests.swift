import XCTest
@testable import DAWCore

@MainActor
final class ClipboardTests: XCTestCase {
    func testCopyKeepsRelativeOffsetsAndDoesNotEdit() {
        let (s, a, inst) = Fixture.store()
        let m1 = Fixture.midi(start: 1920, length: 960, notes: [MIDINote(pitch: 60, start: 0, length: 10)])
        let m2 = Fixture.midi(start: 3840, length: 480)
        let au = Fixture.audio(start: 2880, length: 960)
        s.addRegion(m1, toTrack: inst); s.addRegion(m2, toTrack: inst); s.addRegion(au, toTrack: a)
        s.undoManager.removeAllActions()

        let clip = s.copyRegions(ids: [m1.id, m2.id, au.id, UUID()])
        XCTAssertFalse(s.canUndo)
        XCTAssertEqual(clip.items.map(\.region.id), [m1.id, au.id, m2.id], "timeline order")
        XCTAssertEqual(clip.items.map(\.region.start), [0, 960, 1920])
        XCTAssertEqual(clip.items.map(\.trackKind), [.instrument, .audio, .instrument])
        XCTAssertEqual(clip.items.map(\.laneOffset), [1, 0, 1], "audio track is above the instrument track")
        XCTAssertEqual(clip.length, 2400)
    }

    func testCopyOfNothingIsEmpty() {
        let (s, _, _) = Fixture.store()
        let clip = s.copyRegions(ids: [UUID()])
        XCTAssertTrue(clip.isEmpty)
        XCTAssertEqual(clip.length, 0)
        XCTAssertTrue(RegionClipboard().isEmpty)
    }

    func testPasteSingleTrackGetsFreshIDsAndOffsets() {
        let (s, _, inst) = Fixture.store()
        let note = MIDINote(pitch: 64, start: 10, length: 100)
        let m1 = Fixture.midi("One", start: 960, length: 960, notes: [note])
        let m2 = Fixture.midi("Two", start: 2880, length: 960)
        s.addRegion(m1, toTrack: inst); s.addRegion(m2, toTrack: inst)
        let clip = s.copyRegions(ids: [m1.id, m2.id])

        let ids = s.pasteRegions(clip, toTrack: inst, at: 7680)
        XCTAssertEqual(ids.count, 2)
        XCTAssertTrue(Set(ids).isDisjoint(with: [m1.id, m2.id]))
        XCTAssertEqual(s.region(id: ids[0])?.region.start, 7680)
        XCTAssertEqual(s.region(id: ids[1])?.region.start, 9600)
        XCTAssertEqual(s.region(id: ids[0])?.region.name, "One")
        let pastedNotes = Fixture.notes(of: s, ids[0])
        XCTAssertEqual(pastedNotes.map(\.pitch), [64])
        XCTAssertNotEqual(pastedNotes.first?.id, note.id, "notes get fresh ids")
        XCTAssertEqual(s.selection.regionIDs, Set(ids))
        XCTAssertEqual(s.undoManager.undoActionName, "Paste Regions")
        XCTAssertEqual(s.region(id: m1.id)?.region.start, 960, "originals untouched")
    }

    func testPasteTwiceMakesDistinctCopies() {
        let (s, _, inst) = Fixture.store()
        let m = Fixture.midi(start: 0, length: 960)
        s.addRegion(m, toTrack: inst)
        let clip = s.copyRegions(ids: [m.id])
        let first = s.pasteRegions(clip, toTrack: inst, at: 960)
        let second = s.pasteRegions(clip, toTrack: inst, at: 1920)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(s.track(id: inst)?.regions.count, 3)
        XCTAssertEqual(s.undoManager.undoActionName, "Paste Region")
    }

    func testPasteSkipsMismatchedKinds() {
        let (s, a, inst) = Fixture.store()
        let m = Fixture.midi(start: 0, length: 960)
        s.addRegion(m, toTrack: inst)
        s.undoManager.removeAllActions()
        let clip = s.copyRegions(ids: [m.id])
        XCTAssertEqual(s.pasteRegions(clip, toTrack: a, at: 0), [])
        XCTAssertTrue(s.track(id: a)?.regions.isEmpty ?? false)
        XCTAssertFalse(s.canUndo, "nothing pasted → no undo step")
        XCTAssertEqual(s.pasteRegions(clip, toTrack: UUID(), at: 0), [])
        XCTAssertEqual(s.pasteRegions(RegionClipboard(), toTrack: inst, at: 0), [])
    }

    func testPasteMultiTrackKeepsLanesAndSkipsWhatDoesNotFit() {
        let s = ProjectStore()
        let a1 = s.addTrack(kind: .audio), i1 = s.addTrack(kind: .instrument)
        let a2 = s.addTrack(kind: .audio), i2 = s.addTrack(kind: .instrument)
        let au = Fixture.audio(start: 0, length: 960)
        let mi = Fixture.midi(start: 480, length: 960)
        s.addRegion(au, toTrack: a1); s.addRegion(mi, toTrack: i1)
        let clip = s.copyRegions(ids: [au.id, mi.id])

        let ids = s.pasteRegions(clip, toTrack: a2, at: 9600)
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(s.track(id: a2)?.regions.map(\.start), [9600])
        XCTAssertEqual(s.track(id: i2)?.regions.map(\.start), [10_080])

        // Pasting one lane lower: the audio item lands on i1 (wrong kind), the MIDI item on a2 (wrong kind).
        XCTAssertEqual(s.pasteRegions(clip, toTrack: i1, at: 0), [])
        // Bottom track: the second lane does not exist; the audio item mismatches i2.
        XCTAssertEqual(s.pasteRegions(clip, toTrack: i2, at: 0), [])
    }

    func testPasteWinsOverlapsAndClampsPosition() {
        let (s, _, inst) = Fixture.store()
        let m = Fixture.midi(start: 0, length: 960)
        let under = Fixture.midi(start: 1920, length: 3840)
        s.addRegion(m, toTrack: inst); s.addRegion(under, toTrack: inst)
        let clip = s.copyRegions(ids: [m.id])
        let ids = s.pasteRegions(clip, toTrack: inst, at: 2880)
        XCTAssertEqual(s.region(id: under.id)?.region.length, 960, "underlying region trimmed")
        XCTAssertEqual(s.region(id: ids[0])?.region.start, 2880)
        let neg = s.pasteRegions(clip, toTrack: inst, at: -500)
        XCTAssertEqual(s.region(id: neg[0])?.region.start, 0)
    }

    func testPasteUndoRedo() {
        let (s, _, inst) = Fixture.store()
        let m = Fixture.midi(start: 0, length: 960)
        s.addRegion(m, toTrack: inst)
        let before = s.project
        let ids = s.pasteRegions(s.copyRegions(ids: [m.id]), toTrack: inst, at: 3840)
        s.undo()
        XCTAssertEqual(s.project, before)
        XCTAssertTrue(s.selection.regionIDs.isEmpty, "selection pruned after undo")
        s.redo()
        XCTAssertEqual(s.region(id: ids[0])?.region.start, 3840)
    }

    func testCutIsOneUndoStep() {
        let (s, a, inst) = Fixture.store()
        let m = Fixture.midi(start: 960, length: 960)
        let au = Fixture.audio(start: 0, length: 960)
        s.addRegion(m, toTrack: inst); s.addRegion(au, toTrack: a)
        s.selection.regionIDs = [m.id, au.id]
        let before = s.project

        let clip = s.cutRegions(ids: [m.id, au.id])
        XCTAssertEqual(clip.items.count, 2)
        XCTAssertNil(s.region(id: m.id)); XCTAssertNil(s.region(id: au.id))
        XCTAssertTrue(s.selection.regionIDs.isEmpty)
        XCTAssertEqual(s.undoManager.undoActionName, "Cut Regions")
        s.undo()
        XCTAssertEqual(s.project, before)
        s.redo()
        XCTAssertNil(s.region(id: m.id))

        let ids = s.pasteRegions(clip, toTrack: a, at: 0)
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(s.track(id: inst)?.regions.first?.start, 960)
    }

    func testCutOfNothingRegistersNothing() {
        let (s, _, _) = Fixture.store()
        XCTAssertTrue(s.cutRegions(ids: [UUID()]).isEmpty)
        XCTAssertFalse(s.canUndo)
        let (s2, _, inst) = Fixture.store()
        let m = Fixture.midi(start: 0, length: 960)
        s2.addRegion(m, toTrack: inst)
        s2.cutRegions(ids: [m.id])
        XCTAssertEqual(s2.undoManager.undoActionName, "Cut Region")
    }

    func testClipboardKeepsFades() {
        let (s, a, _) = Fixture.store()
        let r = Fixture.audio(start: 0, length: 3840)
        s.addRegion(r, toTrack: a)
        s.setRegionFades(id: r.id, fadeIn: 0.25, fadeOut: 0.5)
        let ids = s.pasteRegions(s.copyRegions(ids: [r.id]), toTrack: a, at: 7680)
        let pasted = s.region(id: ids[0])?.region
        XCTAssertEqual(pasted?.fadeInSeconds, 0.25)
        XCTAssertEqual(pasted?.fadeOutSeconds, 0.5)
    }
}
