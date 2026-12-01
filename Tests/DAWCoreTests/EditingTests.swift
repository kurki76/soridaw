import XCTest
@testable import DAWCore

@MainActor
final class EditingTests: XCTestCase {
    // MARK: Tracks

    func testAddRemoveTrackNamesColorsAndSelection() {
        let s = ProjectStore()
        let ids = (0..<9).map { _ in s.addTrack(kind: .audio) }
        XCTAssertEqual(s.track(id: ids[0])?.name, "Audio 1")
        XCTAssertEqual(s.track(id: ids[8])?.colorIndex, 0, "wraps after 8 colours")
        XCTAssertEqual(s.selection.trackID, ids[8])
        s.removeTrack(id: ids[8])
        XCTAssertNil(s.selection.trackID)
        XCTAssertEqual(s.project.tracks.count, 8)
        let inst = s.addTrack(kind: .instrument)
        XCTAssertEqual(s.track(id: inst)?.name, "Inst 1")
        XCTAssertNotNil(s.track(id: inst)?.synth)
    }

    func testRenameTrack() {
        let (s, a, _) = Fixture.store()
        s.renameTrack(id: a, to: "  Vocals \n")
        XCTAssertEqual(s.track(id: a)?.name, "Vocals")
        XCTAssertEqual(s.undoManager.undoActionName, "Rename Track")
        s.renameTrack(id: a, to: "   ")
        XCTAssertEqual(s.track(id: a)?.name, "Vocals")
    }

    func testSetTrackColorWraps() {
        let (s, a, _) = Fixture.store()
        s.setTrackColor(id: a, colorIndex: 5)
        XCTAssertEqual(s.track(id: a)?.colorIndex, 5)
        s.setTrackColor(id: a, colorIndex: 10)
        XCTAssertEqual(s.track(id: a)?.colorIndex, 2)
        s.setTrackColor(id: a, colorIndex: -1)
        XCTAssertEqual(s.track(id: a)?.colorIndex, 7)
    }

    func testMoveTrack() {
        let s = ProjectStore()
        let ids = (0..<4).map { _ in s.addTrack(kind: .audio) }
        s.moveTrack(id: ids[0], to: 2)
        XCTAssertEqual(s.project.tracks.map(\.id), [ids[1], ids[2], ids[0], ids[3]])
        s.moveTrack(id: ids[3], to: -5)
        XCTAssertEqual(s.project.tracks.map(\.id), [ids[3], ids[1], ids[2], ids[0]])
        s.moveTrack(id: ids[3], to: 99)
        XCTAssertEqual(s.project.tracks.last?.id, ids[3])
        s.moveTrack(id: UUID(), to: 0)
        XCTAssertEqual(s.project.tracks.count, 4)
        s.undo()
        XCTAssertEqual(s.project.tracks.first?.id, ids[3])
    }

    func testMoveTracksOnMoveSemantics() {
        let s = ProjectStore()
        let ids = (0..<5).map { _ in s.addTrack(kind: .audio) }
        // Move tracks 0 and 2 to before index 4 → [1, 3, 0, 2, 4]
        s.moveTracks(fromOffsets: IndexSet([0, 2]), toOffset: 4)
        XCTAssertEqual(s.project.tracks.map(\.id), [ids[1], ids[3], ids[0], ids[2], ids[4]])
        // Move last to top.
        s.moveTracks(fromOffsets: IndexSet([4]), toOffset: 0)
        XCTAssertEqual(s.project.tracks.first?.id, ids[4])
        // Destination past the end clamps; invalid indices are ignored.
        s.moveTracks(fromOffsets: IndexSet([0, 42]), toOffset: 100)
        XCTAssertEqual(s.project.tracks.last?.id, ids[4])
        let snapshot = s.project
        s.moveTracks(fromOffsets: IndexSet([42]), toOffset: 0)
        XCTAssertEqual(s.project, snapshot)
    }

    // MARK: Regions

    func testMoveRegionBetweenTracksRespectsKind() {
        let (s, a, inst) = Fixture.store()
        let inst2 = s.addTrack(kind: .instrument)
        let r = Fixture.midi(start: 0, length: 960)
        s.addRegion(r, toTrack: inst)
        s.moveRegion(id: r.id, toTrack: inst2, start: -50)
        XCTAssertEqual(s.region(id: r.id)?.trackID, inst2)
        XCTAssertEqual(s.region(id: r.id)?.region.start, 0)
        s.moveRegion(id: r.id, toTrack: a, start: 960)
        XCTAssertEqual(s.region(id: r.id)?.trackID, inst2, "MIDI cannot go to an audio track")
        XCTAssertEqual(s.region(id: r.id)?.region.start, 960)
        let before = s.project
        s.moveRegion(id: UUID(), toTrack: inst, start: 0)
        s.moveRegion(id: r.id, toTrack: UUID(), start: 0)
        XCTAssertEqual(s.project, before)
    }

