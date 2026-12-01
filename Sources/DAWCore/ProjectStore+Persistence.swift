import Foundation

// Bundle reading/writing and audio staging for unsaved projects.
//
//     MySong.soridaw/
//       project.json   # Project (formatVersion 1)
//       audio/         # recorded / imported audio

extension ProjectStore {
    /// Highest `Project.formatVersion` this build reads and the version it writes.
    public static let supportedFormatVersion = 1
    static let projectFileName = "project.json"
    static let audioFolderName = "audio"

    /// The bundle the engine should resolve audio against: the saved bundle, or a temporary
    /// staging bundle for audio imported/recorded before the first save. Pass this to
    /// `AudioEngineControlling.load(project:bundleURL:)` so unsaved audio plays.
    public var workingBundleURL: URL {
        if let bundleURL { return bundleURL }
        if let stagingBundleURL { return stagingBundleURL }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SoriDAW-staging-\(UUID().uuidString).soridaw", isDirectory: true)
        stagingBundleURL = url
        return url
    }

    /// `<workingBundleURL>/audio`.
    public var audioDirectoryURL: URL {
        workingBundleURL.appendingPathComponent(Self.audioFolderName, isDirectory: true)
    }

    // MARK: Save

    func writeBundle(to url: URL) throws {
        // Saving mid-drag would write the project without its deferred overlap trimming.
        while isInGesture { endGesture() }
        guard url.isFileURL else { throw ProjectStoreError.notAFileURL(url.absoluteString) }
        let fm = FileManager.default
        let audioDir = url.appendingPathComponent(Self.audioFolderName, isDirectory: true)
        do {
            try fm.createDirectory(at: audioDir, withIntermediateDirectories: true)
        } catch {
            throw ProjectStoreError.fileOperationFailed("could not create \(audioDir.path): \(error.localizedDescription)")
        }

        // Carry audio over by copying; sources are removed only after the save succeeded.
        // Name clashes with different contents get a unique name and the regions are rewritten.
        var renames: [String: String] = [:]
        for source in [stagingBundleURL, bundleURL].compactMap({ $0 })
        where source.standardizedFileURL != url.standardizedFileURL {
            let found = try copyAudioFolder(from: source.appendingPathComponent(Self.audioFolderName), to: audioDir)
            renames.merge(found) { first, _ in first }
        }
        // Absolute paths (e.g. recordings made before the bundle existed) are pulled into `audio/`.
        renames.merge(try copyAbsoluteAudio(in: project, to: audioDir)) { first, _ in first }
        let saved = renames.isEmpty ? project : Self.renamingAudioFiles(in: project, renames)

        var toWrite = saved
        toWrite.formatVersion = Self.supportedFormatVersion
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(toWrite).write(to: url.appendingPathComponent(Self.projectFileName), options: .atomic)
        } catch {
            throw ProjectStoreError.fileOperationFailed("could not write project.json: \(error.localizedDescription)")
        }

