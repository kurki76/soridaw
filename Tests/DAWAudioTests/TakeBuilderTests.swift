import XCTest
import DAWCore
@testable import DAWAudio

/// Punch, cycle takes and controller recording (pure take building).
final class TakeBuilderTests: XCTestCase {
    private let tempo = TempoMap(sampleRate: 48_000, tempoBPM: 120)
    private func at(_ tick: Tick, pass: Int = 0) -> RecordPosition { RecordPosition(pass: pass, tick: tick) }
    private func notes(_ content: RegionContent) -> [MIDINote] {
        if case let .midi(notes) = content { return notes }
        XCTFail("expected MIDI")
        return []
    }

    func testLinearTakeBuildsRelativeNotesAndControllers() throws {
        var take = MIDITake(trackID: UUID())
        take.noteOn(pitch: 60, velocity: 90, at: at(1_000))
        take.control(.controlChange(64), value: 1, at: at(1_100))
        take.noteOff(pitch: 60, at: at(1_480))
        take.noteOn(pitch: 64, velocity: 80, at: at(1_200))
        take.control(.pitchBend, value: -0.5, at: at(1_300))
        let window = RecordWindow(recordStart: 960, cycle: nil, punch: nil)
        let region = try XCTUnwrap(TakeBuilder.midiRegion(name: "S", take: take, window: window, stop: at(2_000)))
        XCTAssertEqual(region.start, 960)
        XCTAssertEqual(region.length, 1_040)
        XCTAssertTrue(region.takes.isEmpty, "linear recordings have no takes")
        let recorded = notes(region.content)
        XCTAssertEqual(recorded.map(\.pitch), [60, 64])
        XCTAssertEqual(recorded.map(\.start), [40, 240])
        XCTAssertEqual(recorded.map(\.length), [480, 800], "held note closes at the stop")
        XCTAssertEqual(recorded.first?.velocity, 90)
        XCTAssertEqual(region.midiControllers, [MIDIControlEvent(tick: 140, kind: .controlChange(64), value: 1),
                                                MIDIControlEvent(tick: 340, kind: .pitchBend, value: -0.5)])
    }

    func testPunchKeepsOnlyTheRange() throws {
        var take = MIDITake(trackID: UUID())
        take.noteOn(pitch: 60, velocity: 90, at: at(500))     // before punch-in: dropped
        take.noteOff(pitch: 60, at: at(1_200))
        take.noteOn(pitch: 62, velocity: 90, at: at(1_500))   // inside, cut at punch-out
        take.noteOff(pitch: 62, at: at(2_500))
        take.noteOn(pitch: 64, velocity: 90, at: at(2_100))   // after punch-out: dropped
        take.control(.controlChange(1), value: 0.5, at: at(2_200))
        let window = RecordWindow(recordStart: 0, cycle: nil, punch: (960, 1_920))
        XCTAssertEqual(window, RecordWindow(start: 960, end: 1_920, isCycle: false))
        let region = try XCTUnwrap(TakeBuilder.midiRegion(name: "S", take: take, window: window, stop: at(3_000)))
        XCTAssertEqual(region.start, 960)
        XCTAssertEqual(region.length, 960)
        XCTAssertEqual(notes(region.content).map(\.pitch), [62])
        XCTAssertEqual(notes(region.content).first?.start, 540)
        XCTAssertEqual(notes(region.content).first?.length, 420)
        XCTAssertTrue(region.midiControllers.isEmpty)
    }

    func testCycleRecordingMakesATakePerPass() throws {
        var take = MIDITake(trackID: UUID())
        for pass in 0..<3 {
            take.noteOn(pitch: UInt8(60 + pass), velocity: 100, at: at(1_000 + 100 * Tick(pass), pass: pass))
            take.noteOff(pitch: UInt8(60 + pass), at: at(1_400, pass: pass))
        }
        // Held across the wrap from pass 2 into pass 3: closed at the cycle end; nothing else in pass 3.
        take.noteOn(pitch: 72, velocity: 100, at: at(1_800, pass: 2))
        take.noteOff(pitch: 72, at: at(980, pass: 3))
        let window = RecordWindow(recordStart: 960, cycle: (960, 1_920), punch: nil)
        let region = try XCTUnwrap(TakeBuilder.midiRegion(name: "S", take: take, window: window, stop: at(1_000, pass: 3)))
        XCTAssertEqual(region.start, 960)
        XCTAssertEqual(region.length, 960)
        XCTAssertEqual(region.takes.map(\.name), ["Take 1", "Take 2", "Take 3"])
        XCTAssertEqual(region.takes.map { notes($0.content).map(\.pitch) }, [[60], [61], [62, 72]])
        XCTAssertEqual(notes(region.takes[2].content).last?.length, 120, "held note ends at the cycle end")
        XCTAssertEqual(region.content, region.takes[2].content, "the last take plays")
        XCTAssertTrue(region.compSegments.isEmpty)
    }

