import Foundation

/// Errors thrown by `ProjectStore` persistence and import commands.
public enum ProjectStoreError: Error, Equatable, Sendable, LocalizedError {
    /// The bundle folder does not exist.
    case bundleNotFound(path: String)
    /// The bundle has no `project.json`.
    case projectFileMissing(path: String)
    /// `project.json` is not valid JSON for a project.
    case corruptProjectFile(reason: String)
    /// The file was written by a newer (or invalid) format version.
    case unsupportedFormatVersion(found: Int, supported: Int)
    /// The URL is not a local file URL.
    case notAFileURL(String)
    case trackNotFound(UUID)
    /// Audio can only be imported onto audio tracks.
    case notAnAudioTrack(UUID)
    case audioFileNotFound(path: String)
    /// The file's length could not be determined without AVFoundation (pass the duration).
    case unsupportedAudioFormat(String)
    case invalidDuration(Double)
    /// A file-system operation failed (copy, move, write…).
    case fileOperationFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .bundleNotFound(path): return "The project “\(path)” could not be found."
        case let .projectFileMissing(path): return "“\(path)” is not a SoriDAW project (project.json is missing)."
        case let .corruptProjectFile(reason): return "The project file is damaged: \(reason)"
        case let .unsupportedFormatVersion(found, supported):
            return "This project uses format version \(found); this version of SoriDAW supports up to \(supported)."
        case let .notAFileURL(url): return "“\(url)” is not a local file."
        case .trackNotFound: return "The track no longer exists."
        case .notAnAudioTrack: return "Audio files can only be placed on audio tracks."
        case let .audioFileNotFound(path): return "The audio file “\(path)” could not be found."
        case let .unsupportedAudioFormat(name): return "The length of “\(name)” could not be read. Use WAV, AIFF or CAF (PCM)."
        case let .invalidDuration(d): return "Invalid audio length: \(d) seconds."
        case let .fileOperationFailed(reason): return "A file operation failed: \(reason)"
        }
    }
}
