import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

@MainActor
final class LiveAudioEngineTests: XCTestCase {
    private func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// Skips when no output device is rendering (e.g. headless CI).
    private func requireRendering(_ engine: LiveAudioEngine) throws {
        let deadline = Date().addingTimeInterval(1)
        while engine.graphForTesting.clock.renderedUpTo.load() < 0, Date() < deadline { spin(0.02) }
        try XCTSkipIf(engine.graphForTesting.clock.renderedUpTo.load() < 0, "No audio output device is rendering")
    }

    func testTransportStateMachine() {
        let engine = LiveAudioEngine()
        engine.load(project: Fixture.project([]), bundleURL: nil)
        engine.seek(to: 1_920)
        XCTAssertEqual(engine.transport.position, 1_920)
        engine.setCycle(enabled: true, start: 3_840, end: 960)
        XCTAssertTrue(engine.transport.isCycleEnabled)
        XCTAssertEqual(engine.transport.cycleStart, 960, "start/end are ordered")
        XCTAssertEqual(engine.transport.cycleEnd, 3_840)
        engine.setMetronome(true)
        XCTAssertTrue(engine.transport.isMetronomeOn)
        engine.play()
        XCTAssertTrue(engine.transport.isPlaying)
        engine.stop()
        XCTAssertFalse(engine.transport.isPlaying)
        engine.seek(to: -50)
        XCTAssertEqual(engine.transport.position, 0)
    }

    func testPlaybackAdvancesPositionInRenderTime() throws {
        let engine = LiveAudioEngine()
        engine.load(project: Fixture.project([]), bundleURL: nil)
        try requireRendering(engine)
        engine.play()
        spin(0.5)
        let position = engine.transport.position
        engine.stop()
        // ~0.44 s of audio at 120 BPM ≈ 845 ticks; allow generous scheduling slack.
        XCTAssertGreaterThan(position, 400)
        XCTAssertLessThan(position, 1_400)
        XCTAssertEqual(engine.transport.position, position, "stop keeps the position")
    }

    func testCycleKeepsPositionInsideLoop() throws {
        let engine = LiveAudioEngine()
        engine.load(project: Fixture.project([]), bundleURL: nil)
        try requireRendering(engine)
        engine.setCycle(enabled: true, start: 0, end: 240) // 1/16 note = 62.5 ms
        engine.play()
        for _ in 0..<10 {
            spin(0.05)
            XCTAssertLessThan(engine.transport.position, 240)
        }
        engine.stop()
    }

    func testLiveNoteReachesTrackAndMasterMeters() throws {
        let engine = LiveAudioEngine()
        let track = Fixture.sineTrack()
        engine.load(project: Fixture.project([track]), bundleURL: nil)
        try requireRendering(engine)
        engine.noteOn(trackID: track.id, pitch: 69, velocity: 127)
        spin(0.3)
        let trackLevel = engine.meter(for: track.id)
        let masterLevel = engine.meter(for: nil)
        engine.noteOff(trackID: track.id, pitch: 69)
        XCTAssertGreaterThan(trackLevel.peakLeft, 0.05)
        XCTAssertGreaterThan(masterLevel.peakRight, 0.05)
        XCTAssertEqual(engine.meter(for: UUID()), MeterLevel())
    }

    func testBusMeterAndRoutingChanges() throws {
        let engine = LiveAudioEngine()
        let bus = Bus(name: "Group")
        var track = Fixture.sineTrack()
        track.outputBusID = bus.id
        var project = Fixture.project([track])
        project.buses = [bus]
        engine.load(project: project, bundleURL: nil)
        try requireRendering(engine)
        engine.noteOn(trackID: track.id, pitch: 69, velocity: 127)
        spin(0.3)
        XCTAssertGreaterThan(engine.meter(for: bus.id).peakLeft, 0.05, "track output reaches the bus")
        // Route back to the master and send pre-fader instead: the bus still hears it.
        project.tracks[0].outputBusID = nil
        project.tracks[0].sends = [Send(busID: bus.id, level: 1, isPreFader: true)]
        engine.load(project: project, bundleURL: nil)
        XCTAssertEqual(engine.graphForTesting.strips[track.id]?.sendStages.count, 1)
        spin(0.3)
        XCTAssertGreaterThan(engine.meter(for: bus.id).peakLeft, 0.05, "send reaches the bus")
        XCTAssertGreaterThan(engine.meter(for: nil).peakLeft, 0.05)
        project.buses = []
        engine.load(project: project, bundleURL: nil)
        XCTAssertTrue(engine.graphForTesting.buses.isEmpty)
        XCTAssertEqual(engine.graphForTesting.strips[track.id]?.sendStages.count, 0, "sends to a deleted bus are dropped")
        spin(0.2)
        engine.noteOff(trackID: track.id, pitch: 69)
        XCTAssertEqual(engine.meter(for: bus.id), MeterLevel())
    }

