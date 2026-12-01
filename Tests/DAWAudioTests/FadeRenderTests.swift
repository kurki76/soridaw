import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

final class FadeRenderTests: XCTestCase {
    private var bundle: URL!

    override func setUpWithError() throws {
        bundle = try Fixture.makeBundle()
        try Fixture.writeWAV(named: "dc.wav", in: bundle, frames: 96_000) { _ in 0.5 }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: bundle)
    }

    /// One-second region (2 beats at 120 BPM) of constant 0.5 with the given fades.
    private func project(fadeIn: Double, fadeOut: Double, start: Tick = 0) -> Project {
        var region = Region(name: "R", start: start, length: ticksPerQuarter * 2, content: .audio(file: "dc.wav", offsetSeconds: 0))
        region.fadeInSeconds = fadeIn
        region.fadeOutSeconds = fadeOut
        var track = Track(name: "Audio", kind: .audio)
        track.regions = [region]
        return Fixture.project([track])
    }

    func testLinearFadeInAndOut() throws {
        let buffer = try Fixture.render(project(fadeIn: 0.25, fadeOut: 0.5), bundleURL: bundle, to: ticksPerQuarter * 3)
        let samples = buffer.samples()
        XCTAssertEqual(samples[0], 0, accuracy: 1e-6, "fade-in starts at zero")
        XCTAssertEqual(samples[6_000], 0.25, accuracy: 1e-3, "halfway through the 0.25 s fade-in")
        XCTAssertEqual(samples[12_000], 0.5, accuracy: 1e-6, "full level after the fade-in")
        XCTAssertEqual(samples[24_000], 0.5, accuracy: 1e-6, "fade-out begins at 0.5 s")
        XCTAssertEqual(samples[36_000], 0.25, accuracy: 1e-3, "halfway through the 0.5 s fade-out")
        XCTAssertEqual(samples[47_999], 0, accuracy: 1e-4, "fade-out reaches zero at the region end")
        XCTAssertEqual(samples[48_000], 0)
        XCTAssertEqual(buffer.samples(channel: 1)[6_000], samples[6_000], accuracy: 1e-6, "both channels fade")
    }

    func testFadesApplyWhenStartingInsideTheRegion() throws {
        // Start 0.125 s in: the fade-in is half way there.
        let samples = try Fixture.render(project(fadeIn: 0.25, fadeOut: 0), bundleURL: bundle,
                                         from: ticksPerQuarter / 4, to: ticksPerQuarter).samples()
        XCTAssertEqual(samples[0], 0.25, accuracy: 1e-3)
        XCTAssertEqual(samples[6_000], 0.5, accuracy: 1e-6)
    }

    func testNoFadesKeepsFullLevel() throws {
        let samples = try Fixture.render(project(fadeIn: 0, fadeOut: 0), bundleURL: bundle, to: ticksPerQuarter * 2).samples()
        XCTAssertEqual(samples[0], 0.5, accuracy: 1e-6)
        XCTAssertEqual(samples[47_999], 0.5, accuracy: 1e-6)
    }

    func testBounceAppliesFades() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fade-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try OfflineRenderer.bounce(project: project(fadeIn: 0.5, fadeOut: 0), bundleURL: bundle, to: url, from: 0, to: ticksPerQuarter * 2)
        let file = try AVAudioFile(forReading: url)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let samples = buffer.samples()
        XCTAssertEqual(samples[0], 0, accuracy: 1e-4)
        XCTAssertEqual(samples[12_000], 0.25, accuracy: 1e-3, "24-bit WAV keeps the ramp")
        XCTAssertEqual(samples[30_000], 0.5, accuracy: 1e-4)
    }

    func testFadeGainEnvelope() throws {
        let buffer = AVAudioPCMBuffer(pcmFormat: AVAudioFormatFactory.stereo, frameCapacity: 1)!
        let clip = ScheduledClip(timelineStart: 1_000, timelineEnd: 2_000, fileOffset: 0, buffer: buffer,
                                 fadeInFrames: 100, fadeOutFrames: 200, regionEnd: 2_000)
        XCTAssertEqual(clip.fadeGain(atTimeline: 1_000), 0)
        XCTAssertEqual(clip.fadeGain(atTimeline: 1_050), 0.5)
        XCTAssertEqual(clip.fadeGain(atTimeline: 1_500), 1)
        XCTAssertEqual(clip.fadeGain(atTimeline: 1_900), 0.5)
        XCTAssertEqual(clip.fadeGain(atTimeline: 2_000), 0)
    }
}
