import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

/// Export formats, normalisation and stems.
final class ExportTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SoriDAWExport-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func read(_ url: URL) throws -> (file: AVAudioFile, samples: [Float]) {
        let file = try AVAudioFile(forReading: url)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        return (file, buffer.samples())
    }

    private let project = Fixture.project([Fixture.sineTrack(pitch: 69, length: ticksPerQuarter * 2)])

    func testPCMFormats() throws {
        let cases: [(ExportFormat, AudioFormatID, Int, Bool, AudioFileTypeID)] = [
            (.wav(bitDepth: 16), kAudioFormatLinearPCM, 16, false, kAudioFileWAVEType),
            (.wav(bitDepth: 24), kAudioFormatLinearPCM, 24, false, kAudioFileWAVEType),
            (.wav(bitDepth: 32), kAudioFormatLinearPCM, 32, true, kAudioFileWAVEType),
            (.aiff(bitDepth: 16), kAudioFormatLinearPCM, 16, false, kAudioFileAIFFType),
            (.aiff(bitDepth: 24), kAudioFormatLinearPCM, 24, false, kAudioFileAIFFType),
            (.caf, kAudioFormatLinearPCM, 32, true, kAudioFileCAFType),
        ]
        for (format, id, bits, isFloat, type) in cases {
            let url = folder.appendingPathComponent("mix.\(format.fileExtension)")
            try Exporter.bounce(project: project, bundleURL: nil, to: url, from: 0, to: ticksPerQuarter * 2,
                                format: format, normalize: false)
            let (file, samples) = try read(url)
            let description = file.fileFormat.streamDescription.pointee
            XCTAssertEqual(description.mFormatID, id, "\(format)")
            XCTAssertEqual(Int(description.mBitsPerChannel), bits, "\(format)")
            XCTAssertEqual(description.mFormatFlags & kAudioFormatFlagIsFloat != 0, isFloat, "\(format)")
            XCTAssertEqual(file.length, 48_000, "\(format): exact length")
            XCTAssertEqual(Analysis.peak(samples[...]), 0.25, accuracy: 1e-3, "\(format): content")
            XCTAssertEqual(try fileType(url), type, "\(format)")
        }
    }

    func testAACExport() throws {
        let url = folder.appendingPathComponent("mix.m4a")
        try Exporter.bounce(project: project, bundleURL: nil, to: url, from: 0, to: ticksPerQuarter * 2,
                            format: .m4a(kilobitsPerSecond: 256), normalize: false)
        let (file, samples) = try read(url)
        XCTAssertEqual(file.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatMPEG4AAC)
        XCTAssertEqual(Double(file.length), 48_000, accuracy: 2_048, "AAC adds priming/padding only")
        XCTAssertEqual(Analysis.frequency(samples[4_000..<40_000], sampleRate: 48_000), 440, accuracy: 1)
        XCTAssertEqual(try fileType(url), kAudioFileM4AType)
    }

    func testRejectsUnsupportedFormats() {
        for format in [ExportFormat.wav(bitDepth: 8), .aiff(bitDepth: 32)] {
            XCTAssertThrowsError(try Exporter.settings(for: format, sampleRate: 48_000, channels: 2), "\(format)")
        }
        XCTAssertThrowsError(try Exporter.settings(for: .m4a(kilobitsPerSecond: 256), sampleRate: 96_000, channels: 2))
        let url = folder.appendingPathComponent("bad.wav")
        XCTAssertThrowsError(try Exporter.bounce(project: project, bundleURL: nil, to: url, from: 0, to: 960,
                                                 format: .wav(bitDepth: 8), normalize: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [], "no staging files left")
    }

    func testNormalizeScalesPeakToMinus03dB() throws {
        let url = folder.appendingPathComponent("loud.wav")
        try Exporter.bounce(project: project, bundleURL: nil, to: url, from: 0, to: ticksPerQuarter * 2,
                            format: .wav(bitDepth: 32), normalize: true)
        let samples = try read(url).samples
        XCTAssertEqual(Analysis.peak(samples[...]), Float(pow(10, -0.3 / 20)), accuracy: 1e-5)
        XCTAssertEqual(samples.count, 48_000)
        XCTAssertEqual(Exporter.normalizeGain(peak: 0), 1, "silence is left alone")
    }

    func testExistingFileIsReplaced() throws {
        let url = folder.appendingPathComponent("mix.wav")
        try Data("old".utf8).write(to: url)
        try Exporter.bounce(project: project, bundleURL: nil, to: url, from: 0, to: 960, format: .wav(bitDepth: 16), normalize: false)
        XCTAssertEqual(try read(url).file.length, 24_000)
    }

    func testStemsRenderEachTrackWithItsBuses() throws {
        let bus = Bus(name: "Verb")
        var a = Fixture.sineTrack(pitch: 69, name: "Lead/Vox")
        a.sends = [Send(busID: bus.id, level: 1, isPreFader: false)]
        var b = Fixture.sineTrack(pitch: 76, name: "Lead/Vox")
        b.isSoloed = false
        var other = Fixture.sineTrack(pitch: 81, name: "Pad")
        other.isSoloed = true // solo elsewhere does not silence a stem
        var project = Fixture.project([a, b, other])
        project.buses = [bus]
        let stems = try Exporter.stems(project: project, bundleURL: nil, folder: folder.appendingPathComponent("Stems"),
                                       trackIDs: [a.id, b.id], from: 0, to: ticksPerQuarter * 2, format: .wav(bitDepth: 24))
        XCTAssertEqual(stems.count, 2)
        XCTAssertEqual(stems[a.id]?.lastPathComponent, "Lead_Vox.wav")
        XCTAssertEqual(stems[b.id]?.lastPathComponent, "Lead_Vox 2.wav", "duplicate names get a number")
        let stemA = try read(try XCTUnwrap(stems[a.id])).samples
        let window = stemA[4_800..<40_000]
        XCTAssertEqual(Analysis.magnitude(of: 440, in: window, sampleRate: 48_000), 0.5, accuracy: 0.02, "dry + send")
        XCTAssertLessThan(Analysis.magnitude(of: SynthVoice.frequency(of: 76), in: window, sampleRate: 48_000), 3e-3)
        XCTAssertLessThan(Analysis.magnitude(of: SynthVoice.frequency(of: 81), in: window, sampleRate: 48_000), 3e-3)
        let stemB = try read(try XCTUnwrap(stems[b.id])).samples
        XCTAssertEqual(Analysis.magnitude(of: SynthVoice.frequency(of: 76), in: stemB[4_800..<40_000], sampleRate: 48_000),
                       0.25, accuracy: 0.02)
    }

    func testFileNames() {
        XCTAssertEqual(Exporter.fileName("  "), "Track")
        XCTAssertEqual(Exporter.fileName(".hidden"), "_hidden")
        XCTAssertEqual(Exporter.fileName("A:B"), "A_B")
    }

    private func fileType(_ url: URL) throws -> AudioFileTypeID {
        var file: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &file) == noErr, let file else { throw EngineError.renderFailed("open") }
        defer { AudioFileClose(file) }
        var type: AudioFileTypeID = 0
        var size = UInt32(MemoryLayout<AudioFileTypeID>.size)
        AudioFileGetProperty(file, kAudioFilePropertyFileFormat, &size, &type)
        return type
    }
}

@MainActor
final class LiveExportTests: XCTestCase {
    func testEngineBouncesFormatsAndStems() async throws {
        let engine = LiveAudioEngine()
        let track = Fixture.sineTrack(length: ticksPerQuarter * 2)
        engine.load(project: Fixture.project([track]), bundleURL: nil)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SoriDAWLiveExport-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("mix.m4a")
        try await engine.bounce(to: url, from: 0, to: ticksPerQuarter * 2, format: .m4a(kilobitsPerSecond: 192), normalize: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let stems = try await engine.bounceStems(to: folder, trackIDs: [track.id, UUID()], from: 0, to: ticksPerQuarter,
                                                 format: .aiff(bitDepth: 16))
        XCTAssertEqual(Array(stems.keys), [track.id], "unknown tracks are skipped")
        XCTAssertEqual(stems[track.id]?.pathExtension, "aiff")
    }
}