    func testLiveAudioRegionPlaysAndReschedulesOnEdit() throws {
        let bundle = try Fixture.makeBundle()
        defer { try? FileManager.default.removeItem(at: bundle) }
        try Fixture.writeWAV(named: "dc.wav", in: bundle, frames: 48_000 * 8) { _ in 0.5 }
        var track = Track(name: "Audio", kind: .audio)
        track.regions = [Region(name: "R", start: 0, length: ticksPerQuarter * 16, content: .audio(file: "dc.wav", offsetSeconds: 0))]
        var project = Fixture.project([track])
        let engine = LiveAudioEngine()
        engine.load(project: project, bundleURL: bundle)
        try requireRendering(engine)
        engine.play()
        spin(0.4)
        XCTAssertEqual(engine.meter(for: track.id).peakLeft, 0.5, accuracy: 0.01)

        // Move the region far away while playing: the player is rescheduled and goes quiet.
        project.tracks[0].regions[0].start = ticksPerQuarter * 64
        engine.load(project: project, bundleURL: bundle)
        spin(0.4)
        XCTAssertEqual(engine.meter(for: track.id).peakLeft, 0, accuracy: 1e-4)
        XCTAssertTrue(engine.transport.isPlaying)
        engine.stop()
    }

    func testLoadDiffUpdatesInPlace() {
        let engine = LiveAudioEngine()
        var track = Fixture.sineTrack()
        track.effects = [EffectSlot(kind: .delay)]
        var project = Fixture.project([track])
        engine.load(project: project, bundleURL: nil)
        let strip = engine.graphForTesting.strips[track.id]
        let unit = strip?.effects.first?.node

        project.tracks[0].volume = 0.5
        project.tracks[0].pan = 0.3
        project.tracks[0].effects[0].parameters["mix"] = 0.9
        engine.load(project: project, bundleURL: nil)
        XCTAssertTrue(engine.graphForTesting.strips[track.id] === strip, "mix changes keep the strip")
        XCTAssertTrue(strip?.effects.first?.node === unit, "parameter changes keep the effect unit")
        XCTAssertEqual(strip?.fader.current.gain ?? 0, 0.5, accuracy: 1e-6)
        XCTAssertEqual(strip?.fader.current.pan ?? 0, 0.3, accuracy: 1e-6)
        XCTAssertEqual((unit as? AVAudioUnitDelay)?.wetDryMix ?? 0, 90, accuracy: 1e-4)

        project.tracks[0].effects.append(EffectSlot(kind: .reverb))
        engine.load(project: project, bundleURL: nil)
        XCTAssertEqual(strip?.effects.map(\.kind), [.delay, .reverb])

        project.tracks[0].isMuted = true
        engine.load(project: project, bundleURL: nil)
        XCTAssertEqual(strip?.fader.current.isMuted, true)
        XCTAssertEqual(strip?.fader.current.gains(at: 0).left, 0)

        project.tracks = []
        engine.load(project: project, bundleURL: nil)
        XCTAssertTrue(engine.graphForTesting.strips.isEmpty)
    }

    /// The v3 requirements are implemented by the engine, not the contract's temporary defaults.
    func testV3RequirementsDispatchToTheEngine() async throws {
        let engine = LiveAudioEngine()
        let track = Fixture.sineTrack(length: ticksPerQuarter)
        engine.load(project: Fixture.project([track]), bundleURL: nil)
        let contract: AudioEngineControlling = engine
        contract.setPunch(enabled: true, start: 960, end: 1_920)
        XCTAssertTrue(contract.transport.isPunchEnabled)
        XCTAssertEqual(contract.transport.punchEnd, 1_920)
        contract.controlChange(trackID: track.id, kind: .pitchBend, value: 0.5) // accepted without recording
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SoriDAWV3-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("mix.wav")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await contract.bounce(to: url, from: 0, to: ticksPerQuarter, format: .wav(bitDepth: 16), normalize: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "the default would have thrown")
        let stems = try await contract.bounceStems(to: folder, trackIDs: [track.id], from: 0, to: ticksPerQuarter, format: .caf)
        XCTAssertEqual(stems.count, 1, "the default would have thrown")
    }

    func testRecordingWithoutArmedTrackThrows() {
        let engine = LiveAudioEngine()
        engine.load(project: Fixture.project([Fixture.sineTrack()]), bundleURL: nil)
        XCTAssertThrowsError(try engine.startRecording()) {
            guard case EngineError.noArmedTrack = $0 else { return XCTFail("\($0)") }
        }
    }

