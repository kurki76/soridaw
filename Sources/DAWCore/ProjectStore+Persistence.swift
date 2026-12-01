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
        guard url.isFileURL else { throw ProjectStoreError.notAFileURL(url.absoluteString) }
        let fm = FileManager.default
        let audioDir = url.appendingPathComponent(Self.audioFolderName, isDirectory: true)
        do {
            try fm.createDirectory(at: audioDir, withIntermediateDirectories: true)
        } catch {
            throw ProjectStoreError.fileOperationFailed("could not create \(audioDir.path): \(error.localizedDescription)")
        }

        if let staging = stagingBundleURL, staging.standardizedFileURL != url.standardizedFileURL {
            try moveContents(of: staging.appendingPathComponent(Self.audioFolderName), to: audioDir)
        }
        if let previous = bundleURL, previous.standardizedFileURL != url.standardizedFileURL {
            try copyReferencedAudio(from: previous.appendingPathComponent(Self.audioFolderName), to: audioDir)
        }

        var toWrite = project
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
        missingAudioFiles = Self.missingAudio(in: project, audioDir: audioDir)
    }

    /// Moves every file from the staging audio folder (a missing folder is fine).
    private func moveContents(of source: URL, to destination: URL) throws {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: source.path) else { return }
        for name in names {
            let dst = destination.appendingPathComponent(name)
            if fm.fileExists(atPath: dst.path) { continue }
            do {
                try fm.moveItem(at: source.appendingPathComponent(name), to: dst)
            } catch {
                throw ProjectStoreError.fileOperationFailed("could not move \(name): \(error.localizedDescription)")
            }
        }
    }

    /// "Save As": copies audio the project references from the old bundle. Missing sources
    /// are skipped and reported through `missingAudioFiles`.
    private func copyReferencedAudio(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        for name in Self.referencedAudioFiles(in: project) {
            let src = source.appendingPathComponent(name), dst = destination.appendingPathComponent(name)
            guard fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) else { continue }
            do {
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: src, to: dst)
            } catch {
                throw ProjectStoreError.fileOperationFailed("could not copy \(name): \(error.localizedDescription)")
            }
        }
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
        let project = try decodeProject(data)
        let store = ProjectStore(project: project)
        store.bundleURL = url
        store.missingAudioFiles = missingAudio(in: project, audioDir: url.appendingPathComponent(audioFolderName))
        return store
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

    /// Unique audio file names referenced by any region, in first-use order.
    static func referencedAudioFiles(in project: Project) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for t in project.tracks {
            for r in t.regions {
                if case let .audio(file, _) = r.content, seen.insert(file).inserted { out.append(file) }
            }
        }
        return out
    }

    static func missingAudio(in project: Project, audioDir: URL) -> [String] {
        referencedAudioFiles(in: project).filter {
            !FileManager.default.fileExists(atPath: audioDir.appendingPathComponent($0).path)
        }
    }
}
