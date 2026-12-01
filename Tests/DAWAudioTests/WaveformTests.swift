import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

final class WaveformTests: XCTestCase {
    private var bundle: URL!

    override func setUpWithError() throws { bundle = try Fixture.makeBundle() }
    override func tearDown() { try? FileManager.default.removeItem(at: bundle) }

    private func writeStereo(named name: String, frames: Int, left: (Int) -> Float, right: (Int) -> Float) throws {
        let url = bundle.appendingPathComponent("audio").appendingPathComponent(name)
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for frame in 0..<frames {
            buffer.floatChannelData![0][frame] = left(frame)
            buffer.floatChannelData![1][frame] = right(frame)
        }
        try file.write(from: buffer)
    }

    func testPeaksAreMonoSummedMinMaxPerBucket() throws {
        // Left: +0.8 in the first bucket, -0.4 after. Right: 0 → mono = average.
        try writeStereo(named: "s.wav", frames: 256 * 3 + 10, left: { $0 < 256 ? 0.8 : -0.4 }, right: { _ in 0 })
        let url = bundle.appendingPathComponent("audio/s.wav")
        let peaks = try XCTUnwrap(WaveformCache.compute(url: url))
        XCTAssertEqual(peaks.framesPerBucket, 256)
        XCTAssertEqual(peaks.sampleRate, 44_100)
        XCTAssertEqual(peaks.maximum.count, 4, "partial last bucket included")
        XCTAssertEqual(peaks.minimum.count, 4)
        XCTAssertEqual(peaks.maximum[0], 0.4, accuracy: 1e-6)
        XCTAssertEqual(peaks.minimum[1], -0.2, accuracy: 1e-6)
        XCTAssertEqual(peaks.maximum[3], -0.2, accuracy: 1e-6)
    }

    @MainActor
    func testEngineResolvesRegionPathsAndCaches() async throws {
        try Fixture.writeWAV(named: "ramp.wav", in: bundle, frames: 48_000) { Float($0 % 100) / 100 - 0.5 }
        let engine = LiveAudioEngine()
        engine.load(project: Fixture.project([]), bundleURL: bundle)
        let result = await engine.waveformPeaks(file: "ramp.wav")
        let peaks = try XCTUnwrap(result)
        XCTAssertEqual(peaks.minimum.count, (48_000 + 255) / 256)
        XCTAssertEqual(peaks.durationSeconds, 1, accuracy: 0.01)
        XCTAssertEqual(peaks.minimum[0], -0.5, accuracy: 1e-6)
        XCTAssertEqual(peaks.maximum[0], 0.49, accuracy: 1e-6)
        let again = await engine.waveformPeaks(file: "ramp.wav")
        XCTAssertEqual(again, peaks)
        let missing = await engine.waveformPeaks(file: "nope.wav")
        XCTAssertNil(missing)
    }

    func testCacheInvalidatesWhenFileChanges() async throws {
        let url = bundle.appendingPathComponent("audio/c.wav")
        try Fixture.writeWAV(named: "c.wav", in: bundle, frames: 512) { _ in 0.25 }
        let cache = WaveformCache()
        let first = await cache.peaks(for: url)
        XCTAssertEqual(first?.maximum.first ?? 0, 0.25, accuracy: 1e-6)
        try Fixture.writeWAV(named: "c.wav", in: bundle, frames: 512) { _ in 0.75 }
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: url.path)
        let second = await cache.peaks(for: url)
        XCTAssertEqual(second?.maximum.first ?? 0, 0.75, accuracy: 1e-6)
        let count = await cache.cachedCount
        XCTAssertEqual(count, 1, "older version dropped")
    }

    @MainActor
    func testAudioFileDuration() throws {
        try Fixture.writeWAV(named: "d.wav", in: bundle, frames: 24_000, sampleRate: 48_000) { _ in 0 }
        let engine = LiveAudioEngine()
        XCTAssertEqual(try engine.audioFileDuration(at: bundle.appendingPathComponent("audio/d.wav")), 0.5, accuracy: 1e-9)
        XCTAssertThrowsError(try engine.audioFileDuration(at: bundle.appendingPathComponent("audio/none.wav"))) {
            guard case EngineError.audioFileUnreadable = $0 else { return XCTFail("\($0)") }
        }
    }
}
