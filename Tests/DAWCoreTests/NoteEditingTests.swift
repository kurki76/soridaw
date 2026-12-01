import XCTest
@testable import DAWCore

@MainActor
final class NoteEditingTests: XCTestCase {
    private func setUp(regionStart: Tick = 0, notes: [MIDINote]) -> (ProjectStore, UUID) {
        let (s, _, inst) = Fixture.store()
        let r = Fixture.midi(start: regionStart, length: 3840 * 4, notes: notes)
        s.addRegion(r, toTrack: inst)
        return (s, r.id)
    }

    func testQuantizeFullStrength() {
        let n1 = MIDINote(pitch: 60, start: 230, length: 100), n2 = MIDINote(pitch: 62, start: 500, length: 100)
        let (s, r) = setUp(notes: [n1, n2])
        s.quantize(regionID: r, grid: .eighth)
        XCTAssertEqual(Fixture.notes(of: s, r).map(\.start), [0, 480])
        XCTAssertEqual(Fixture.notes(of: s, r).map(\.length), [100, 100])
        XCTAssertEqual(s.undoManager.undoActionName, "Quantize")
    }

    func testQuantizeUsesAbsoluteGridInOffsetRegion() {
        // Region starts at 100: note at relative 400 = absolute 500 → snaps to 480 → relative 380.
        let n = MIDINote(pitch: 60, start: 400, length: 10)
        let (s, r) = setUp(regionStart: 100, notes: [n, MIDINote(pitch: 61, start: 0, length: 10)])
        s.quantize(regionID: r, grid: .eighth)
        XCTAssertEqual(Fixture.notes(of: s, r).map(\.start), [380, 0], "second clamps to region start")
    }

    func testQuantizeStrengthAndSubset() {
        let a = MIDINote(pitch: 60, start: 100, length: 10), b = MIDINote(pitch: 61, start: 1060, length: 10)
        let (s, r) = setUp(notes: [a, b])
        s.quantize(regionID: r, grid: .quarter, noteIDs: [b.id], strength: 0.5)
        XCTAssertEqual(Fixture.notes(of: s, r).map(\.start), [100, 1010])
        s.quantize(regionID: r, grid: .quarter, strength: 7)   // clamps to 1
        XCTAssertEqual(Fixture.notes(of: s, r).map(\.start), [0, 960])
        let before = s.project
        s.quantize(regionID: r, grid: .quarter, strength: 0)
        s.quantize(regionID: r, grid: .quarter, strength: .nan) // treated as 1, already on grid
        s.quantize(regionID: UUID(), grid: .quarter)
        XCTAssertEqual(s.project, before)
    }

    func testQuantizeTriplets() {
        let (s, r) = setUp(notes: [MIDINote(pitch: 60, start: 330, length: 10)])
        s.quantize(regionID: r, grid: .eighthTriplet)
        XCTAssertEqual(Fixture.notes(of: s, r).first?.start, 320)
    }

    func testQuantizeLengths() {
        let a = MIDINote(pitch: 60, start: 0, length: 500), b = MIDINote(pitch: 61, start: 100, length: 50)
        let (s, r) = setUp(notes: [a, b])
        s.quantizeLengths(regionID: r, grid: .eighth)
        XCTAssertEqual(Fixture.notes(of: s, r).map(\.length), [480, 480], "b's end snaps to 0 → min one step")
        s.quantizeLengths(regionID: UUID(), grid: .eighth)
    }

    func testQuantizeIgnoresAudioRegion() {
        let (s, a, _) = Fixture.store()
        let r = Fixture.audio(start: 0, length: 960)
        s.addRegion(r, toTrack: a)
        let before = s.project
        s.quantize(regionID: r.id, grid: .quarter)
        s.setVelocity(ids: [], inRegion: r.id, to: 5)
        s.addNotes([MIDINote(pitch: 1, start: 0, length: 1)], toRegion: r.id)
        s.deleteNotes(ids: [UUID()], fromRegion: r.id)
        XCTAssertEqual(s.project, before)
    }

    func testMoveNotesClamps() {
        let a = MIDINote(pitch: 126, start: 100, length: 10), b = MIDINote(pitch: 1, start: 960, length: 10)
        let (s, r) = setUp(notes: [a, b])
        s.moveNotes(ids: [a.id, b.id], inRegion: r, by: -480, pitch: 3)
        XCTAssertEqual(Fixture.notes(of: s, r).map(\.start), [0, 480])
        XCTAssertEqual(Fixture.notes(of: s, r).map(\.pitch), [127, 4])
        s.moveNotes(ids: [b.id], inRegion: r, by: 0, pitch: -10)
        XCTAssertEqual(Fixture.notes(of: s, r).map(\.pitch), [127, 0])
        XCTAssertEqual(s.undoManager.undoActionName, "Move Notes")
    }

