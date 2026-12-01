import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

/// Regressions for issues found in review.
final class RegressionTests: XCTestCase {
    func testLongClipsAreScheduledInBoundedSegments() {
        let buffer = AVAudioPCMBuffer(pcmFormat: AVAudioFormatFactory.stereo, frameCapacity: 1_000)!
        buffer.frameLength = 1_000
        let clip = ScheduledClip(timelineStart: 0, timelineEnd: 1_000, fileOffset: 0, buffer: buffer)
        var planner = SegmentPlanner(clips: [clip], plan: TransportPlan(isPlaying: true), startElapsed: 0, maximumSegmentFrames: 300)
        let first = planner.segments(before: 500)
        XCTAssertEqual(first.map(\.elapsedStart), [0, 300], "only segments starting before the horizon")
        XCTAssertEqual(first.map(\.frameCount), [300, 300])
        let rest = planner.segments(before: .max)
        XCTAssertEqual(rest.map(\.bufferFrame), [600, 900])
        XCTAssertEqual(rest.map(\.frameCount), [300, 100])
        XCTAssertTrue(planner.isFinished)
    }

    func testEditingProgramMidPlayReleasesRemovedNote() throws {
        var track = Fixture.sineTrack(length: ticksPerQuarter * 8)
        var project = Fixture.project([track])
        let renderer = try OfflineRenderer(project: project, bundleURL: nil)
        renderer.graph.startTransport(atTick: 0, anchor: Int64(renderer.engine.manualRenderingSampleTime),
                                      settings: TransportSettings(), horizon: 480_000)
        let block = AVAudioPCMBuffer(pcmFormat: renderer.engine.manualRenderingFormat, frameCapacity: 4_096)!
        _ = try renderer.engine.renderOffline(4_096, to: block)
        XCTAssertGreaterThan(Analysis.peak(block.samples()[...]), 0.1, "note sounding")

        track.regions = []
        project.tracks = [track]
        renderer.graph.apply(project: project, bundleURL: nil)
        for _ in 0..<3 { _ = try renderer.engine.renderOffline(4_096, to: block) }
        XCTAssertLessThan(Analysis.peak(block.samples()[...]), 1e-4, "deleted note no longer hangs")
    }

    func testEditingProgramKeepsNotesThatStillExist() throws {
        let track = Fixture.sineTrack(length: ticksPerQuarter * 8)
        var project = Fixture.project([track])
        let renderer = try OfflineRenderer(project: project, bundleURL: nil)
        renderer.graph.startTransport(atTick: 0, anchor: Int64(renderer.engine.manualRenderingSampleTime),
                                      settings: TransportSettings(), horizon: 480_000)
        let block = AVAudioPCMBuffer(pcmFormat: renderer.engine.manualRenderingFormat, frameCapacity: 4_096)!
        _ = try renderer.engine.renderOffline(4_096, to: block)
        project.tracks[0].synth?.cutoff = 15_000 // patch-only edit
        renderer.graph.apply(project: project, bundleURL: nil)
        for _ in 0..<3 { _ = try renderer.engine.renderOffline(4_096, to: block) }
        XCTAssertGreaterThan(Analysis.peak(block.samples()[...]), 0.1, "held note is re-chased")
    }

    func testFileCacheDropsUnreferencedFiles() throws {
        let bundle = try Fixture.makeBundle()
        defer { try? FileManager.default.removeItem(at: bundle) }
        try Fixture.writeWAV(named: "a.wav", in: bundle, frames: 100) { _ in 0.1 }
        var track = Track(name: "A", kind: .audio)
        track.regions = [Region(name: "A", start: 0, length: 960, content: .audio(file: "a.wav", offsetSeconds: 0))]
        var project = Fixture.project([track])
        let renderer = try OfflineRenderer(project: project, bundleURL: bundle)
        XCTAssertEqual(renderer.graph.fileCache.cachedFileCount, 1)
        project.tracks[0].regions = []
        renderer.graph.apply(project: project, bundleURL: bundle)
        XCTAssertEqual(renderer.graph.fileCache.cachedFileCount, 0)
    }

    @MainActor
    func testSeekWhileRecordingEndsTakeAtOriginalPosition() throws {
        let engine = LiveAudioEngine()
        var track = Track(name: "Keys", kind: .instrument)
        track.isRecordArmed = true
        engine.load(project: Fixture.project([track]), bundleURL: nil)
        engine.seek(to: 960)
        try engine.startRecording()
        engine.noteOn(trackID: track.id, pitch: 60, velocity: 100)
        engine.seek(to: 960 * 32)
        XCTAssertFalse(engine.transport.isRecording)
        engine.noteOff(trackID: track.id, pitch: 60)
        let region = try XCTUnwrap(engine.stopRecording()[track.id])
        XCTAssertEqual(region.start, 960)
    }
}
