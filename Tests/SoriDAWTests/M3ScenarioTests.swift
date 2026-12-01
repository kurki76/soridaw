import AVFoundation
import DAWAudio
import DAWCore
import XCTest

/// Lead-owned end-to-end check of the M3 completion scenario (docs/milestones/M3.md), minus live
/// cycle recording (takes are added through the store; recording is covered by DAWAudioTests):
/// send to a reverb bus → volume automation → tempo change → 3 takes + comp → m4a + stems export →
/// save → reopen → identical bounce.
@MainActor
final class M3ScenarioTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("M3Scenario-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testMixArrangeExportSaveReopen() async throws {
        let store = ProjectStore()
        let vocal = store.addTrack(kind: .audio)

        // Three takes of the same phrase (different pitches so comps are audible in tests).
        let takeA = try writeSine(name: "Take A.wav", frequency: 220)
        let regionID = try store.importAudio(from: takeA, toTrack: vocal, at: 0)
        var takeIDs: [UUID] = []
        for (name, freq) in [("Take B.wav", 330.0), ("Take C.wav", 440.0)] {
            let url = try writeSine(name: name, frequency: freq)
            let dest = store.audioDirectoryURL.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: store.audioDirectoryURL, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: dest)
            let id = try XCTUnwrap(store.addTake(regionID: regionID,
                                                 Take(name: name, content: .audio(file: name, offsetSeconds: 0)),
                                                 makeActive: false))
            takeIDs.append(id)
        }
        var region = try XCTUnwrap(store.project.tracks[0].regions.first)
        XCTAssertEqual(region.takes.count, 3, "original content became take 1")
        let firstTake = region.takes[0].id
        let half = region.length / 2
        store.setCompSegments(regionID: regionID, [
            CompSegment(start: 0, length: half, takeID: firstTake),
            CompSegment(start: half, length: region.length - half, takeID: takeIDs[1]),
        ])

        // Reverb send bus.
        let busID = store.addBus(name: "Reverb")
        store.addBusEffect(EffectSlot(kind: .reverb, parameters: ["size": 0.6, "mix": 1]), toBus: busID)
        XCTAssertNotNil(store.addSend(trackID: vocal, busID: busID, level: 0.6))

        // Volume automation: unity, then down to -12 dB-ish in the last part.
        let lane = try XCTUnwrap(store.addAutomationLane(owner: .track(vocal), target: .volume))
        store.setAutomationPoints(owner: .track(vocal), laneID: lane, [
            AutomationPoint(tick: 0, value: 0.5),
            AutomationPoint(tick: ticksPerQuarter * 4, value: 0.5),
            AutomationPoint(tick: ticksPerQuarter * 5, value: 0.125),
        ])

        // Tempo change at bar 2: audio keeps its start tick and its length in seconds.
        store.addTempoChange(at: ticksPerQuarter * 4, bpm: 90)
        region = try XCTUnwrap(store.project.tracks[0].regions.first)
        XCTAssertEqual(store.project.seconds(at: region.start + region.length)
                       - store.project.seconds(at: region.start), 4, accuracy: 0.01)
        let end = region.start + region.length

        // Export: m4a (normalised) and per-track stems.
        let engine = LiveAudioEngine()
        engine.load(project: store.project, bundleURL: store.workingBundleURL)
        let m4a = folder.appendingPathComponent("Mix.m4a")
        try await engine.bounce(to: m4a, from: 0, to: end, format: .m4a(kilobitsPerSecond: 256), normalize: true)
        XCTAssertGreaterThan(try fileSize(m4a), 10_000)
        let stemsFolder = folder.appendingPathComponent("Stems", isDirectory: true)
        try FileManager.default.createDirectory(at: stemsFolder, withIntermediateDirectories: true)
        let stems = try await engine.bounceStems(to: stemsFolder, trackIDs: [vocal], from: 0, to: end,
                                                 format: .wav(bitDepth: 24))
        XCTAssertGreaterThan(try fileSize(try XCTUnwrap(stems[vocal])), 10_000)

        // Automation is audible: the end is quieter than the start.
        let before = folder.appendingPathComponent("before.wav")
        try await engine.bounce(to: before, from: 0, to: end, format: .wav(bitDepth: 24), normalize: false)
        let a = try samples(of: before)
        let second = 48_000
        XCTAssertLessThan(rms(a.suffix(second)), rms(a.prefix(second)) * 0.6)

        // Save → reopen → identical project and render.
        let bundle = folder.appendingPathComponent("Song.soridaw")
        try store.save(to: bundle)
        let reopened = try ProjectStore.open(bundle)
        XCTAssertEqual(reopened.project, store.project)
        let engine2 = LiveAudioEngine()
        engine2.load(project: reopened.project, bundleURL: reopened.bundleURL)
        let after = folder.appendingPathComponent("after.wav")
        try await engine2.bounce(to: after, from: 0, to: end, format: .wav(bitDepth: 24), normalize: false)
        let b = try samples(of: after)
        XCTAssertEqual(a.count, b.count)
        XCTAssertLessThan(zip(a, b).map { abs($0 - $1) }.max() ?? 1, 1e-4)
    }

    // MARK: helpers

    private func writeSine(name: String, frequency: Double, seconds: Double = 4) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let rate = 48_000.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let frames = AVAudioFrameCount(seconds * rate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try XCTUnwrap(buffer.floatChannelData)[0]
        for i in 0..<Int(frames) { data[i] = Float(0.5 * sin(2 * .pi * frequency * Double(i) / rate)) }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return url
    }

    private func samples(of url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let data = try XCTUnwrap(buffer.floatChannelData)[0]
        return Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
    }

    private func rms<S: Sequence>(_ values: S) -> Float where S.Element == Float {
        var sum: Float = 0, count: Float = 0
        for v in values { sum += v * v; count += 1 }
        return count > 0 ? (sum / count).squareRoot() : 0
    }

    private func fileSize(_ url: URL) throws -> Int {
        try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
    }
}
