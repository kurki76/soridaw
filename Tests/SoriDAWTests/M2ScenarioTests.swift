import AVFoundation
import DAWAudio
import DAWCore
import XCTest

/// Lead-owned end-to-end check of the M2 completion scenario (docs/ROADMAP.md), minus live
/// hardware input (covered by DAWAudioTests with SORIDAW_HARDWARE_TESTS=1):
/// input settings + count-in → imported take → fades → distortion → marker → peaks →
/// save → reopen → identical bounce.
@MainActor
final class M2ScenarioTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("M2Scenario-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testRecordEditSaveReopenBouncesIdentically() async throws {
        let take = try writeSine(seconds: 2, frequency: 220, to: folder.appendingPathComponent("Guitar.wav"))

        let store = ProjectStore()
        let trackID = store.addTrack(kind: .audio)
        store.setTrackInput(id: trackID, TrackInput(firstChannel: 1, isStereo: false))
        store.setInputMonitoring(id: trackID, true)
        store.setCountIn(bars: 1)

        let regionID = try store.importAudio(from: take, toTrack: trackID, at: 0)
        store.setRegionFades(id: regionID, fadeIn: 0.1, fadeOut: 0.3)
        try await assertFadeIn(store: store, regionID: regionID)
        store.updateTrack(id: trackID, actionName: "Add Distortion") {
            $0.effects.append(EffectSlot(kind: .distortion,
                                         parameters: ["drive": 0.6, "tone": 0.5, "mix": 1, "output": 0.8]))
        }
        store.addMarker(name: "Verse", at: ticksPerQuarter * 4)

        let track = try XCTUnwrap(store.project.tracks.first)
        XCTAssertEqual(track.input, TrackInput(firstChannel: 1, isStereo: false))
        XCTAssertTrue(track.isInputMonitored)
        XCTAssertEqual(store.project.countInBars, 1)
        let region = try XCTUnwrap(track.regions.first)
        XCTAssertEqual(region.fadeInSeconds, 0.1, accuracy: 1e-9)
        XCTAssertEqual(region.fadeOutSeconds, 0.3, accuracy: 1e-9)
        let end = region.start + region.length

        let engine = LiveAudioEngine()
        engine.load(project: store.project, bundleURL: store.workingBundleURL)
        guard case let .audio(file, _) = region.content else { return XCTFail("not audio") }
        let peaks = await engine.waveformPeaks(file: file)
        XCTAssertNotNil(peaks, "waveform peaks for the imported take")
        XCTAssertEqual(peaks?.durationSeconds ?? 0, 2, accuracy: 0.05)

        let before = folder.appendingPathComponent("before.wav")
        try await engine.bounce(to: before, from: 0, to: end)

        let bundle = folder.appendingPathComponent("Song.soridaw")
        try store.save(to: bundle)
        let reopened = try ProjectStore.open(bundle)
        XCTAssertEqual(reopened.project, store.project)
        XCTAssertEqual(reopened.project.markers.map(\.name), ["Verse"])

        let engine2 = LiveAudioEngine()
        engine2.load(project: reopened.project, bundleURL: reopened.bundleURL)
        let after = folder.appendingPathComponent("after.wav")
        try await engine2.bounce(to: after, from: 0, to: end)

        let a = try samples(of: before)
        let b = try samples(of: after)
        XCTAssertEqual(a.count, b.count)
        XCTAssertGreaterThan(a.map(abs).max() ?? 0, 0.05, "bounce is not silent")
        let maxDiff = zip(a, b).map { abs($0 - $1) }.max() ?? 0
        XCTAssertLessThan(maxDiff, 1e-4, "reopened project renders the same audio")
    }

    /// Dry bounce (before distortion, which would squash the fade's level difference):
    /// the first 10 ms of a 100 ms fade-in are much quieter than the middle of the take.
    private func assertFadeIn(store: ProjectStore, regionID: UUID) async throws {
        let region = try XCTUnwrap(store.project.tracks.first?.regions.first { $0.id == regionID })
        let engine = LiveAudioEngine()
        engine.load(project: store.project, bundleURL: store.workingBundleURL)
        let url = folder.appendingPathComponent("dry.wav")
        try await engine.bounce(to: url, from: 0, to: region.start + region.length)
        let dry = try samples(of: url)
        let tenMs = 480
        let headPeak = dry.prefix(tenMs).map(abs).max() ?? 0
        let midPeak = dry[dry.count / 2 ..< dry.count / 2 + tenMs].map(abs).max() ?? 0
        XCTAssertGreaterThan(midPeak, 0.05)
        XCTAssertLessThan(headPeak, midPeak * 0.15, "fade-in attenuates the start")
    }

    // MARK: helpers

    private func writeSine(seconds: Double, frequency: Double, to url: URL) throws -> URL {
        let rate = 48_000.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let frames = AVAudioFrameCount(seconds * rate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try XCTUnwrap(buffer.floatChannelData)[0]
        for i in 0..<Int(frames) { data[i] = Float(0.5 * sin(2 * .pi * frequency * Double(i) / rate)) }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    /// First channel of a rendered file as floats.
    private func samples(of url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let data = try XCTUnwrap(buffer.floatChannelData)[0]
        return Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
    }
}
