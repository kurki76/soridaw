import XCTest
@testable import DAWCore

/// Contract v3.2 `Take.midiControllers`: the active take's controllers mirror into the region,
/// comp flattening merges them, and edits cut them like region controllers.
@MainActor
final class TakeControllerTests: XCTestCase {
    private let sustain = MIDIControlEvent.Kind.controlChange(64)
    private let mod = MIDIControlEvent.Kind.controlChange(1)

    private func cc(_ tick: Tick, _ kind: MIDIControlEvent.Kind, _ value: Double) -> MIDIControlEvent {
        MIDIControlEvent(tick: tick, kind: kind, value: value)
    }

    private func midiTake(_ events: [MIDIControlEvent], notes: [MIDINote] = []) -> Take {
        var t = Take(name: "", content: .midi(notes: notes))
        t.midiControllers = events
        return t
    }

    /// MIDI region at 3840, 3840 long, own controllers [mod 0.2 @0] → "Take 1"; plus take B.
    private func store(takeB: [MIDIControlEvent], activateB: Bool = true)
        -> (ProjectStore, UUID, Region, a: UUID, b: UUID) {
        let (s, _, inst) = Fixture.store()
        var r = Fixture.midi(start: 3840, length: 3840, notes: [MIDINote(pitch: 60, start: 0, length: 100)])
        r.midiControllers = [cc(0, mod, 0.2)]
        s.addRegion(r, toTrack: inst)
        let b = s.addTake(regionID: r.id, midiTake(takeB, notes: [MIDINote(pitch: 64, start: 10, length: 100)]),
                          makeActive: activateB)!
        let a = s.region(id: r.id)!.region.takes[0].id
        s.undoManager.removeAllActions()
        return (s, inst, r, a, b)
    }

    private func region(_ s: ProjectStore, _ id: UUID) -> Region { s.region(id: id)!.region }

    func testFirstAddTakeKeepsRegionControllersOnTake1AndActivatesNewTakeControllers() {
        let (s, _, r, a, b) = store(takeB: [cc(480, sustain, 1), cc(-5, mod, 3)])
        let reg = region(s, r.id)
        XCTAssertEqual(reg.take(id: a)?.midiControllers, [cc(0, mod, 0.2)])
        XCTAssertEqual(reg.take(id: b)?.midiControllers, [cc(0, mod, 1), cc(480, sustain, 1)], "sanitized")
        XCTAssertEqual(reg.midiControllers, [cc(0, mod, 1), cc(480, sustain, 1)])
    }

    func testAddTakeWithoutActivatingKeepsRegionControllers() {
        let (s, _, r, _, b) = store(takeB: [cc(480, sustain, 1)], activateB: false)
        XCTAssertEqual(region(s, r.id).midiControllers, [cc(0, mod, 0.2)])
        XCTAssertEqual(region(s, r.id).take(id: b)?.midiControllers, [cc(480, sustain, 1)])
    }

    func testAudioTakeDropsControllers() {
        let (s, a, _) = Fixture.store()
        let r = Fixture.audio(start: 0, length: 960)
        s.addRegion(r, toTrack: a)
        var t = Take(name: "", content: .audio(file: "b.wav", offsetSeconds: 0))
        t.midiControllers = [cc(0, mod, 1)]
        let id = s.addTake(regionID: r.id, t)!
        XCTAssertEqual(region(s, r.id).take(id: id)?.midiControllers, [])
        XCTAssertEqual(region(s, r.id).midiControllers, [])
    }

    func testSetActiveTakeCopiesControllersAndUndoes() {
        let (s, _, r, a, b) = store(takeB: [cc(480, sustain, 1)])
        s.setActiveTake(regionID: r.id, takeID: a)
        XCTAssertEqual(region(s, r.id).midiControllers, [cc(0, mod, 0.2)])
        s.setActiveTake(regionID: r.id, takeID: b)
        XCTAssertEqual(region(s, r.id).midiControllers, [cc(480, sustain, 1)])
        s.undo()
        XCTAssertEqual(region(s, r.id).midiControllers, [cc(0, mod, 0.2)])
    }

    func testSetActiveTakeWithoutControllersClearsRegionControllers() {
        let (s, _, r, a, b) = store(takeB: [])
        XCTAssertEqual(region(s, r.id).midiControllers, [])
        s.setActiveTake(regionID: r.id, takeID: a)
        XCTAssertEqual(region(s, r.id).midiControllers, [cc(0, mod, 0.2)])
        s.setCompSegments(regionID: r.id, [CompSegment(start: 0, length: 3840, takeID: b)])
        XCTAssertEqual(region(s, r.id).midiControllers, [], "a single full segment activates the take")
    }

