import Foundation

// Audio import: copies the file into `<workingBundleURL>/audio/` and adds a region.

extension ProjectStore {
    /// Longest file accepted by `importAudio` (24 h); guards tick conversion against absurd headers.
    public static let maxImportDurationSeconds: Double = 24 * 60 * 60

    /// Imports an audio file, reading its length from the header (WAV/AIFF/CAF PCM).
    /// Use the `durationSeconds:` overload for formats `AudioFileInfo` cannot read.
    /// - Returns: the new region's id.
    @discardableResult
    public func importAudio(from url: URL, toTrack trackID: UUID, at tick: Tick) throws -> UUID {
        try validateImport(url, trackID: trackID)
        guard let seconds = AudioFileInfo.duration(of: url) else {
            throw ProjectStoreError.unsupportedAudioFormat(url.lastPathComponent)
        }
        return try importAudio(from: url, toTrack: trackID, at: tick, durationSeconds: seconds)
    }

    /// Imports an audio file whose length the caller already knows (e.g. from AVAudioFile).
    /// The file is copied into the bundle's `audio/` folder (the staging folder before the
    /// first save) under a unique name; the region is named after the file.
    @discardableResult
    public func importAudio(from url: URL, toTrack trackID: UUID, at tick: Tick,
                            durationSeconds: Double) throws -> UUID {
        try validateImport(url, trackID: trackID)
        guard durationSeconds.isFinite, durationSeconds > 0, durationSeconds <= Self.maxImportDurationSeconds else {
            throw ProjectStoreError.invalidDuration(durationSeconds)
        }
        let fileName = try copyIntoAudioFolder(url)
        let start = clampTimeline(tick)
        let end = project.tick(at: project.seconds(at: start) + durationSeconds)
        let region = Region(name: url.deletingPathExtension().lastPathComponent,
                            start: start,
                            length: min(max(1, end - start), maxTimelineTick),
                            content: .audio(file: fileName, offsetSeconds: 0))
        addRegion(region, toTrack: trackID)
        return region.id
    }

    private func validateImport(_ url: URL, trackID: UUID) throws {
        guard url.isFileURL else { throw ProjectStoreError.notAFileURL(url.absoluteString) }
        guard let track = track(id: trackID) else { throw ProjectStoreError.trackNotFound(trackID) }
        guard track.kind == .audio else { throw ProjectStoreError.notAnAudioTrack(trackID) }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
            throw ProjectStoreError.audioFileNotFound(path: url.path)
        }
    }

    /// Copies `url` into the audio folder and returns the stored file name.
    /// A file that already lives in the audio folder is reused rather than duplicated.
    private func copyIntoAudioFolder(_ url: URL) throws -> String {
        let fm = FileManager.default
        let dir = audioDirectoryURL
        if url.deletingLastPathComponent().standardizedFileURL.path == dir.standardizedFileURL.path {
            return url.lastPathComponent
        }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let name = Self.uniqueFileName(url.lastPathComponent) { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
            try fm.copyItem(at: url, to: dir.appendingPathComponent(name))
            return name
        } catch {
            throw ProjectStoreError.fileOperationFailed("could not copy \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// "Take.wav" → "Take 2.wav", "Take 3.wav"… until `exists` is false.
    static func uniqueFileName(_ name: String, exists: (String) -> Bool) -> String {
        guard exists(name) else { return name }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            if !exists(candidate) { return candidate }
            n += 1
        }
    }
}
