import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

final class CountInRenderTests: XCTestCase {
    /// Renders `frames` samples with a playing plan whose anchor sits after a count-in.
    private func renderCountIn(bars: Int, frames: Int, metronome: Bool = false,
                               timeSignature: TimeSignature = TimeSignature()) throws -> [Float] {
        var project = Fixture.project([])
        project.timeSignature = timeSignature
        let renderer = try OfflineRenderer(project: project, bundleURL: nil)
        let countIn = renderer.graph.countInFrames(bars: bars)
        var settings = TransportSettings()
        settings.isMetronomeOn = metronome
        let anchor = Int64(renderer.engine.manualRenderingSampleTime) + countIn
        renderer.graph.startTransport(atTick: 0, anchor: anchor, settings: settings, horizon: Int64(frames), countInFrames: countIn)
        let output = AVAudioPCMBuffer(pcmFormat: renderer.engine.manualRenderingFormat, frameCapacity: AVAudioFrameCount(frames))!
        let block = AVAudioPCMBuffer(pcmFormat: renderer.engine.manualRenderingFormat, frameCapacity: OfflineRenderer.maximumFrameCount)!
        while output.frameLength < output.frameCapacity {
            let count = min(OfflineRenderer.maximumFrameCount, output.frameCapacity - output.frameLength)
            XCTAssertEqual(try renderer.engine.renderOffline(count, to: block), .success)
            output.floatChannelData![0].advanced(by: Int(output.frameLength)).update(from: block.floatChannelData![0], count: Int(block.frameLength))
            output.frameLength += block.frameLength
        }
        return output.samples()
    }

    func testCountInClicksWholeBarsBeforeTheAnchor() throws {
        // 1 bar of 4/4 at 120 BPM = 4 clicks, 24 000 samples apart, then silence (metronome off).
        let q = Fixture.samplesPerQuarter
        let samples = try renderCountIn(bars: 1, frames: q * 6)
        var peaks: [Float] = []
        for beat in 0..<4 {
            XCTAssertGreaterThan(Analysis.peak(samples[beat * q..<beat * q + 3]), 0, "count-in click \(beat)")
            XCTAssertEqual(Analysis.peak(samples[beat * q + 2_000..<(beat + 1) * q]), 0)
            peaks.append(Analysis.peak(samples[beat * q..<beat * q + 1_000]))
        }
        XCTAssertGreaterThan(peaks[0], peaks[1] * 1.3, "first count-in beat is accented")
        XCTAssertEqual(Analysis.peak(samples[4 * q..<6 * q]), 0, "no clicks once recording starts with the metronome off")
    }

    func testCountInLengthFollowsTimeSignature() throws {
        var project = Fixture.project([])
        project.timeSignature = TimeSignature(numerator: 3, denominator: 4)
        let renderer = try OfflineRenderer(project: project, bundleURL: nil)
        XCTAssertEqual(renderer.graph.countInFrames(bars: 2), Int64(6 * Fixture.samplesPerQuarter))
        XCTAssertEqual(renderer.graph.countInFrames(bars: 0), 0)
    }

    func testMetronomeContinuesAfterCountIn() throws {
        let q = Fixture.samplesPerQuarter
        let samples = try renderCountIn(bars: 1, frames: q * 6, metronome: true)
        XCTAssertGreaterThan(Analysis.peak(samples[4 * q..<4 * q + 3]), 0, "playback beat 1 clicks at the anchor")
        XCTAssertGreaterThan(Analysis.peak(samples[5 * q..<5 * q + 3]), 0)
    }

    func testPlanWithoutCountIn() {
        let plan = TransportPlan(isPlaying: true, anchor: 1_000)
        XCTAssertFalse(plan.hasCountIn)
        XCTAssertEqual(plan.countInStart, 1_000)
        let counted = TransportPlan(isPlaying: true, anchor: 1_000, countInStart: 200)
        XCTAssertTrue(counted.hasCountIn)
        XCTAssertEqual(counted.with(isMetronomeOn: true).countInStart, 200, "metronome toggles keep the count-in")
        XCTAssertEqual(counted.timeline(atEngineTime: 500), 0, "position stays at the start during the count-in")
    }

    func testAudioRegionExcludesCountIn() throws {
        // Capture began 2 s (the count-in) before the record start and ran 3 s.
        let tempo = TempoMap(sampleRate: 48_000, tempoBPM: 120)
        let recordStart = tempo.samples(at: 960 * 4)
        let region = try XCTUnwrap(RecordingMath.audioRegion(
            name: "T", storedName: "t.wav", frames: 144_000, fileSampleRate: 48_000,
            inputStart: recordStart - 96_000, recordStart: recordStart, tempo: tempo))
        XCTAssertEqual(region.start, 960 * 4)
        XCTAssertEqual(region.length, 960 * 2, "only the 1 s after the count-in")
        guard case let .audio(_, offset) = region.content else { return XCTFail("expected audio") }
        XCTAssertEqual(offset, 2, accuracy: 1e-9)
    }
}

@MainActor
final class CountInLiveTests: XCTestCase {
    private func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func testRecordingWithCountInReportsCountingInAndKeepsStart() throws {
        let engine = LiveAudioEngine()
        var track = Track(name: "Keys", kind: .instrument)
        track.isRecordArmed = true
        var project = Fixture.project([track], tempo: 240) // 1 bar of 4/4 = 1 s
        project.countInBars = 1
        engine.load(project: project, bundleURL: nil)
        engine.seek(to: 960)
        try engine.startRecording()
        XCTAssertTrue(engine.transport.isRecording)
        XCTAssertTrue(engine.transport.isCountingIn)
        spin(0.3)
        XCTAssertEqual(engine.transport.position, 960, "position holds during the count-in")
        let rendering = engine.graphForTesting.clock.renderedUpTo.load() >= 0
        engine.noteOn(trackID: track.id, pitch: 60, velocity: 100)
        if rendering {
            spin(1.1)
            XCTAssertFalse(engine.transport.isCountingIn)
            XCTAssertGreaterThan(engine.transport.position, 960)
        }
        engine.noteOff(trackID: track.id, pitch: 60)
        let region = try XCTUnwrap(engine.stopRecording()[track.id])
        XCTAssertEqual(region.start, 960, "count-in is not part of the region")
        XCTAssertFalse(engine.transport.isCountingIn)
    }
}