    func testRemoveTakeActivatesRemainingTakeControllers() {
        let (s, _, r, _, b) = store(takeB: [cc(480, sustain, 1)])
        s.removeTake(regionID: r.id, takeID: b)
        XCTAssertEqual(region(s, r.id).midiControllers, [cc(0, mod, 0.2)])
    }

    func testFlattenMergesSegmentControllersAndRestatesHeldValues() {
        let (s, _, r, a, b) = store(takeB: [cc(0, sustain, 1), cc(500, .pitchBend, -0.5),
                                            cc(1000, mod, 0.7), cc(2500, sustain, 0)])
        s.setCompSegments(regionID: r.id, [CompSegment(start: 0, length: 1920, takeID: a),
                                           CompSegment(start: 1920, length: 1920, takeID: b)])
        XCTAssertEqual(s.flattenComp(regionID: r.id), [r.id])
        XCTAssertEqual(region(s, r.id).midiControllers, [
            cc(0, mod, 0.2),
            cc(1920, sustain, 1), cc(1920, .pitchBend, -0.5), cc(1920, mod, 0.7),
            cc(2500, sustain, 0),
        ])
        XCTAssertEqual(region(s, r.id).takes, [])
        s.undo()
        XCTAssertEqual(region(s, r.id).takes.count, 2)
    }

    func testFlattenDropsTakeControllersOutsideSegments() {
        let (s, _, r, _, b) = store(takeB: [cc(100, mod, 0.5), cc(3000, mod, 0.9)])
        s.setCompSegments(regionID: r.id, [CompSegment(start: 0, length: 1920, takeID: b)])
        s.flattenComp(regionID: r.id)
        XCTAssertEqual(region(s, r.id).midiControllers, [cc(100, mod, 0.5)])
    }

    func testSplitCutsTakeControllersWithHeldValue() {
        let (s, _, r, a, b) = store(takeB: [cc(0, sustain, 1), cc(500, sustain, 0), cc(1500, sustain, 1),
                                            cc(3000, mod, 0.4)])
        s.splitRegion(id: r.id, at: 3840 + 1000)
        let regions = s.project.tracks[1].regions
        XCTAssertEqual(regions.count, 2)
        let (left, right) = (regions[0], regions[1])
        XCTAssertEqual(left.take(id: b)?.midiControllers, [cc(0, sustain, 1), cc(500, sustain, 0)])
        XCTAssertEqual(right.take(id: b)?.midiControllers, [cc(0, sustain, 0), cc(500, sustain, 1), cc(2000, mod, 0.4)])
        XCTAssertEqual(right.take(id: a)?.midiControllers, [cc(0, mod, 0.2)], "held value restated")
        XCTAssertEqual(right.midiControllers, right.take(id: b)?.midiControllers, "active take stays mirrored")
    }

    func testTrimShrinkAndExtendMovesTakeControllers() {
        let (s, _, r, _, b) = store(takeB: [cc(0, sustain, 1), cc(2000, mod, 0.5)])
        s.trimRegion(id: r.id, start: 3840 + 1000, end: 7680)
        XCTAssertEqual(region(s, r.id).take(id: b)?.midiControllers, [cc(0, sustain, 1), cc(1000, mod, 0.5)])
        s.trimRegion(id: r.id, start: 3840 + 500, end: 7680)
        XCTAssertEqual(region(s, r.id).take(id: b)?.midiControllers, [cc(500, sustain, 1), cc(1500, mod, 0.5)])
        XCTAssertEqual(region(s, r.id).midiControllers, region(s, r.id).take(id: b)?.midiControllers)
        s.trimRegion(id: r.id, start: 3840 + 1000, end: 3840 + 2000)
        XCTAssertEqual(region(s, r.id).take(id: b)?.midiControllers, [cc(0, sustain, 1)], "end-trim drops later events")
    }

    func testOverlapTrimCutsTakeControllers() {
        let (s, inst, r, _, b) = store(takeB: [cc(0, sustain, 1), cc(3000, mod, 0.5)])
        s.addRegion(Fixture.midi(start: 0, length: 3840 + 1000), toTrack: inst)
        let kept = region(s, r.id)
        XCTAssertEqual(kept.start, 3840 + 1000)
        XCTAssertEqual(kept.take(id: b)?.midiControllers, [cc(0, sustain, 1), cc(2000, mod, 0.5)])
    }

    func testTakeControllersSurviveSaveAndOpen() throws {
        let (s, _, r, _, b) = store(takeB: [cc(480, sustain, 1)])
        let dir = try Fixture.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("T.soridaw")
        try s.save(to: url)
        let opened = try ProjectStore.open(url)
        XCTAssertEqual(opened.region(id: r.id)?.region.take(id: b)?.midiControllers, [cc(480, sustain, 1)])
    }
}