    func testInstrumentRecordingCapturesNotes() throws {
        let engine = LiveAudioEngine()
        var track = Track(name: "Keys", kind: .instrument)
        track.isRecordArmed = true
        engine.load(project: Fixture.project([track]), bundleURL: nil)
        engine.seek(to: 960)
        try engine.startRecording()
        XCTAssertTrue(engine.transport.isRecording)
        XCTAssertTrue(engine.transport.isPlaying)
        engine.noteOn(trackID: track.id, pitch: 64, velocity: 100)
        spin(0.1)
        engine.noteOff(trackID: track.id, pitch: 64)
        engine.noteOn(trackID: track.id, pitch: 67, velocity: 80) // still held at stop
        let regions = engine.stopRecording()
        XCTAssertFalse(engine.transport.isRecording)
        XCTAssertFalse(engine.transport.isPlaying)
        let region = try XCTUnwrap(regions[track.id])
        XCTAssertEqual(region.start, 960)
        guard case let .midi(notes) = region.content else { return XCTFail("expected MIDI") }
        XCTAssertEqual(notes.map(\.pitch), [64, 67])
        XCTAssertTrue(notes.allSatisfy { $0.start >= 0 && $0.length >= 1 })
    }

    func testPunchRecordingKeepsOnlyThePunchRangeAndControllers() throws {
        let engine = LiveAudioEngine()
        var track = Track(name: "Keys", kind: .instrument)
        track.isRecordArmed = true
        engine.load(project: Fixture.project([track], tempo: 240), bundleURL: nil) // 1 beat = 0.25 s
        try requireRendering(engine)
        engine.setPunch(enabled: true, start: ticksPerQuarter * 8, end: ticksPerQuarter * 4)
        XCTAssertTrue(engine.transport.isPunchEnabled)
        XCTAssertEqual(engine.transport.punchStart, ticksPerQuarter * 4, "start/end are ordered")
        XCTAssertEqual(engine.transport.punchEnd, ticksPerQuarter * 8)
        try engine.startRecording()
        spin(0.3)
        engine.noteOn(trackID: track.id, pitch: 60, velocity: 100) // before punch-in (1 s)
        spin(0.1)
        engine.noteOff(trackID: track.id, pitch: 60)
        spin(1.0)
        engine.noteOn(trackID: track.id, pitch: 64, velocity: 100) // inside
        engine.controlChange(trackID: track.id, kind: .controlChange(64), value: 1)
        spin(0.1)
        engine.noteOff(trackID: track.id, pitch: 64)
        spin(0.8)
        let region = try XCTUnwrap(engine.stopRecording()[track.id])
        XCTAssertEqual(region.start, ticksPerQuarter * 4)
        XCTAssertEqual(region.length, ticksPerQuarter * 4)
        guard case let .midi(notes) = region.content else { return XCTFail("expected MIDI") }
        XCTAssertEqual(notes.map(\.pitch), [64])
        XCTAssertEqual(region.midiControllers.map(\.kind), [.controlChange(64)])
    }

    func testCycleRecordingStacksTakes() throws {
        let engine = LiveAudioEngine()
        var track = Track(name: "Keys", kind: .instrument)
        track.isRecordArmed = true
        engine.load(project: Fixture.project([track], tempo: 240), bundleURL: nil)
        try requireRendering(engine)
        engine.setCycle(enabled: true, start: 0, end: ticksPerQuarter * 4) // 1 s
        try engine.startRecording()
        for pitch in UInt8(60)..<UInt8(70) {
            spin(0.25)
            engine.noteOn(trackID: track.id, pitch: pitch, velocity: 100)
            spin(0.05)
            engine.noteOff(trackID: track.id, pitch: pitch)
        }
        let region = try XCTUnwrap(engine.stopRecording()[track.id])
        XCTAssertEqual(region.start, 0)
        XCTAssertEqual(region.length, ticksPerQuarter * 4)
        XCTAssertGreaterThanOrEqual(region.takes.count, 3, "one take per pass")
        XCTAssertEqual(region.content, region.takes.last?.content)
        let pitches = region.takes.flatMap { take -> [UInt8] in
            guard case let .midi(notes) = take.content else { return [] }
            return notes.map(\.pitch)
        }
        XCTAssertEqual(pitches.sorted(), pitches, "passes are in order")
        XCTAssertEqual(Set(pitches).count, pitches.count)
    }

    /// Needs a microphone and permission: run with SORIDAW_HARDWARE_TESTS=1.
    func testAudioRecordingWritesWAVIntoBundle() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORIDAW_HARDWARE_TESTS"] == "1",
                          "Set SORIDAW_HARDWARE_TESTS=1 to run hardware input tests")
        let bundle = try Fixture.makeBundle()
        defer { try? FileManager.default.removeItem(at: bundle) }
        let engine = LiveAudioEngine()
        var track = Track(name: "Mic", kind: .audio)
        track.isRecordArmed = true
        engine.load(project: Fixture.project([track]), bundleURL: bundle)
        try engine.startRecording()
        spin(1)
        let region = try XCTUnwrap(engine.stopRecording()[track.id])
        guard case let .audio(file, _) = region.content else { return XCTFail("expected audio") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: bundle.appendingPathComponent("audio/\(file)").path))
        XCTAssertGreaterThan(region.length, 0)
    }
}
