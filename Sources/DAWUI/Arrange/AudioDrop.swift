import CoreGraphics
import DAWCore
import Foundation

/// Where audio files dropped from Finder land, and the import itself.
/// Target resolution is pure so it can be tested; `perform` makes one undo step.
enum AudioDrop {
    struct Target: Equatable {
        /// Existing audio track under the drop point, or nil when a new audio track is needed.
        var trackIndex: Int?
        /// Index a new audio track is inserted at (below the lane under the pointer, or at the end).
        var newTrackIndex: Int
        /// Snapped timeline position of the first file.
        var tick: Tick
    }

    /// - Parameters:
    ///   - point: drop location in content space (viewport point + scroll offsets).
    ///   - bypassSnap: ⌘ held — place at the exact pointer position.
    static func target(at point: CGPoint, in project: Project, scale: TimelineScale, lanes: LaneLayout,
                       snap: SnapGrid, bypassSnap: Bool = false) -> Target {
        let tick = max(0, snap.snap(max(0, scale.tick(point.x)), project.timeSignature, bypass: bypassSnap))
        guard let ti = lanes.trackIndex(atY: point.y), project.tracks.indices.contains(ti) else {
            return Target(trackIndex: nil, newTrackIndex: project.tracks.count, tick: tick)
        }
        if project.tracks[ti].kind == .audio { return Target(trackIndex: ti, newTrackIndex: ti + 1, tick: tick) }
        return Target(trackIndex: nil, newTrackIndex: ti + 1, tick: tick)
    }

    /// Imports `urls` one after another on the target track (creating an audio track when needed),
    /// as one undo step. Lengths come from the file header (WAV/AIFF/CAF) or, for other formats,
    /// from `engine.audioFileDuration(at:)`. Nothing changes if no file could be imported.
    /// - Returns: user-facing messages for files that failed.
    @MainActor
    static func perform(_ urls: [URL], at target: Target, store: ProjectStore,
                        engine: any AudioEngineControlling) -> [String] {
        guard !urls.isEmpty else { return [] }
        store.beginGesture(urls.count == 1 ? "Import Audio File" : "Import Audio Files")
        let trackID: UUID
        if let ti = target.trackIndex, store.project.tracks.indices.contains(ti) {
            trackID = store.project.tracks[ti].id
        } else {
            trackID = store.addTrack(kind: .audio)
            store.moveTrack(id: trackID, to: target.newTrackIndex)
        }
        var tick = target.tick
        var imported: [UUID] = []
        var failures: [String] = []
        for url in urls {
            do {
                let id = try importFile(url, trackID: trackID, at: tick, store: store, engine: engine)
                imported.append(id)
                if let r = store.region(id: id)?.region { tick = r.start + r.length }
            } catch {
                failures.append("\(url.lastPathComponent): \(message(for: error))")
            }
        }
        if imported.isEmpty {
            store.cancelGesture()
        } else {
            store.endGesture()
            store.selection = Selection(trackID: trackID, regionIDs: Set(imported))
        }
        return failures
    }

    @MainActor
    private static func importFile(_ url: URL, trackID: UUID, at tick: Tick, store: ProjectStore,
                                   engine: any AudioEngineControlling) throws -> UUID {
        do {
            return try store.importAudio(from: url, toTrack: trackID, at: tick)
        } catch ProjectStoreError.unsupportedAudioFormat {
            // DAWCore reads PCM headers only; the engine can decode compressed formats.
            let seconds = try engine.audioFileDuration(at: url)
            return try store.importAudio(from: url, toTrack: trackID, at: tick, durationSeconds: seconds)
        }
    }

    static func message(for error: Error) -> String {
        switch error {
        case EngineError.audioFileUnreadable:
            return "읽을 수 없는 오디오 파일입니다(지원하지 않는 형식일 수 있습니다)."
        case ProjectStoreError.audioFileNotFound:
            return "파일을 찾을 수 없습니다."
        case ProjectStoreError.invalidDuration:
            return "오디오 길이가 올바르지 않습니다."
        default:
            return error.localizedDescription
        }
    }

    /// Alert text for failed files.
    static func failureSummary(_ failures: [String]) -> String {
        "다음 파일을 가져오지 못했습니다.\n" + failures.joined(separator: "\n")
    }
}
