import XCTest
@testable import DAWCore

@MainActor
final class PersistenceTests: XCTestCase {
    private var dir: URL!
    private let fm = FileManager.default

    override func setUp() async throws {
        dir = try Fixture.tempDir()
    }

    override func tearDown() async throws {
        try? fm.removeItem(at: dir)
    }

    private func sourceWAV(_ name: String = "Take.wav", frames: Int = 96_000) throws -> URL {
        let url = dir.appendingPathComponent("src", isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        let file = url.appendingPathComponent(name)
        try Fixture.wav(frames: frames).write(to: file)
        return file
    }

    // MARK: Save / open

    func testSaveOpenRoundTrip() throws {
        let (s, _, inst) = Fixture.store()
        s.addRegion(Fixture.midi(start: 0, length: 960, notes: [MIDINote(pitch: 60, start: 0, length: 10)]), toTrack: inst)
        let bundle = dir.appendingPathComponent("Song.soridaw")
        try s.save(to: bundle)
        XCTAssertEqual(s.bundleURL, bundle)
        XCTAssertTrue(fm.fileExists(atPath: bundle.appendingPathComponent("audio").path))
        let opened = try ProjectStore.open(bundle)
        XCTAssertEqual(opened.project, s.project)
        XCTAssertEqual(opened.bundleURL, bundle)
        XCTAssertEqual(opened.missingAudioFiles, [])
        XCTAssertFalse(opened.canUndo)
    }

    func testOpenErrors() throws {
        XCTAssertThrowsError(try ProjectStore.open(URL(string: "https://example.com/x.soridaw")!)) {
            XCTAssertEqual($0 as? ProjectStoreError, .notAFileURL("https://example.com/x.soridaw"))
        }
        let missing = dir.appendingPathComponent("Nope.soridaw")
        XCTAssertThrowsError(try ProjectStore.open(missing)) {
            XCTAssertEqual($0 as? ProjectStoreError, .bundleNotFound(path: missing.path))
        }
        let empty = dir.appendingPathComponent("Empty.soridaw")
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertThrowsError(try ProjectStore.open(empty)) {
            XCTAssertEqual($0 as? ProjectStoreError, .projectFileMissing(path: empty.path))
        }
        // A plain file is not a bundle.
        let file = dir.appendingPathComponent("file.soridaw")
        try Data().write(to: file)
        XCTAssertThrowsError(try ProjectStore.open(file)) {
            XCTAssertEqual($0 as? ProjectStoreError, .bundleNotFound(path: file.path))
        }
    }

    private func bundle(withJSON json: String) throws -> URL {
        let b = dir.appendingPathComponent("\(UUID()).soridaw")
        try fm.createDirectory(at: b, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: b.appendingPathComponent("project.json"))
        return b
    }

    private func projectJSON(version: Int) throws -> String {
        var p = Project(name: "V"); p.formatVersion = version
        return String(decoding: try JSONEncoder().encode(p), as: UTF8.self)
    }

    func testFormatVersionChecks() throws {
        XCTAssertNoThrow(try ProjectStore.open(try bundle(withJSON: projectJSON(version: 1))))
        for v in [2, 0, -1] {
            XCTAssertThrowsError(try ProjectStore.open(try bundle(withJSON: projectJSON(version: v)))) {
                XCTAssertEqual($0 as? ProjectStoreError, .unsupportedFormatVersion(found: v, supported: 1))
            }
        }
        // Newer version with an incompatible schema still reports the version, not a decode error.
        XCTAssertThrowsError(try ProjectStore.open(try bundle(withJSON: #"{"formatVersion": 9, "songs": []}"#))) {
            XCTAssertEqual($0 as? ProjectStoreError, .unsupportedFormatVersion(found: 9, supported: 1))
        }
    }

    func testCorruptProjectFile() throws {
        let cases = ["not json", #"{"name": "x"}"#, #"{"formatVersion": "1"}"#, #"{"formatVersion": 1, "name": 5}"#,
                     #"{"formatVersion": 1}"#]
        for json in cases {
            XCTAssertThrowsError(try ProjectStore.open(try bundle(withJSON: json)), json) { error in
                guard case let .corruptProjectFile(reason)? = error as? ProjectStoreError else {
                    return XCTFail("\(json): \(error)")
                }
                XCTAssertFalse(reason.isEmpty)
            }
        }
        XCTAssertNotNil(ProjectStoreError.corruptProjectFile(reason: "x").errorDescription)
    }

    func testSaveRejectsNonFileURLAndUnwritableLocation() throws {
        let s = ProjectStore()
        XCTAssertThrowsError(try s.save(to: URL(string: "https://example.com/a")!)) {
            XCTAssertEqual($0 as? ProjectStoreError, .notAFileURL("https://example.com/a"))
        }
        // Parent path is a regular file → cannot create the bundle.
        let blocker = dir.appendingPathComponent("blocker")
        try Data().write(to: blocker)
        XCTAssertThrowsError(try s.save(to: blocker.appendingPathComponent("X.soridaw"))) {
            guard case .fileOperationFailed? = $0 as? ProjectStoreError else { return XCTFail("\($0)") }
        }
        XCTAssertNil(s.bundleURL)
    }

    func testSaveFailsWhenProjectJSONIsADirectory() throws {
        let s = ProjectStore()
        let b = dir.appendingPathComponent("D.soridaw")
        try fm.createDirectory(at: b.appendingPathComponent("project.json/inner"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try s.save(to: b)) {
            guard case .fileOperationFailed? = $0 as? ProjectStoreError else { return XCTFail("\($0)") }
        }
    }

    func testSaveNormalisesFormatVersion() throws {
        var p = Project(); p.formatVersion = 0
        let s = ProjectStore(project: p)
        let b = dir.appendingPathComponent("V.soridaw")
        try s.save(to: b)
        XCTAssertEqual(try ProjectStore.open(b).project.formatVersion, 1)
    }

    // MARK: Audio import and staging

    func testImportBeforeFirstSaveStagesThenMovesIntoBundle() throws {
        let (s, a, _) = Fixture.store()
        let src = try sourceWAV()
        let regionID = try s.importAudio(from: src, toTrack: a, at: 960)
        let r = try XCTUnwrap(s.region(id: regionID)?.region)
        XCTAssertEqual(r.name, "Take")
        XCTAssertEqual(r.start, 960)
        XCTAssertEqual(r.length, 3840, "2 s at 120 BPM")
        XCTAssertEqual(r.content, .audio(file: "Take.wav", offsetSeconds: 0))
        XCTAssertNil(s.bundleURL)
        let staged = s.audioDirectoryURL.appendingPathComponent("Take.wav")
        XCTAssertTrue(fm.fileExists(atPath: staged.path))
        XCTAssertEqual(s.workingBundleURL, s.workingBundleURL, "staging url is stable")
        let staging = s.workingBundleURL

        let bundle = dir.appendingPathComponent("Song.soridaw")
        try s.save(to: bundle)
        XCTAssertTrue(fm.fileExists(atPath: bundle.appendingPathComponent("audio/Take.wav").path))
        XCTAssertFalse(fm.fileExists(atPath: staging.path), "staging removed")
        XCTAssertEqual(s.workingBundleURL, bundle)
        XCTAssertEqual(s.missingAudioFiles, [])
        XCTAssertTrue(fm.fileExists(atPath: src.path), "source untouched")
    }

    func testImportAfterSaveGoesStraightToBundleWithUniqueNames() throws {
        let (s, a, _) = Fixture.store()
        let bundle = dir.appendingPathComponent("Song.soridaw")
        try s.save(to: bundle)
        let src = try sourceWAV()
        let first = try s.importAudio(from: src, toTrack: a, at: 0)
        let second = try s.importAudio(from: src, toTrack: a, at: 10_000, durationSeconds: 0.5)
        XCTAssertEqual(s.region(id: first)?.region.content, .audio(file: "Take.wav", offsetSeconds: 0))
        XCTAssertEqual(s.region(id: second)?.region.content, .audio(file: "Take 2.wav", offsetSeconds: 0))
        XCTAssertEqual(s.region(id: second)?.region.length, 960)
        XCTAssertTrue(fm.fileExists(atPath: bundle.appendingPathComponent("audio/Take 2.wav").path))
    }

    func testImportFileAlreadyInAudioFolderIsReused() throws {
        let (s, a, _) = Fixture.store()
        let bundle = dir.appendingPathComponent("Song.soridaw")
        try s.save(to: bundle)
        let inside = bundle.appendingPathComponent("audio/Rec.wav")
        try Fixture.wav(frames: 48_000).write(to: inside)
        let id = try s.importAudio(from: inside, toTrack: a, at: 0)
        XCTAssertEqual(s.region(id: id)?.region.content, .audio(file: "Rec.wav", offsetSeconds: 0))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: bundle.appendingPathComponent("audio").path), ["Rec.wav"])
    }

    func testImportValidation() throws {
        let (s, a, inst) = Fixture.store()
        let src = try sourceWAV()
        XCTAssertThrowsError(try s.importAudio(from: src, toTrack: inst, at: 0)) {
            XCTAssertEqual($0 as? ProjectStoreError, .notAnAudioTrack(inst))
        }
        let ghost = UUID()
        XCTAssertThrowsError(try s.importAudio(from: src, toTrack: ghost, at: 0)) {
            XCTAssertEqual($0 as? ProjectStoreError, .trackNotFound(ghost))
        }
        XCTAssertThrowsError(try s.importAudio(from: URL(string: "https://x/y.wav")!, toTrack: a, at: 0)) {
            XCTAssertEqual($0 as? ProjectStoreError, .notAFileURL("https://x/y.wav"))
        }
        let missing = dir.appendingPathComponent("missing.wav")
        XCTAssertThrowsError(try s.importAudio(from: missing, toTrack: a, at: 0)) {
            XCTAssertEqual($0 as? ProjectStoreError, .audioFileNotFound(path: missing.path))
        }
        XCTAssertThrowsError(try s.importAudio(from: dir, toTrack: a, at: 0)) {
            XCTAssertEqual($0 as? ProjectStoreError, .audioFileNotFound(path: dir.path))
        }
        for bad in [0, -1, Double.nan, .infinity] {
            XCTAssertThrowsError(try s.importAudio(from: src, toTrack: a, at: 0, durationSeconds: bad)) {
                guard case .invalidDuration? = $0 as? ProjectStoreError else { return XCTFail("\($0)") }
            }
        }
        let mp3 = dir.appendingPathComponent("song.mp3")
        try Data(repeating: 0xFF, count: 64).write(to: mp3)
        XCTAssertThrowsError(try s.importAudio(from: mp3, toTrack: a, at: 0)) {
            XCTAssertEqual($0 as? ProjectStoreError, .unsupportedAudioFormat("song.mp3"))
        }
        // The overload with a known duration accepts any format.
        XCTAssertNoThrow(try s.importAudio(from: mp3, toTrack: a, at: 0, durationSeconds: 3))
        XCTAssertEqual(s.track(id: a)?.regions.count, 1)
    }

    func testImportedRegionIsUndoableAndClampsStart() throws {
        let (s, a, _) = Fixture.store()
        let id = try s.importAudio(from: try sourceWAV(), toTrack: a, at: -100, durationSeconds: 0.0001)
        XCTAssertEqual(s.region(id: id)?.region.start, 0)
        XCTAssertEqual(s.region(id: id)?.region.length, 1)
        s.undo()
        XCTAssertNil(s.region(id: id))
    }

    func testSaveAsCopiesReferencedAudioAndReportsMissing() throws {
        let (s, a, _) = Fixture.store()
        let first = dir.appendingPathComponent("A.soridaw")
        try s.save(to: first)
        _ = try s.importAudio(from: try sourceWAV("One.wav"), toTrack: a, at: 0)
        _ = try s.importAudio(from: try sourceWAV("Two.wav"), toTrack: a, at: 100_000)
        s.addRegion(Fixture.audio(start: 200_000, length: 10, file: "Gone.wav"), toTrack: a)
        try fm.removeItem(at: first.appendingPathComponent("audio/Two.wav"))
        try Data().write(to: first.appendingPathComponent("audio/Unused.wav"))

        let second = dir.appendingPathComponent("B.soridaw")
        try s.save(to: second)
        let copied = try fm.contentsOfDirectory(atPath: second.appendingPathComponent("audio").path).sorted()
        XCTAssertEqual(copied, ["One.wav", "Unused.wav"], "whole folder copied (undo history may need it)")
        XCTAssertTrue(fm.fileExists(atPath: first.appendingPathComponent("audio/One.wav").path), "old bundle intact")
        XCTAssertEqual(s.missingAudioFiles, ["Two.wav", "Gone.wav"])
        XCTAssertEqual(try ProjectStore.open(second).missingAudioFiles, ["Two.wav", "Gone.wav"])

        // Saving again to the same place is a plain overwrite.
        try s.save(to: second)
        XCTAssertEqual(s.bundleURL, second)
    }

    func testStagedFileClashGetsUniqueNameAndRegionIsRewritten() throws {
        let bundle = dir.appendingPathComponent("Existing.soridaw")
        try fm.createDirectory(at: bundle.appendingPathComponent("audio"), withIntermediateDirectories: true)
        let marker = Data("keep".utf8)
        try marker.write(to: bundle.appendingPathComponent("audio/Take.wav"))
        let (s, a, _) = Fixture.store()
        var notified: Project?
        s.onChange = { notified = $0 }
        let id = try s.importAudio(from: try sourceWAV(), toTrack: a, at: 0)
        try s.save(to: bundle)
        XCTAssertEqual(fm.contents(atPath: bundle.appendingPathComponent("audio/Take.wav").path), marker, "not overwritten")
        XCTAssertEqual(s.region(id: id)?.region.content, .audio(file: "Take 2.wav", offsetSeconds: 0))
        XCTAssertEqual(notified, s.project, "engine told about the rename")
        XCTAssertEqual(try ProjectStore.open(bundle).project, s.project)
        XCTAssertEqual(s.missingAudioFiles, [])
    }

    func testIdenticalFileAlreadyInDestinationIsNotDuplicated() throws {
        let (s, a, _) = Fixture.store()
        let first = dir.appendingPathComponent("A.soridaw")
        try s.save(to: first)
        _ = try s.importAudio(from: try sourceWAV(), toTrack: a, at: 0)
        let second = dir.appendingPathComponent("B.soridaw")
        try fm.createDirectory(at: second.appendingPathComponent("audio"), withIntermediateDirectories: true)
        try fm.copyItem(at: first.appendingPathComponent("audio/Take.wav"), to: second.appendingPathComponent("audio/Take.wav"))
        let before = s.project
        try s.save(to: second)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: second.appendingPathComponent("audio").path), ["Take.wav"])
        XCTAssertEqual(s.project, before)
    }

    func testFailedSaveKeepsStagedAudio() throws {
        let (s, a, _) = Fixture.store()
        _ = try s.importAudio(from: try sourceWAV(), toTrack: a, at: 0)
        let staged = s.audioDirectoryURL.appendingPathComponent("Take.wav")
        let b = dir.appendingPathComponent("D.soridaw")
        try fm.createDirectory(at: b.appendingPathComponent("project.json/inner"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try s.save(to: b))
        XCTAssertNil(s.bundleURL)
        XCTAssertTrue(fm.fileExists(atPath: staged.path), "staging intact after failure")
        XCTAssertNotEqual(s.workingBundleURL, b)
    }

    func testCopyFailureIsReported() throws {
        let (s, a, _) = Fixture.store()
        _ = try s.importAudio(from: try sourceWAV(), toTrack: a, at: 0)
        // Unreadable staged entry: a dangling symlink cannot be copied.
        try fm.createSymbolicLink(atPath: s.audioDirectoryURL.appendingPathComponent("broken.wav").path,
                                  withDestinationPath: "/nonexistent/\(UUID())")
        let b = dir.appendingPathComponent("E.soridaw")
        try fm.createDirectory(at: b.appendingPathComponent("audio"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: b.appendingPathComponent("audio/broken.wav").path,
                                  withDestinationPath: "/nonexistent/other")
        XCTAssertThrowsError(try s.save(to: b)) {
            guard case .fileOperationFailed? = $0 as? ProjectStoreError else { return XCTFail("\($0)") }
        }
    }

    func testUnsafeAudioNamesAreNeverResolved() throws {
        XCTAssertTrue(ProjectStore.isSafeAudioFileName("Take 2.wav"))
        for bad in ["", ".hidden", "..", "../x.wav", "a/b.wav", "a\\b.wav", "a\0b"] {
            XCTAssertFalse(ProjectStore.isSafeAudioFileName(bad), bad)
        }
        // A project pointing outside its bundle reports the file missing even if it exists.
        let outside = dir.appendingPathComponent("secret.wav")
        try Data("x".utf8).write(to: outside)
        let (s, a, _) = Fixture.store()
        s.addRegion(Fixture.audio(start: 0, length: 10, file: "../../secret.wav"), toTrack: a)
        let b = dir.appendingPathComponent("Song.soridaw")
        try s.save(to: b)
        XCTAssertEqual(s.missingAudioFiles, ["../../secret.wav"])
        try s.save(to: dir.appendingPathComponent("Other.soridaw"))
        XCTAssertFalse(fm.fileExists(atPath: dir.appendingPathComponent("Other.soridaw/secret.wav").path))
    }

    func testSaveEndsOpenGestureFirst() throws {
        let (s, _, inst) = Fixture.store()
        let victim = Fixture.midi(start: 0, length: 1920), dragged = Fixture.midi(start: 5000, length: 960)
        s.addRegion(victim, toTrack: inst); s.addRegion(dragged, toTrack: inst)
        s.beginGesture("Drag")
        s.moveRegion(id: dragged.id, toTrack: inst, start: 960)
        let b = dir.appendingPathComponent("G.soridaw")
        try s.save(to: b)
        XCTAssertFalse(s.isInGesture)
        XCTAssertEqual(try ProjectStore.open(b).region(id: victim.id)?.region.length, 960)
        XCTAssertEqual(s.undoManager.undoActionName, "Drag")
    }

    func testImportRejectsAbsurdDuration() throws {
        let (s, a, _) = Fixture.store()
        let src = try sourceWAV()
        XCTAssertThrowsError(try s.importAudio(from: src, toTrack: a, at: 0, durationSeconds: 1e30))
        XCTAssertNoThrow(try s.importAudio(from: src, toTrack: a, at: Tick.max, durationSeconds: ProjectStore.maxImportDurationSeconds))
        XCTAssertEqual(s.track(id: a)?.regions.first?.start, maxTimelineTick)
    }

    func testUniqueFileName() {
        let taken: Set<String> = ["a.wav", "a 2.wav", "b"]
        XCTAssertEqual(ProjectStore.uniqueFileName("new.wav") { taken.contains($0) }, "new.wav")
        XCTAssertEqual(ProjectStore.uniqueFileName("a.wav") { taken.contains($0) }, "a 3.wav")
        XCTAssertEqual(ProjectStore.uniqueFileName("b") { taken.contains($0) }, "b 2")
    }

    func testReferencedAudioFilesAreUniqueAndOrdered() {
        var p = Project()
        var t = Track(name: "A", kind: .audio)
        t.regions = [Fixture.audio(start: 0, length: 1, file: "x.wav"), Fixture.audio(start: 5, length: 1, file: "y.wav"),
                     Fixture.audio(start: 9, length: 1, file: "x.wav"), Fixture.midi(start: 0, length: 1)]
        p.tracks = [t]
        XCTAssertEqual(ProjectStore.referencedAudioFiles(in: p), ["x.wav", "y.wav"])
    }

    func testErrorDescriptions() {
        let all: [ProjectStoreError] = [
            .bundleNotFound(path: "p"), .projectFileMissing(path: "p"), .corruptProjectFile(reason: "r"),
            .unsupportedFormatVersion(found: 2, supported: 1), .notAFileURL("u"), .trackNotFound(UUID()),
            .notAnAudioTrack(UUID()), .audioFileNotFound(path: "p"), .unsupportedAudioFormat("f"),
            .invalidDuration(0), .fileOperationFailed("x"),
        ]
        for e in all { XCTAssertFalse((e.errorDescription ?? "").isEmpty, "\(e)") }
    }
}
