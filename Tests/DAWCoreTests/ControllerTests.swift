import XCTest
@testable import DAWCore

@MainActor
final class ControllerTests: XCTestCase {
    private let sustain = MIDIControlEvent.Kind.controlChange(64)
    private let mod = MIDIControlEvent.Kind.controlChange(1)

    private func midiStore(events: [MIDIControlEvent] = []) -> (ProjectStore, UUID, Region) {
        let (s, _, inst) = Fixture.store()
        var r = Fixture.midi(start: 3840, length: 3840, notes: [MIDINote(pitch: 60, start: 0, length: 100),
                                                                MIDINote(pitch: 62, start: 2000, length: 100)])
        r.midiControllers = events
        s.addRegion(r, toTrack: inst)
        s.undoManager.removeAllActions()
        return (s, inst, r)
    }

    private func controllers(_ s: ProjectStore, _ id: UUID) -> [MIDIControlEvent] {
        s.region(id: id)?.region.midiControllers ?? []
    }

    func testSetControllersSanitizesAndUndoes() {
        let (s, _, r) = midiStore()
        s.setControllers([
            MIDIControlEvent(tick: 960, kind: .pitchBend, value: -3),
            MIDIControlEvent(tick: -5, kind: sustain, value: 2),
            MIDIControlEvent(tick: 480, kind: mod, value: .nan),
            MIDIControlEvent(tick: 960, kind: .channelPressure, value: -0.5),
            MIDIControlEvent(tick: 10, kind: .controlChange(200), value: 0.5),
        ], inRegion: r.id)
        XCTAssertEqual(controllers(s, r.id), [
            MIDIControlEvent(tick: 0, kind: sustain, value: 1),
            MIDIControlEvent(tick: 10, kind: .controlChange(127), value: 0.5),
            MIDIControlEvent(tick: 960, kind: .pitchBend, value: -1),
            MIDIControlEvent(tick: 960, kind: .channelPressure, value: 0),
        ])
        XCTAssertEqual(s.undoManager.undoActionName, "Edit Controllers")
        s.undo()
        XCTAssertEqual(controllers(s, r.id), [])
        s.redo()
        XCTAssertEqual(controllers(s, r.id).count, 4)
    }

    func testSetControllersOfOneKindKeepsOthers() {
        let (s, _, r) = midiStore(events: [MIDIControlEvent(tick: 0, kind: sustain, value: 1),
                                           MIDIControlEvent(tick: 100, kind: mod, value: 0.2)])
        s.setControllers([MIDIControlEvent(tick: 50, kind: mod, value: 0.7),
                          MIDIControlEvent(tick: 60, kind: .pitchBend, value: 0.5)], inRegion: r.id, kind: mod)
        XCTAssertEqual(controllers(s, r.id), [MIDIControlEvent(tick: 0, kind: sustain, value: 1),
                                              MIDIControlEvent(tick: 50, kind: mod, value: 0.7)])
    }

    func testAddAndRemoveControllers() {
        let (s, _, r) = midiStore(events: [MIDIControlEvent(tick: 0, kind: sustain, value: 1)])
        s.addControllers([MIDIControlEvent(tick: 0, kind: sustain, value: 0),
                          MIDIControlEvent(tick: 500, kind: .pitchBend, value: 0.3)], toRegion: r.id)
        XCTAssertEqual(controllers(s, r.id), [MIDIControlEvent(tick: 0, kind: sustain, value: 0),
                                              MIDIControlEvent(tick: 500, kind: .pitchBend, value: 0.3)])
        XCTAssertEqual(s.undoManager.undoActionName, "Add Controllers")
        s.removeControllers(kind: .pitchBend, fromRegion: r.id)
        XCTAssertEqual(controllers(s, r.id).map(\.kind), [sustain])
        s.removeControllers(in: 0...10, fromRegion: r.id)
        XCTAssertEqual(controllers(s, r.id), [])
        XCTAssertEqual(s.undoManager.undoActionName, "Delete Controllers")
        s.undo(); s.undo()
        XCTAssertEqual(controllers(s, r.id).count, 2)
        s.undoManager.removeAllActions()
        s.addControllers([], toRegion: r.id)
        s.removeControllers(kind: mod, fromRegion: r.id)
        XCTAssertFalse(s.canUndo)
    }

    func testControllersIgnoredForAudio() {
        let (s, audio, _) = Fixture.store()
        let a = Fixture.audio(start: 0, length: 960)
        s.addRegion(a, toTrack: audio)
        s.undoManager.removeAllActions()
        s.setControllers([MIDIControlEvent(tick: 0, kind: sustain, value: 1)], inRegion: a.id)
        s.addControllers([MIDIControlEvent(tick: 0, kind: sustain, value: 1)], toRegion: a.id)
        XCTAssertFalse(s.canUndo)
    }

    func testSplitCarriesControllerStateToRightPiece() {
        let (s, inst, r) = midiStore(events: [
            MIDIControlEvent(tick: 0, kind: sustain, value: 1),
            MIDIControlEvent(tick: 500, kind: .pitchBend, value: 0.5),
            MIDIControlEvent(tick: 900, kind: .pitchBend, value: -0.2),
            MIDIControlEvent(tick: 960, kind: mod, value: 0.4),
            MIDIControlEvent(tick: 3000, kind: sustain, value: 0),
        ])
        s.splitRegion(id: r.id, at: 3840 + 960)
        let regions = s.track(id: inst)!.regions
        XCTAssertEqual(regions[0].midiControllers.map(\.tick), [0, 500, 900])
        XCTAssertEqual(regions[1].midiControllers, [
            MIDIControlEvent(tick: 0, kind: sustain, value: 1),
            MIDIControlEvent(tick: 0, kind: .pitchBend, value: -0.2),
            MIDIControlEvent(tick: 0, kind: mod, value: 0.4),
            MIDIControlEvent(tick: 2040, kind: sustain, value: 0),
        ])
        s.undo()
        XCTAssertEqual(s.region(id: r.id)?.region.midiControllers.count, 5)
    }