    func testCycleAudioTakesShareTheFile() throws {
        // Cycle beats 1–3 (24 000…72 000), recording started at beat 1 with 0.1 s of pre-roll in the file.
        let plan = TransportPlan(isPlaying: true, startPosition: 24_000, cycleEnabled: true, cycleStart: 24_000, cycleEnd: 72_000)
        let window = RecordWindow(recordStart: 960, cycle: (960, 2_880), punch: nil)
        let inputStart: Int64 = 24_000 - 4_800
        // Three full passes plus 0.25 beat of a fourth (dropped: shorter than a beat).
        let recorded = 4_800 + 3 * 48_000 + 6_000
        let region = try XCTUnwrap(TakeBuilder.cycleAudioRegion(
            name: "Vox", storedName: "take.wav", window: window, inputStart: inputStart, recordedSamples: Int64(recorded),
            plan: plan, tempo: tempo, minimumSamples: 24_000))
        XCTAssertEqual(region.start, 960)
        XCTAssertEqual(region.length, 1_920)
        let offsets = region.takes.map { take -> Double in
            guard case let .audio(file, offset) = take.content else { return -1 }
            XCTAssertEqual(file, "take.wav")
            return offset
        }
        XCTAssertEqual(offsets.count, 3)
        for (index, offset) in offsets.enumerated() { XCTAssertEqual(offset, 0.1 + Double(index), accuracy: 1e-9) }
        XCTAssertEqual(region.content, region.takes.last?.content)
    }

    func testCycleAudioSkipsAPassThatStartedMidCycle() throws {
        let plan = TransportPlan(isPlaying: true, startPosition: 48_000, cycleEnabled: true, cycleStart: 24_000, cycleEnd: 72_000)
        let window = RecordWindow(recordStart: 1_920, cycle: (960, 2_880), punch: nil)
        let region = try XCTUnwrap(TakeBuilder.cycleAudioRegion(
            name: "Vox", storedName: "t.wav", window: window, inputStart: 48_000, recordedSamples: 24_000 + 48_000,
            plan: plan, tempo: tempo, minimumSamples: 24_000))
        XCTAssertEqual(region.takes.count, 1, "only the full pass after the wrap")
        guard case let .audio(_, offset) = region.content else { return XCTFail() }
        XCTAssertEqual(offset, 0.5, accuracy: 1e-9)
    }

    func testPunchedAudioRegionStopsAtPunchOut() throws {
        let region = try XCTUnwrap(RecordingMath.audioRegion(
            name: "Vox", storedName: "t.wav", frames: 48_000 * 4, fileSampleRate: 48_000,
            inputStart: 0, recordStart: 48_000, recordEnd: 96_000, tempo: tempo))
        XCTAssertEqual(region.start, ticksPerQuarter * 2)
        XCTAssertEqual(region.length, ticksPerQuarter * 2)
        guard case let .audio(_, offset) = region.content else { return XCTFail() }
        XCTAssertEqual(offset, 1, accuracy: 1e-9)
    }

    func testPassIndexFollowsTheCycle() {
        let plan = TransportPlan(isPlaying: true, startPosition: 50, cycleEnabled: true, cycleStart: 100, cycleEnd: 200)
        XCTAssertEqual(plan.pass(atElapsed: 0), 0)
        XCTAssertEqual(plan.pass(atElapsed: 149), 0)
        XCTAssertEqual(plan.pass(atElapsed: 150), 1)
        XCTAssertEqual(plan.pass(atElapsed: 250), 2)
        XCTAssertEqual(TransportPlan(isPlaying: true).pass(atElapsed: 1_000_000), 0)
    }
}
