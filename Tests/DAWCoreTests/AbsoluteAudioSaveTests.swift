import XCTest
@testable import DAWCore

/// `save(to:)` pulls audio referenced by absolute path (unsaved recordings) into the bundle,
/// and v1 documents stay free of v2 keys after a round trip.
@MainActor
final class AbsoluteAudioSaveTests: XCTestCase {
    private var dir: URL!
    private let fm = FileManager.default

    override func setUp() async throws { dir = try Fixture.tempDir() }
    override func tearDown() async throws { try? fm.removeItem(at: dir) }

    private func recording(_ name: String, in folder: String = "rec", frames: Int = 4800) throws -> URL {
        let folderURL = dir.appendingPathComponent(folder, isDirectory: true)
        try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let url = folderURL.appendingPathComponent(name)
        try Fixture.wav(frames: frames).write(to: url)
        return url
    }

    private func file(_ s: ProjectStore, _ id: UUID) -> String? {
        guard case let .audio(file, _)? = s.region(id: id)?.region.content else { return nil }
        return file
    }

    func testAbsoluteRecordingIsCopiedAndRewritten() throws {
        let (s, a, _) = Fixture.store()
        let rec = try recording("Take 1.wav")
        let r1 = Fixture.audio(start: 0, length: 960, file: rec.path, offset: 0.25)
        let r2 = Fixture.audio(start: 1920, length: 960, file: rec.path)
        s.addRegion(r1, toTrack: a); s.addRegion(r2, toTrack: a)
        let bundle = dir.appendingPathComponent("Song.soridaw")
        try s.save(to: bundle)

        XCTAssertEqual(file(s, r1.id), "Take 1.wav")
        XCTAssertEqual(file(s, r2.id), "Take 1.wav")
        XCTAssertEqual(s.region(id: r1.id)?.region.content, .audio(file: "Take 1.wav", offsetSeconds: 0.25))
        XCTAssertTrue(fm.contentsEqual(atPath: rec.path, andPath: bundle.appendingPathComponent("audio/Take 1.wav").path))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: bundle.appendingPathComponent("audio").path), ["Take 1.wav"])
        XCTAssertTrue(fm.fileExists(atPath: rec.path), "the original is left alone")
        XCTAssertEqual(s.missingAudioFiles, [])
        XCTAssertEqual(try ProjectStore.open(bundle).project, s.project)
    }

    func testRewriteIsNotAnUndoStep() throws {
        let (s, a, _) = Fixture.store()
        let rec = try recording("Take.wav")
        s.addRegion(Fixture.audio(start: 0, length: 960, file: rec.path), toTrack: a)
        try s.save(to: dir.appendingPathComponent("S.soridaw"))
        XCTAssertEqual(s.undoManager.undoActionName, "Add Region")
    }

    func testNameClashGetsUniqueName() throws {
        let (s, a, _) = Fixture.store()
        let bundle = dir.appendingPathComponent("Song.soridaw")
        try fm.createDirectory(at: bundle.appendingPathComponent("audio"), withIntermediateDirectories: true)
        try Fixture.wav(frames: 10).write(to: bundle.appendingPathComponent("audio/Take.wav"))
        let rec = try recording("Take.wav", frames: 20)
        let r = Fixture.audio(start: 0, length: 960, file: rec.path)
        s.addRegion(r, toTrack: a)
        try s.save(to: bundle)
        XCTAssertEqual(file(s, r.id), "Take 2.wav")
        XCTAssertTrue(fm.contentsEqual(atPath: rec.path, andPath: bundle.appendingPathComponent("audio/Take 2.wav").path))
    }

    func testIdenticalFileWithSameNameIsReused() throws {
        let (s, a, _) = Fixture.store()
        let bundle = dir.appendingPathComponent("Song.soridaw")
        try fm.createDirectory(at: bundle.appendingPathComponent("audio"), withIntermediateDirectories: true)
        try Fixture.wav(frames: 20).write(to: bundle.appendingPathComponent("audio/Take.wav"))
        let rec = try recording("Take.wav", frames: 20)
        let r = Fixture.audio(start: 0, length: 960, file: rec.path)
        s.addRegion(r, toTrack: a)
        try s.save(to: bundle)
        XCTAssertEqual(file(s, r.id), "Take.wav")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: bundle.appendingPathComponent("audio").path), ["Take.wav"])
    }

    func testAbsolutePathAlreadyInsideBundleIsJustRewritten() throws {
        let (s, a, _) = Fixture.store()
        let bundle = dir.appendingPathComponent("Song.soridaw")
        try s.save(to: bundle)
        let inside = bundle.appendingPathComponent("audio/Rec.wav")
        try Fixture.wav(frames: 10).write(to: inside)
        let r = Fixture.audio(start: 0, length: 960, file: inside.path)
        s.addRegion(r, toTrack: a)
        try s.save(to: bundle)
        XCTAssertEqual(file(s, r.id), "Rec.wav")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: bundle.appendingPathComponent("audio").path), ["Rec.wav"])
    }

    func testMissingAbsoluteFileIsKeptAndReported() throws {
        let (s, a, _) = Fixture.store()
        let gone = dir.appendingPathComponent("nowhere/Lost.wav").path
        let folder = try recording("Dir.wav").deletingLastPathComponent().path   // a directory, not a file
        let r1 = Fixture.audio(start: 0, length: 960, file: gone)
        let r2 = Fixture.audio(start: 1920, length: 960, file: folder)
        s.addRegion(r1, toTrack: a); s.addRegion(r2, toTrack: a)
        try s.save(to: dir.appendingPathComponent("Song.soridaw"))
        XCTAssertEqual(file(s, r1.id), gone)
        XCTAssertEqual(file(s, r2.id), folder)
        XCTAssertEqual(s.missingAudioFiles, [gone, folder])
    }

    func testCopyFailureIsReported() throws {
        let (s, a, _) = Fixture.store()
        let rec = try recording("Take.wav")
        s.addRegion(Fixture.audio(start: 0, length: 960, file: rec.path), toTrack: a)
        let bundle = dir.appendingPathComponent("Song.soridaw")
        let audio = bundle.appendingPathComponent("audio")
        try fm.createDirectory(at: audio, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: audio.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: audio.path) }
        XCTAssertThrowsError(try s.save(to: bundle)) { error in
            guard case ProjectStoreError.fileOperationFailed = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(file(s, s.project.tracks[0].regions[0].id), rec.path, "project untouched on failure")
    }

    // MARK: v1 compatibility

    func testV1DocumentSavedWithoutEditsWritesNoV2Keys() throws {
        let v1 = """
        {"formatVersion":1,"name":"Old","tempoBPM":100,"timeSignature":{"numerator":4,"denominator":4},
         "sampleRate":48000,"masterVolume":1,"tracks":[{"id":"\(UUID().uuidString)","name":"A","kind":"audio",
         "colorIndex":0,"volume":1,"pan":0,"isMuted":false,"isSoloed":false,"isRecordArmed":false,"effects":[],
         "regions":[{"id":"\(UUID().uuidString)","name":"R","start":0,"length":960,"isMuted":false,
         "content":{"audio":{"file":"r.wav","offsetSeconds":0}}}]}]}
        """
        let bundle = dir.appendingPathComponent("Old.soridaw")
        try fm.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Data(v1.utf8).write(to: bundle.appendingPathComponent("project.json"))

        let s = try ProjectStore.open(bundle)
        try s.save(to: bundle)
        let json = try String(contentsOf: bundle.appendingPathComponent("project.json"), encoding: .utf8)
        for key in ["markers", "countInBars", "fadeInSeconds", "fadeOutSeconds", "\"input\"", "isInputMonitored"] {
            XCTAssertFalse(json.contains(key), "\(key) must not be written for v1 defaults")
        }
        XCTAssertEqual(try ProjectStore.open(bundle).project, s.project)
    }

    func testV2FieldsPersistThroughStoreAPIs() throws {
        let (s, a, _) = Fixture.store()
        let r = Fixture.audio(start: 0, length: 3840)
        s.addRegion(r, toTrack: a)
        s.setRegionFades(id: r.id, fadeIn: 0.5, fadeOut: 0.25)
        s.setTrackInput(id: a, TrackInput(firstChannel: 2, isStereo: true))
        s.setInputMonitoring(id: a, true)
        s.setCountIn(bars: 2)
        s.addMarker(name: "Verse", at: 960)
        let bundle = dir.appendingPathComponent("New.soridaw")
        try s.save(to: bundle)
        let opened = try ProjectStore.open(bundle)
        XCTAssertEqual(opened.project, s.project)
        XCTAssertEqual(opened.project.countInBars, 2)
        XCTAssertEqual(opened.region(id: r.id)?.region.fadeOutSeconds, 0.25)
    }

    // MARK: Takes (v3)

    private func takeFiles(_ s: ProjectStore, _ id: UUID) -> [String] {
        (s.region(id: id)?.region.takes ?? []).compactMap {
            if case let .audio(file, _) = $0.content { return file } else { return nil }
        }
    }

    func testAbsoluteTakeAudioIsCopiedAndRewritten() throws {
        let (s, a, _) = Fixture.store()
        let t1 = try recording("Take 1.wav", frames: 10)
        let t2 = try recording("Take 2.wav", frames: 20)
        var r = Fixture.audio(start: 0, length: 960, file: t1.path)
        r.takes = [Take(name: "Take 1", content: .audio(file: t1.path, offsetSeconds: 0)),
                   Take(name: "Take 2", content: .audio(file: t2.path, offsetSeconds: 0.5))]
        s.addRegion(r, toTrack: a)
        let bundle = dir.appendingPathComponent("Song.soridaw")
        try s.save(to: bundle)

        XCTAssertEqual(file(s, r.id), "Take 1.wav")
        XCTAssertEqual(takeFiles(s, r.id), ["Take 1.wav", "Take 2.wav"])
        XCTAssertEqual(s.region(id: r.id)?.region.takes[1].content, .audio(file: "Take 2.wav", offsetSeconds: 0.5))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: bundle.appendingPathComponent("audio").path).sorted(),
                       ["Take 1.wav", "Take 2.wav"])
        XCTAssertEqual(s.missingAudioFiles, [])
        XCTAssertEqual(try ProjectStore.open(bundle).project, s.project)
    }

    func testTakeOnlyFileSharedAcrossRegionsIsCopiedOnce() throws {
        let (s, a, _) = Fixture.store()
        let shared = try recording("Pass.wav", frames: 10)
        let other = try recording("Pass.wav", in: "rec2", frames: 30) // same name, different contents
        var r1 = Fixture.audio(start: 0, length: 960, file: "x.wav")
        r1.takes = [Take(name: "A", content: .audio(file: shared.path, offsetSeconds: 0))]
        var r2 = Fixture.audio(start: 1920, length: 960, file: shared.path)
        r2.takes = [Take(name: "B", content: .audio(file: shared.path, offsetSeconds: 0)),
                    Take(name: "C", content: .audio(file: other.path, offsetSeconds: 0))]
        s.addRegion(r1, toTrack: a); s.addRegion(r2, toTrack: a)
        let bundle = dir.appendingPathComponent("Song.soridaw")
        try s.save(to: bundle)

        XCTAssertEqual(takeFiles(s, r1.id), ["Pass.wav"])
        XCTAssertEqual(file(s, r2.id), "Pass.wav")
        XCTAssertEqual(takeFiles(s, r2.id), ["Pass.wav", "Pass 2.wav"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: bundle.appendingPathComponent("audio").path).sorted(),
                       ["Pass 2.wav", "Pass.wav"])
        XCTAssertTrue(fm.contentsEqual(atPath: other.path, andPath: bundle.appendingPathComponent("audio/Pass 2.wav").path))
        XCTAssertEqual(s.missingAudioFiles, ["x.wav"])
    }

    func testMissingAbsoluteTakeFileKeepsPathAndIsReported() throws {
        let (s, a, _) = Fixture.store()
        let gone = dir.appendingPathComponent("rec/gone.wav").path
        var r = Fixture.audio(start: 0, length: 960, file: "a.wav")
        r.takes = [Take(name: "T", content: .audio(file: gone, offsetSeconds: 0))]
        s.addRegion(r, toTrack: a)
        try s.save(to: dir.appendingPathComponent("S.soridaw"))
        XCTAssertEqual(takeFiles(s, r.id), [gone])
        XCTAssertTrue(s.missingAudioFiles.contains(gone))
    }
}