    func testOverlapTrimCutsControllers() {
        let (s, inst, r) = midiStore(events: [MIDIControlEvent(tick: 100, kind: mod, value: 0.3),
                                              MIDIControlEvent(tick: 3000, kind: mod, value: 0.9)])
        s.addRegion(Fixture.midi(start: 3840, length: 1920), toTrack: inst)
        let rest = s.track(id: inst)!.regions.first { $0.id == r.id }!
        XCTAssertEqual(rest.start, 3840 + 1920)
        XCTAssertEqual(rest.midiControllers, [MIDIControlEvent(tick: 0, kind: mod, value: 0.3),
                                              MIDIControlEvent(tick: 1080, kind: mod, value: 0.9)])
    }

    func testCopyPasteAndDuplicateCarryControllers() {
        let events = [MIDIControlEvent(tick: 10, kind: .channelPressure, value: 0.6)]
        let (s, inst, r) = midiStore(events: events)
        let pasted = s.pasteRegions(s.copyRegions(ids: [r.id]), toTrack: inst, at: 20_000)
        XCTAssertEqual(s.region(id: pasted[0])?.region.midiControllers, events)
        let dup = s.duplicateRegion(id: r.id)!
        XCTAssertEqual(s.region(id: dup)?.region.midiControllers, events)
        let cut = s.cutRegions(ids: [r.id])
        XCTAssertEqual(cut.items[0].region.midiControllers, events)
    }

    func testTrimRegionLeftInAndOutKeepsContentInPlace() {
        let (s, _, r) = midiStore(events: [MIDIControlEvent(tick: 0, kind: sustain, value: 1),
                                           MIDIControlEvent(tick: 2500, kind: mod, value: 0.5)])
        s.trimRegion(id: r.id, start: 3840 + 1000, end: 7680)
        var region = s.region(id: r.id)!.region
        XCTAssertEqual(region.start, 4840)
        XCTAssertEqual(region.length, 2840)
        XCTAssertEqual(Fixture.notes(of: s, r.id).map(\.start), [1000])
        XCTAssertEqual(region.midiControllers, [MIDIControlEvent(tick: 0, kind: sustain, value: 1),
                                                MIDIControlEvent(tick: 1500, kind: mod, value: 0.5)])
        XCTAssertEqual(s.undoManager.undoActionName, "Trim Region")

        s.trimRegion(id: r.id, start: 3840 - 960, end: 7680 + 960)
        region = s.region(id: r.id)!.region
        XCTAssertEqual(region.start, 2880)
        XCTAssertEqual(region.end, 8640)
        XCTAssertEqual(Fixture.notes(of: s, r.id).map(\.start), [2960], "note stays at absolute 5840")
        XCTAssertEqual(region.midiControllers.map(\.tick), [1960, 3460])
        s.undo(); s.undo()
        XCTAssertEqual(s.region(id: r.id)?.region, r)
        s.undoManager.removeAllActions()
        s.trimRegion(id: r.id, start: 5000, end: 5000)
        s.trimRegion(id: r.id, start: r.start, end: r.end)
        XCTAssertFalse(s.canUndo)
    }

    func testTrimAudioLeftExtensionStopsAtFileStart() {
        let (s, audio, _) = Fixture.store()
        let a = Fixture.audio(start: 3840, length: 1920, offset: 0.5) // 0.5 s = 960 ticks of earlier audio
        s.addRegion(a, toTrack: audio)
        s.trimRegion(id: a.id, start: 0, end: a.end)
        let r = s.region(id: a.id)!.region
        XCTAssertEqual(r.start, 2880)
        XCTAssertEqual(r.content, .audio(file: "a.wav", offsetSeconds: 0))
        s.trimRegion(id: a.id, start: 2880 + 480, end: 2880 + 1440)
        let r2 = s.region(id: a.id)!.region
        XCTAssertEqual(r2.start, 3360)
        XCTAssertEqual(r2.length, 960)
        XCTAssertEqual(r2.content, .audio(file: "a.wav", offsetSeconds: 0.25))
    }

    func testTrimShiftsCompAndTakes() {
        let (s, audio, _) = Fixture.store()
        let a = Fixture.audio(start: 3840, length: 1920, offset: 1)
        s.addRegion(a, toTrack: audio)
        let b = s.addTake(regionID: a.id, Take(name: "", content: .audio(file: "b.wav", offsetSeconds: 2)))!
        let first = s.region(id: a.id)!.region.takes[0].id
        s.setCompSegments(regionID: a.id, [CompSegment(start: 0, length: 960, takeID: first),
                                           CompSegment(start: 960, length: 960, takeID: b)])
        s.trimRegion(id: a.id, start: 3840 - 960, end: 3840 + 1920)
        let r = s.region(id: a.id)!.region
        XCTAssertEqual(r.compSegments, [CompSegment(start: 960, length: 960, takeID: first),
                                        CompSegment(start: 1920, length: 960, takeID: b)])
        XCTAssertEqual(r.take(id: b)?.content, .audio(file: "b.wav", offsetSeconds: 1.5))
        XCTAssertEqual(r.take(id: first)?.content, .audio(file: "a.wav", offsetSeconds: 0.5))
    }
}