    func testLengthEdits() {
        let a = MIDINote(pitch: 60, start: 0, length: 100), b = MIDINote(pitch: 61, start: 0, length: 300)
        let (s, r) = setUp(notes: [a, b])
        s.resizeNotes(ids: [a.id, b.id], inRegion: r, by: -200)
        XCTAssertEqual(Fixture.notes(of: s, r).map(\.length), [1, 100])
        s.setNoteLength(ids: [a.id], inRegion: r, to: 480)
        XCTAssertEqual(Fixture.notes(of: s, r).map(\.length), [480, 100])
        s.setNoteLength(ids: [a.id], inRegion: r, to: -1)
        XCTAssertEqual(Fixture.notes(of: s, r).first?.length, 1)
    }

    func testVelocityEdits() {
        let a = MIDINote(pitch: 60, velocity: 100, start: 0, length: 10)
        let b = MIDINote(pitch: 61, velocity: 10, start: 0, length: 10)
        let (s, r) = setUp(notes: [a, b])
        s.adjustVelocity(ids: [a.id, b.id], inRegion: r, by: 40)
        XCTAssertEqual(Fixture.notes(of: s, r).map(\.velocity), [127, 50])
        s.adjustVelocity(ids: [b.id], inRegion: r, by: -500)
        XCTAssertEqual(Fixture.notes(of: s, r).map(\.velocity), [127, 1])
        s.setVelocity(ids: [a.id, b.id], inRegion: r, to: 64)
        XCTAssertEqual(Fixture.notes(of: s, r).map(\.velocity), [64, 64])
        s.setVelocity(ids: [a.id], inRegion: r, to: 0)
        XCTAssertEqual(Fixture.notes(of: s, r).first?.velocity, 1)
        XCTAssertEqual(s.undoManager.undoActionName, "Velocity")
    }

    func testAddAndDeleteNotes() {
        let (s, r) = setUp(notes: [])
        s.addNotes([], toRegion: r)
        XCTAssertFalse(s.undoManager.undoActionName == "Add Note")
        let n = MIDINote(pitch: 200, velocity: 0, start: -5, length: 0)
        s.addNotes([n], toRegion: r)
        let added = Fixture.notes(of: s, r).first!
        XCTAssertEqual(added.pitch, 127); XCTAssertEqual(added.velocity, 1)
        XCTAssertEqual(added.start, 0); XCTAssertEqual(added.length, 1)
        XCTAssertEqual(s.undoManager.undoActionName, "Add Note")
        let more = [MIDINote(pitch: 60, start: 0, length: 1), MIDINote(pitch: 61, start: 0, length: 1)]
        s.addNotes(more, toRegion: r)
        XCTAssertEqual(s.undoManager.undoActionName, "Add Notes")
        s.deleteNotes(ids: [n.id], fromRegion: r)
        XCTAssertEqual(s.undoManager.undoActionName, "Delete Note")
        s.deleteNotes(ids: Set(more.map(\.id)), fromRegion: r)
        XCTAssertEqual(s.undoManager.undoActionName, "Delete Notes")
        XCTAssertTrue(Fixture.notes(of: s, r).isEmpty)
    }

    func testEditNotesSanitizesCustomChange() {
        let (s, r) = setUp(notes: [MIDINote(pitch: 60, start: 0, length: 10)])
        s.editNotes(regionID: r, ids: nil, actionName: "Custom") { $0.start = -100; $0.length = -3 }
        let n = Fixture.notes(of: s, r).first!
        XCTAssertEqual(n.start, 0); XCTAssertEqual(n.length, 1)
    }

    func testSetNotesOnlyAffectsMIDI() {
        let (s, a, inst) = Fixture.store()
        let audio = Fixture.audio(start: 0, length: 960), midi = Fixture.midi(start: 0, length: 960)
        s.addRegion(audio, toTrack: a); s.addRegion(midi, toTrack: inst)
        let notes = [MIDINote(pitch: 60, start: 0, length: 10)]
        s.setNotes(notes, inRegion: audio.id)
        s.setNotes(notes, inRegion: midi.id)
        XCTAssertEqual(s.region(id: audio.id)?.region.content, audio.content)
        XCTAssertEqual(Fixture.notes(of: s, midi.id), notes)
    }

    func testHugeDeltasClampInsteadOfTrapping() {
        let n = MIDINote(pitch: 60, start: 10, length: 10)
        let (s, r) = setUp(notes: [n])
        s.moveNotes(ids: [n.id], inRegion: r, by: Tick.max)
        XCTAssertEqual(Fixture.notes(of: s, r).first?.start, maxTimelineTick)
        s.moveNotes(ids: [n.id], inRegion: r, by: Tick.min)
        XCTAssertEqual(Fixture.notes(of: s, r).first?.start, 0)
        s.resizeNotes(ids: [n.id], inRegion: r, by: Tick.max)
        XCTAssertEqual(Fixture.notes(of: s, r).first?.length, maxTimelineTick)
    }
}
