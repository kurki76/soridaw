import XCTest
@testable import DAWCore

@MainActor
final class TempoEditingTests: XCTestCase {
    func testAddTempoChangeSortsReplacesAndUndoes() {
        let s = ProjectStore()
        s.addTempoChange(at: 7680, bpm: 90)
        s.addTempoChange(at: 3840, bpm: 140)
        XCTAssertEqual(s.project.tempoChanges, [TempoChange(tick: 3840, bpm: 140), TempoChange(tick: 7680, bpm: 90)])
        XCTAssertEqual(s.undoManager.undoActionName, "Add Tempo Change")
        s.addTempoChange(at: 3840, bpm: 100)
        XCTAssertEqual(s.project.tempoChanges.map(\.bpm), [100, 90])
        s.undo()
        XCTAssertEqual(s.project.tempoChanges.map(\.bpm), [140, 90])
        s.undo(); s.undo()
        XCTAssertEqual(s.project.tempoChanges, [])
        XCTAssertFalse(s.canUndo)
        s.redo()
        XCTAssertEqual(s.project.tempoChanges, [TempoChange(tick: 7680, bpm: 90)])
    }

    func testTempoChangeAtZeroBecomesInitialTempoAndBPMIsClamped() {
        let s = ProjectStore()
        s.addTempoChange(at: -50, bpm: 80)
        XCTAssertEqual(s.project.tempoBPM, 80)
        XCTAssertEqual(s.project.tempoChanges, [])
        s.addTempoChange(at: 960, bpm: 1000)
        s.addTempoChange(at: 1920, bpm: 1)
        XCTAssertEqual(s.project.tempoChanges.map(\.bpm), [300, 20])
        s.undoManager.removeAllActions()
        s.addTempoChange(at: 960, bpm: .nan)
        s.addTempoChange(at: 960, bpm: 300)
        XCTAssertFalse(s.canUndo, "invalid and unchanged edits add no step")
    }

    func testSetTempoChangesSanitizes() {
        let s = ProjectStore()
        s.setTempoChanges([
            TempoChange(tick: 960, bpm: 100), TempoChange(tick: 0, bpm: 70),
            TempoChange(tick: 960, bpm: 110), TempoChange(tick: 500, bpm: .infinity),
            TempoChange(tick: .max, bpm: 60),
        ])
        XCTAssertEqual(s.project.tempoBPM, 70)
        XCTAssertEqual(s.project.tempoChanges, [TempoChange(tick: 960, bpm: 110), TempoChange(tick: maxTimelineTick, bpm: 60)])
        XCTAssertEqual(s.undoManager.undoActionName, "Tempo Changes")
        s.undo()
        XCTAssertEqual(s.project.tempoBPM, 120)
        XCTAssertEqual(s.project.tempoChanges, [])
    }

    func testRemoveAndMoveTempoChange() {
        let s = ProjectStore()
        s.setTempoChanges([TempoChange(tick: 960, bpm: 100), TempoChange(tick: 1920, bpm: 80)])
        s.undoManager.removeAllActions()
        s.removeTempoChange(at: 5)
        XCTAssertFalse(s.canUndo)
        s.removeTempoChange(at: 960)
        XCTAssertEqual(s.project.tempoChanges, [TempoChange(tick: 1920, bpm: 80)])
        XCTAssertEqual(s.undoManager.undoActionName, "Delete Tempo Change")
        s.moveTempoChange(at: 1920, to: 3840)
        XCTAssertEqual(s.project.tempoChanges, [TempoChange(tick: 3840, bpm: 80)])
        s.moveTempoChange(at: 3840, to: 2880, bpm: 95)
        XCTAssertEqual(s.project.tempoChanges, [TempoChange(tick: 2880, bpm: 95)])
        s.moveTempoChange(at: 2880, to: 0)
        XCTAssertEqual(s.project.tempoBPM, 95)
        XCTAssertEqual(s.project.tempoChanges, [])
        s.undo(); s.undo(); s.undo(); s.undo()
        XCTAssertEqual(s.project.tempoChanges.map(\.tick), [960, 1920])
        XCTAssertEqual(s.project.tempoBPM, 120)
    }

    func testAudioRegionsKeepSecondsMIDIKeepsTicks() {
        let (s, audio, inst) = Fixture.store()
        // At 120 bpm: audio from bar 2 (2 s) lasting 2 s = 3840 ticks.
        let a = Fixture.audio(start: 3840, length: 3840)
        let m = Fixture.midi(start: 3840, length: 3840, notes: [MIDINote(pitch: 60, start: 0, length: 960)])
        s.addRegion(a, toTrack: audio)
        s.addRegion(m, toTrack: inst)
        s.addTempoChange(at: 1920, bpm: 60)
        let ra = s.region(id: a.id)!.region
        XCTAssertEqual(ra.start, 3840, "start stays on its bar")
        XCTAssertEqual(ra.length, 1920, "2 s at 60 bpm = 2 quarters")
        XCTAssertEqual(ra.durationSeconds(in: s.project), 2, accuracy: 1e-9)
        XCTAssertEqual(s.region(id: m.id)?.region.length, 3840)
        XCTAssertEqual(s.undoManager.undoActionName, "Add Tempo Change")
        s.undo()
        XCTAssertEqual(s.region(id: a.id)?.region.length, 3840)
        s.redo()
        XCTAssertEqual(s.region(id: a.id)?.region.length, 1920)
    }