    func testAddRegionToMissingTrackIsNoOp() {
        let (s, _, _) = Fixture.store()
        s.addRegion(Fixture.midi(start: 0, length: 1), toTrack: UUID())
        XCTAssertFalse(s.canUndo)
    }

    func testResizeRegionClamps() {
        let (s, _, inst) = Fixture.store()
        let r = Fixture.midi(start: 960, length: 960)
        s.addRegion(r, toTrack: inst)
        s.resizeRegion(id: r.id, start: -10, length: 0)
        XCTAssertEqual(s.region(id: r.id)?.region.start, 0)
        XCTAssertEqual(s.region(id: r.id)?.region.length, 1)
    }

    func testSplitMIDIRegion() {
        let (s, _, inst) = Fixture.store()
        let n1 = MIDINote(pitch: 60, start: 0, length: 480), n2 = MIDINote(pitch: 62, start: 960, length: 480)
        let r = Fixture.midi(start: 1000, length: 1920, notes: [n1, n2])
        s.addRegion(r, toTrack: inst)
        s.splitRegion(id: r.id, at: 1000)  // edge: no-op
        s.splitRegion(id: r.id, at: 2920)  // edge: no-op
        s.splitRegion(id: UUID(), at: 1500)
        XCTAssertEqual(s.track(id: inst)?.regions.count, 1)
        s.splitRegion(id: r.id, at: 1960)
        let regions = s.track(id: inst)!.regions
        XCTAssertEqual(regions.count, 2)
        XCTAssertEqual(regions[0].id, r.id)
        XCTAssertEqual(regions[0].length, 960)
        XCTAssertEqual(regions[1].start, 1960)
        XCTAssertEqual(regions[1].length, 960)
        XCTAssertEqual(Fixture.notes(of: s, r.id).map(\.id), [n1.id])
        let right = Fixture.notes(of: s, regions[1].id)
        XCTAssertEqual(right.map(\.start), [0])
        XCTAssertNotEqual(right.first?.id, n2.id, "right half gets fresh note ids")
    }

    func testSplitAudioRegionAdvancesOffset() {
        let (s, a, _) = Fixture.store()
        let r = Fixture.audio(start: 0, length: 3840, offset: 0.25)
        s.addRegion(r, toTrack: a)
        s.splitRegion(id: r.id, at: 1920) // 2 beats at 120 BPM = 1 s
        let right = s.track(id: a)!.regions[1]
        XCTAssertEqual(right.content, .audio(file: "a.wav", offsetSeconds: 1.25))
    }

    func testDeleteRegionsUpdatesSelection() {
        let (s, a, inst) = Fixture.store()
        let r1 = Fixture.midi(start: 0, length: 960), r2 = Fixture.audio(start: 0, length: 960)
        s.addRegion(r1, toTrack: inst); s.addRegion(r2, toTrack: a)
        s.selection.regionIDs = [r1.id, r2.id]
        s.deleteRegions(ids: [r1.id])
        XCTAssertEqual(s.selection.regionIDs, [r2.id])
        XCTAssertNil(s.region(id: r1.id))
    }

    func testDuplicateRegion() {
        let (s, _, inst) = Fixture.store()
        let r = Fixture.midi(start: 960, length: 960, notes: [MIDINote(pitch: 60, start: 0, length: 100)])
        s.addRegion(r, toTrack: inst)
        let copy = s.duplicateRegion(id: r.id)
        XCTAssertNotNil(copy)
        let c = s.region(id: copy!)!
        XCTAssertEqual(c.trackID, inst)
        XCTAssertEqual(c.region.start, 1920)
        XCTAssertEqual(c.region.length, 960)
        XCTAssertNotEqual(Fixture.notes(of: s, copy!).first?.id, Fixture.notes(of: s, r.id).first?.id)
        XCTAssertEqual(s.selection.regionIDs, [copy!])
        XCTAssertEqual(s.undoManager.undoActionName, "Duplicate Region")
        XCTAssertNil(s.duplicateRegion(id: UUID()))
    }