        if let staging = stagingBundleURL {
            try? fm.removeItem(at: staging)
            stagingBundleURL = nil
        }
        bundleURL = url
        if saved != project { replaceProjectWithoutUndo(saved) }
        missingAudioFiles = Self.missingAudio(in: saved, audioDir: audioDir)
    }

    /// Copies every file of `source` into `destination` (a missing source is fine). Identical files
    /// already present are skipped; different ones are copied under a unique name.
    /// The whole folder is copied (not just files the project references) so audio that only the
    /// undo history refers to survives "Save As".
    /// - Returns: renamed files, old name → new name.
    private func copyAudioFolder(from source: URL, to destination: URL) throws -> [String: String] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: source.path) else { return [:] }
        var renames: [String: String] = [:]
        for name in names.sorted() {
            let src = source.appendingPathComponent(name)
            var target = name
            if fm.fileExists(atPath: destination.appendingPathComponent(name).path) {
                if fm.contentsEqual(atPath: src.path, andPath: destination.appendingPathComponent(name).path) { continue }
                target = Self.uniqueFileName(name) { fm.fileExists(atPath: destination.appendingPathComponent($0).path) }
                renames[name] = target
            }
            do {
                try fm.copyItem(at: src, to: destination.appendingPathComponent(target))
            } catch {
                throw ProjectStoreError.fileOperationFailed("could not copy \(name): \(error.localizedDescription)")
            }
        }
        return renames
    }

    /// Copies every regular file referenced by an absolute audio path into `destination` and
    /// returns absolute path → stored name. A file already inside `destination` is not copied; an
    /// identical file with the same name is reused; a clash gets a unique name. Missing files
    /// keep their absolute path (reported by `missingAudioFiles`).
    private func copyAbsoluteAudio(in project: Project, to destination: URL) throws -> [String: String] {
        let fm = FileManager.default
        var renames: [String: String] = [:]
        for path in Self.referencedAudioFiles(in: project) where path.hasPrefix("/") {
            let src = URL(fileURLWithPath: path)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: src.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            let name = src.lastPathComponent
            guard Self.isSafeAudioFileName(name) else { continue }
            if src.deletingLastPathComponent().standardizedFileURL.path == destination.standardizedFileURL.path {
                renames[path] = name
                continue
            }
            let existing = destination.appendingPathComponent(name)
            if fm.fileExists(atPath: existing.path), fm.contentsEqual(atPath: src.path, andPath: existing.path) {
                renames[path] = name
                continue
            }
            let target = Self.uniqueFileName(name) { fm.fileExists(atPath: destination.appendingPathComponent($0).path) }
            do {
                try fm.copyItem(at: src, to: destination.appendingPathComponent(target))
            } catch {
                throw ProjectStoreError.fileOperationFailed("could not copy \(path): \(error.localizedDescription)")
            }
            renames[path] = target
        }
        return renames
    }

    static func renamingAudioFiles(in project: Project, _ renames: [String: String]) -> Project {
        var p = project
        for ti in p.tracks.indices {
            for ri in p.tracks[ti].regions.indices {
                p.tracks[ti].regions[ri].content = renamed(p.tracks[ti].regions[ri].content, renames)
                let takes = p.tracks[ti].regions[ri].takes
                if !takes.isEmpty {
                    p.tracks[ti].regions[ri].takes = takes.map { take in
                        var t = take
                        t.content = renamed(take.content, renames)
                        return t
                    }
                }
            }
        }
        return p
    }

    private static func renamed(_ content: RegionContent, _ renames: [String: String]) -> RegionContent {
        guard case let .audio(file, offset) = content, let new = renames[file] else { return content }
        return .audio(file: new, offsetSeconds: offset)
    }

    // MARK: Open

    static func readBundle(_ url: URL) throws -> ProjectStore {
        guard url.isFileURL else { throw ProjectStoreError.notAFileURL(url.absoluteString) }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            throw ProjectStoreError.bundleNotFound(path: url.path)
        }
        let file = url.appendingPathComponent(projectFileName)
        guard let data = fm.contents(atPath: file.path) else {
            throw ProjectStoreError.projectFileMissing(path: url.path)
        }
        let project = repairingBusRouting(try decodeProject(data))
        let store = ProjectStore(project: project)
        store.bundleURL = url
        store.missingAudioFiles = missingAudio(in: project, audioDir: url.appendingPathComponent(audioFolderName))
        return store
    }

    /// Defends against hand-edited or foreign files (the editing API never produces these): sends
    /// to buses that do not exist are dropped together with their send-level lanes, and outputs to
    /// missing buses go back to the master. Applied on open, outside the undo history.
    static func repairingBusRouting(_ project: Project) -> Project {
        let busIDs = Set(project.buses.map(\.id))
        var p = project
        for ti in p.tracks.indices {
            let dropped = Set(p.tracks[ti].sends.filter { !busIDs.contains($0.busID) }.map(\.id))
            if !dropped.isEmpty {
                p.tracks[ti].sends.removeAll { dropped.contains($0.id) }
                p.tracks[ti].automation.removeAll { lane in
                    if case let .sendLevel(sendID) = lane.target { return dropped.contains(sendID) }
                    return false
                }
            }
            if let out = p.tracks[ti].outputBusID, !busIDs.contains(out) { p.tracks[ti].outputBusID = nil }
        }
        return p
    }

    private struct VersionProbe: Decodable { let formatVersion: Int }

    /// Checks the version before decoding the whole document so newer files fail with
    /// `unsupportedFormatVersion` rather than a decoding error.
    static func decodeProject(_ data: Data) throws -> Project {
        let decoder = JSONDecoder()
        let version: Int
        do {
            version = try decoder.decode(VersionProbe.self, from: data).formatVersion
        } catch {
            throw ProjectStoreError.corruptProjectFile(reason: describe(error))
        }
        guard (1...supportedFormatVersion).contains(version) else {
            throw ProjectStoreError.unsupportedFormatVersion(found: version, supported: supportedFormatVersion)
        }
        do {
            return try decoder.decode(Project.self, from: data)
        } catch {
            throw ProjectStoreError.corruptProjectFile(reason: describe(error))
        }
    }

    private static func describe(_ error: Error) -> String {
        guard let e = error as? DecodingError else { return error.localizedDescription }
        switch e {
        case let .keyNotFound(key, ctx): return "missing “\(key.stringValue)” at \(path(ctx))"
        case let .typeMismatch(_, ctx), let .valueNotFound(_, ctx), let .dataCorrupted(ctx):
            return "\(ctx.debugDescription) at \(path(ctx))"
        @unknown default: return e.localizedDescription
        }
    }

    private static func path(_ ctx: DecodingError.Context) -> String {
        ctx.codingPath.isEmpty ? "root" : ctx.codingPath.map(\.stringValue).joined(separator: ".")
    }

    // MARK: Audio references

    /// Unique audio file names referenced by any region or take, in first-use order.
    static func referencedAudioFiles(in project: Project) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for t in project.tracks {
            for r in t.regions {
                for content in [r.content] + r.takes.map(\.content) {
                    if case let .audio(file, _) = content, seen.insert(file).inserted { out.append(file) }
                }
            }
        }
        return out
    }

    /// Unsafe names (paths escaping `audio/`) are always reported missing and never touched.
    static func missingAudio(in project: Project, audioDir: URL) -> [String] {
        referencedAudioFiles(in: project).filter {
            !isSafeAudioFileName($0) || !FileManager.default.fileExists(atPath: audioDir.appendingPathComponent($0).path)
        }
    }

    /// A plain file name inside `audio/`: no separators, no "..", not hidden, not empty.
    static func isSafeAudioFileName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\") && !name.contains("\0")
    }
}