    func testTempoChangeInsideAudioRegion() {
        let (s, audio, _) = Fixture.store()
        let a = Fixture.audio(start: 0, length: 7680) // 4 s at 120
        s.addRegion(a, toTrack: audio)
        s.addTempoChange(at: 3840, bpm: 240) // first 2 s unchanged, remaining 2 s at 240 → 7680 ticks
        XCTAssertEqual(s.region(id: a.id)?.region.length, 3840 + 7680)
        XCTAssertEqual(s.region(id: a.id)!.region.durationSeconds(in: s.project), 4, accuracy: 1e-9)
    }

    func testSetTempoRetimesAudioAndFadesStayValid() {
        let (s, audio, _) = Fixture.store()
        var a = Fixture.audio(start: 960, length: 1920) // 1 s
        a.fadeInSeconds = 0.4; a.fadeOutSeconds = 0.6
        s.addRegion(a, toTrack: audio)
        s.setTempo(60)
        let r = s.region(id: a.id)!.region
        XCTAssertEqual(r.start, 960)
        XCTAssertEqual(r.length, 960)
        XCTAssertEqual(r.fadeInSeconds, 0.4, accuracy: 1e-12)
        XCTAssertEqual(r.fadeOutSeconds, 0.6, accuracy: 1e-12)
        XCTAssertEqual(s.undoManager.undoActionName, "Change Tempo")
        s.undo()
        XCTAssertEqual(s.region(id: a.id)?.region.length, 1920)
        XCTAssertEqual(s.project.tempoBPM, 120)
    }

    func testRetimingDuringGestureIsOneStep() {
        let (s, audio, _) = Fixture.store()
        let a = Fixture.audio(start: 0, length: 3840)
        s.addRegion(a, toTrack: audio)
        s.undoManager.removeAllActions()
        s.beginGesture("Drag Tempo")
        for bpm in stride(from: 121.0, through: 180, by: 1.7) { s.setTempo(bpm) }
        s.setTempo(60)
        s.endGesture()
        XCTAssertEqual(s.region(id: a.id)!.region.durationSeconds(in: s.project), 2, accuracy: 0.0006, "no drift over many steps")
        XCTAssertEqual(s.undoManager.undoActionName, "Drag Tempo")
        s.undo()
        XCTAssertEqual(s.region(id: a.id)?.region.length, 3840)
        XCTAssertFalse(s.canUndo)
    }

    func testSliceAndImportUseTempoMap() throws {
        let (s, audio, _) = Fixture.store()
        s.addTempoChange(at: 3840, bpm: 60)
        s.undoManager.removeAllActions()
        let a = Fixture.audio(start: 1920, length: 3840) // 1 s at 120 then 2 quarters at 60 (2 s)
        s.addRegion(a, toTrack: audio)
        s.splitRegion(id: a.id, at: 3840 + 960)
        let right = s.project.tracks[0].regions[1]
        guard case let .audio(_, offset) = right.content else { return XCTFail() }
        XCTAssertEqual(offset, 2, accuracy: 1e-12, "1 s at 120 bpm + 1 s at 60 bpm")

        let dir = try Fixture.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let wav = dir.appendingPathComponent("one.wav")
        try Fixture.wav(frames: 48_000, rate: 48_000).write(to: wav)
        let id = try s.importAudio(from: wav, toTrack: audio, at: 3840)
        XCTAssertEqual(s.region(id: id)?.region.length, 960, "1 s at 60 bpm")
        if let staging = s.stagingBundleURL { try? FileManager.default.removeItem(at: staging) }
    }

    func testMeterChangeEditing() {
        let s = ProjectStore()
        let ts34 = TimeSignature(numerator: 3, denominator: 4)
        s.addMeterChange(atBar: 4, ts34)
        s.addMeterChange(atBar: 2, TimeSignature(numerator: 6, denominator: 8))
        XCTAssertEqual(s.project.meterChanges.map(\.bar), [2, 4])
        XCTAssertEqual(s.undoManager.undoActionName, "Add Meter Change")
        s.undoManager.removeAllActions()
        s.addMeterChange(atBar: 5, TimeSignature(numerator: 3, denominator: 5))
        s.removeMeterChange(atBar: 9)
        XCTAssertFalse(s.canUndo)
        s.addMeterChange(atBar: 0, ts34)
        XCTAssertEqual(s.project.timeSignature, ts34)
        XCTAssertEqual(s.project.meterChanges.count, 2)
        s.removeMeterChange(atBar: 2)
        XCTAssertEqual(s.project.meterChanges, [MeterChange(bar: 4, timeSignature: ts34)])
        XCTAssertEqual(s.undoManager.undoActionName, "Delete Meter Change")
        s.setMeterChanges([MeterChange(bar: 3, timeSignature: ts34), MeterChange(bar: 3, timeSignature: TimeSignature()),
                           MeterChange(bar: -1, timeSignature: TimeSignature(numerator: 5, denominator: 4))])
        XCTAssertEqual(s.project.meterChanges, [MeterChange(bar: 3, timeSignature: TimeSignature())])
        XCTAssertEqual(s.project.timeSignature, TimeSignature(numerator: 5, denominator: 4))
        s.undo(); s.undo(); s.undo()
        XCTAssertEqual(s.project.timeSignature, TimeSignature())
        XCTAssertEqual(s.project.meterChanges.map(\.bar), [2, 4])
    }

    func testMeterChangeDoesNotMoveRegions() {
        let (s, audio, inst) = Fixture.store()
        let a = Fixture.audio(start: 3840, length: 3840)
        let m = Fixture.midi(start: 7680, length: 960)
        s.addRegion(a, toTrack: audio); s.addRegion(m, toTrack: inst)
        let before = s.project.tracks
        s.addMeterChange(atBar: 1, TimeSignature(numerator: 7, denominator: 8))
        XCTAssertEqual(s.project.tracks, before)
    }
}