    func testDuplicateRegionsKeepsLayoutAndTrimsUnderneath() {
        let (s, a, inst) = Fixture.store()
        let r1 = Fixture.midi(start: 0, length: 960), r2 = Fixture.audio(start: 480, length: 960)
        let underneath = Fixture.midi(start: 1440, length: 3840)
        s.addRegion(r1, toTrack: inst); s.addRegion(r2, toTrack: a); s.addRegion(underneath, toTrack: inst)
        let copies = s.duplicateRegions(ids: [r1.id, r2.id])
        XCTAssertEqual(copies.count, 2)
        XCTAssertEqual(s.region(id: copies[0])?.region.start, 1440)
        XCTAssertEqual(s.region(id: copies[0])?.trackID, inst)
        XCTAssertEqual(s.region(id: copies[1])?.region.start, 1920)
        XCTAssertEqual(s.region(id: copies[1])?.trackID, a)
        // The copy at 1440..2400 covers the head of `underneath`, which is trimmed to start at 2400.
        XCTAssertEqual(s.region(id: underneath.id)?.region.start, 2400)
        XCTAssertEqual(s.undoManager.undoActionName, "Duplicate Regions")
        XCTAssertEqual(s.duplicateRegions(ids: []), [])
    }

    func testMoveRegionsClampsGroup() {
        let (s, a, inst) = Fixture.store()
        let r1 = Fixture.midi(start: 480, length: 100), r2 = Fixture.audio(start: 2000, length: 100)
        s.addRegion(r1, toTrack: inst); s.addRegion(r2, toTrack: a)
        s.moveRegions(ids: [r1.id, r2.id], by: 960)
        XCTAssertEqual(s.region(id: r1.id)?.region.start, 1440)
        XCTAssertEqual(s.region(id: r2.id)?.region.start, 2960)
        s.moveRegions(ids: [r1.id, r2.id], by: -10_000)
        XCTAssertEqual(s.region(id: r1.id)?.region.start, 0)
        XCTAssertEqual(s.region(id: r2.id)?.region.start, 1520)
        let before = s.project
        s.moveRegions(ids: [r1.id], by: -5)   // already at 0
        s.moveRegions(ids: [UUID()], by: 10)
        XCTAssertEqual(s.project, before)
    }

    func testMuteAndRenameRegion() {
        let (s, _, inst) = Fixture.store()
        let r = Fixture.midi(start: 0, length: 960)
        s.addRegion(r, toTrack: inst)
        s.setRegionMuted(ids: [r.id], true)
        XCTAssertEqual(s.region(id: r.id)?.region.isMuted, true)
        XCTAssertEqual(s.undoManager.undoActionName, "Mute Region")
        s.setRegionMuted(ids: [r.id], false)
        XCTAssertEqual(s.undoManager.undoActionName, "Unmute Region")
        s.renameRegion(id: r.id, to: " Chorus ")
        XCTAssertEqual(s.region(id: r.id)?.region.name, "Chorus")
        s.renameRegion(id: r.id, to: "")
        XCTAssertEqual(s.region(id: r.id)?.region.name, "Chorus")
    }

    // MARK: Project settings

    func testProjectSettingsClampAndValidate() {
        let s = ProjectStore()
        s.setTempo(500); XCTAssertEqual(s.project.tempoBPM, 300)
        s.setTempo(1); XCTAssertEqual(s.project.tempoBPM, 20)
        s.setTempo(.nan); XCTAssertEqual(s.project.tempoBPM, 20)
        s.setMasterVolume(3); XCTAssertEqual(s.project.masterVolume, 2)
        s.setMasterVolume(-1); XCTAssertEqual(s.project.masterVolume, 0)
        s.setMasterVolume(.infinity); XCTAssertEqual(s.project.masterVolume, 0)
        s.setTimeSignature(TimeSignature(numerator: 7, denominator: 8))
        XCTAssertEqual(s.project.timeSignature, TimeSignature(numerator: 7, denominator: 8))
        s.setTimeSignature(TimeSignature(numerator: 4, denominator: 5))
        XCTAssertEqual(s.project.timeSignature.denominator, 8)
    }

    func testHugeRegionPositionsClamp() {
        let (s, _, inst) = Fixture.store()
        let r = Fixture.midi(start: 0, length: 960)
        s.addRegion(r, toTrack: inst)
        s.moveRegions(ids: [r.id], by: Tick.max)
        XCTAssertEqual(s.region(id: r.id)?.region.start, maxTimelineTick)
        s.moveRegion(id: r.id, toTrack: inst, start: Tick.max)
        XCTAssertEqual(s.region(id: r.id)?.region.start, maxTimelineTick)
        s.resizeRegion(id: r.id, start: Tick.max, length: Tick.max)
        XCTAssertEqual(s.region(id: r.id)?.region.length, maxTimelineTick)
    }
}
