import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

final class TransportLogicTests: XCTestCase {
    func testTempoMapConversions() {
        let tempo = TempoMap(sampleRate: 48_000, tempoBPM: 120)
        XCTAssertEqual(tempo.samples(at: ticksPerQuarter), 24_000)
        XCTAssertEqual(tempo.tick(atSample: 24_000), ticksPerQuarter)
        XCTAssertEqual(tempo.samplesPerBeat, 24_000)
        let sixEight = TempoMap(sampleRate: 48_000, tempoBPM: 120, timeSignature: TimeSignature(numerator: 6, denominator: 8))
        XCTAssertEqual(sixEight.samplesPerBeat, 12_000)
        XCTAssertEqual(sixEight.beatsPerBar, 6)
    }

    func testTimelineWrapsInsideCycle() {
        let plan = TransportPlan(isPlaying: true, anchor: 1_000, startPosition: 50, cycleEnabled: true, cycleStart: 100, cycleEnd: 200)
        XCTAssertEqual(plan.timeline(atElapsed: 0), 50)
        XCTAssertEqual(plan.timeline(atElapsed: 149), 199)
        XCTAssertEqual(plan.timeline(atElapsed: 150), 100)
        XCTAssertEqual(plan.timeline(atElapsed: 250), 100)
        XCTAssertTrue(plan.isLoopPoint(elapsed: 150))
        XCTAssertTrue(plan.isLoopPoint(elapsed: 250))
        XCTAssertFalse(plan.isLoopPoint(elapsed: 151))
        XCTAssertEqual(plan.timeline(atEngineTime: 900), 50, "pre-roll holds the start position")
    }

    func testCycleIgnoredWhenStartingPastItsEnd() {
        let plan = TransportPlan(isPlaying: true, startPosition: 300, cycleEnabled: true, cycleStart: 100, cycleEnd: 200)
        XCTAssertFalse(plan.isCycleActive)
        XCTAssertEqual(plan.timeline(atElapsed: 1_000), 1_300)
    }

    func testChunksSplitAtAnchorAndLoop() {
        let plan = TransportPlan(isPlaying: true, anchor: 10, startPosition: 180, cycleEnabled: true, cycleStart: 100, cycleEnd: 200)
        let chunks = Array(PlaybackChunks(plan: plan, blockStart: 0, frameCount: 64))
        XCTAssertEqual(chunks, [
            PlaybackChunk(frameOffset: 10, frameCount: 20, timelineStart: 180, startsPlayback: true, startsAtLoop: false),
            PlaybackChunk(frameOffset: 30, frameCount: 34, timelineStart: 100, startsPlayback: false, startsAtLoop: true),
        ])
        XCTAssertTrue(Array(PlaybackChunks(plan: TransportPlan(), blockStart: 0, frameCount: 64)).isEmpty)
    }

    func testNoteSequenceSortsAndClipsToRegion() {
        var track = Track(name: "S", kind: .instrument)
        track.regions = [
            Region(name: "A", start: 960, length: 960, content: .midi(notes: [
                MIDINote(pitch: 60, start: 480, length: 960),   // clipped at region end
                MIDINote(pitch: 62, start: 0, length: 480),
                MIDINote(pitch: 64, start: 960, length: 10),    // starts at region end → dropped
            ])),
            Region(name: "Muted", start: 0, length: 960, content: .midi(notes: [MIDINote(pitch: 70, start: 0, length: 10)]), isMuted: true),
        ]
        let events = NoteSequenceBuilder.events(for: track, tempo: TempoMap(sampleRate: 48_000, tempoBPM: 120))
        XCTAssertEqual(events.map(\.time), [24_000, 36_000, 36_000, 48_000])
        XCTAssertEqual(events.map(\.isOn), [true, false, true, false], "note-off sorts before note-on at the same time")
        XCTAssertEqual(events.map(\.pitch), [62, 62, 60, 60])
    }

    func testSegmentPlannerLoopsAndRespectsHorizon() throws {
        let format = AVAudioFormatFactory.stereo
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_000)!
        buffer.frameLength = 1_000
        let clip = ScheduledClip(timelineStart: 0, timelineEnd: 1_000, fileOffset: 0, buffer: buffer)
        let plan = TransportPlan(isPlaying: true, startPosition: 50, cycleEnabled: true, cycleStart: 100, cycleEnd: 200)
        var planner = SegmentPlanner(clips: [clip], plan: plan, startElapsed: 0)
        let first = planner.segments(before: 300)
        XCTAssertEqual(first, [
            ClipSegment(clipIndex: 0, elapsedStart: 0, bufferFrame: 50, frameCount: 150),
            ClipSegment(clipIndex: 0, elapsedStart: 150, bufferFrame: 100, frameCount: 100),
            ClipSegment(clipIndex: 0, elapsedStart: 250, bufferFrame: 100, frameCount: 100),
        ])
        XCTAssertEqual(planner.segments(before: 351).map(\.elapsedStart), [350])
    }

    func testSegmentPlannerSkipsMaterialBeforePlayerStart() {
        let buffer = AVAudioPCMBuffer(pcmFormat: AVAudioFormatFactory.stereo, frameCapacity: 1_000)!
        buffer.frameLength = 1_000
        let clip = ScheduledClip(timelineStart: 100, timelineEnd: 600, fileOffset: 10, buffer: buffer)
        var planner = SegmentPlanner(clips: [clip], plan: TransportPlan(isPlaying: true), startElapsed: 300)
        XCTAssertEqual(planner.segments(before: .max), [ClipSegment(clipIndex: 0, elapsedStart: 300, bufferFrame: 210, frameCount: 300)])
        XCTAssertTrue(planner.isFinished)
    }

    func testSPSCQueueIsFIFOAndBounded() {
        let queue = SPSCQueue<LiveNote>(capacity: 2, placeholder: LiveNote(pitch: 0, velocity: 0, isOn: false))
        XCTAssertTrue(queue.push(LiveNote(pitch: 1, velocity: 1, isOn: true)))
        XCTAssertTrue(queue.push(LiveNote(pitch: 2, velocity: 1, isOn: true)))
        XCTAssertFalse(queue.push(LiveNote(pitch: 3, velocity: 1, isOn: true)))
        XCTAssertEqual(queue.pop()?.pitch, 1)
        XCTAssertEqual(queue.pop()?.pitch, 2)
        XCTAssertNil(queue.pop())
    }

    func testSnapshotBoxPublishesLatest() {
        let box = SnapshotBox(TransportPlan(generation: 1))
        box.publish(TransportPlan(generation: 2))
        XCTAssertEqual(box.withCurrent { $0.generation }, 2)
        XCTAssertEqual(box.value.generation, 2)
    }

    func testAtomicFloatPairRoundTrips() {
        let pair = AtomicFloatPair()
        pair.store(0.25, 1.5)
        XCTAssertEqual(pair.load().0, 0.25)
        XCTAssertEqual(pair.load().1, 1.5)
    }
}
