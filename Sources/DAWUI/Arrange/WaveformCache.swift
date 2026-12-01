import DAWCore
import Observation

/// Waveform envelopes for audio files, fetched asynchronously from the engine and kept per window.
/// Files the engine cannot read stay uncached (drawn as a placeholder); they are asked for again only
/// when the caller requests a new batch (the project's file set changed), never on every redraw.
@MainActor
@Observable
final class WaveformCache {
    private(set) var peaks: [String: WaveformPeaks] = [:]
    @ObservationIgnored private var inFlight: Set<String> = []
    /// Bumped by `reset()` so results of requests started before it are dropped.
    @ObservationIgnored private var generation = 0

    /// Requests every file that is neither cached nor already being fetched.
    func request(_ files: Set<String>, from engine: any AudioEngineControlling) {
        for file in files where peaks[file] == nil && !inFlight.contains(file) {
            inFlight.insert(file)
            let generation = generation
            Task { @MainActor [weak self] in
                let result = await engine.waveformPeaks(file: file)
                guard let self, self.generation == generation else { return }
                self.inFlight.remove(file)
                if let result, !result.minimum.isEmpty, !result.maximum.isEmpty, result.sampleRate > 0 {
                    self.peaks[file] = result
                }
            }
        }
    }

    /// Forgets everything (e.g. another project was opened: the same file name may be a different file).
    func reset() {
        generation += 1
        peaks = [:]
        inFlight = []
    }

    /// Audio file names referenced by the project's regions.
    static func audioFiles(in project: Project) -> Set<String> {
        var files = Set<String>()
        for t in project.tracks where t.kind == .audio {
            for r in t.regions { if case let .audio(file, _) = r.content { files.insert(file) } }
        }
        return files
    }
}

/// Maps a horizontal pixel span of a region to min/max sample values from `WaveformPeaks`.
struct WaveformSampler {
    let peaks: WaveformPeaks
    /// Bucket reads per column are capped; beyond this the range is sampled with a stride.
    static let maxBucketsPerColumn = 64

    /// Bucket index (fractional) at `seconds` into the file.
    func bucket(atSeconds seconds: Double) -> Double {
        seconds * peaks.sampleRate / Double(max(1, peaks.framesPerBucket))
    }

    /// (min, max) over the file time range [t0, t1), or nil when the range is outside the file.
    func range(from t0: Double, to t1: Double) -> (min: Float, max: Float)? {
        let count = peaks.maximum.count
        guard count > 0, t1 > t0 else { return nil }
        let b0 = Int(bucket(atSeconds: t0).rounded(.down))
        let b1 = max(b0 + 1, Int(bucket(atSeconds: t1).rounded(.up)))
        let lo = max(0, b0), hi = min(count, b1)
        guard lo < hi else { return nil }
        let stride = max(1, (hi - lo) / Self.maxBucketsPerColumn)
        var mn = Float.greatestFiniteMagnitude, mx = -Float.greatestFiniteMagnitude
        var i = lo
        while i < hi {
            if i < peaks.minimum.count { mn = min(mn, peaks.minimum[i]) }
            mx = max(mx, peaks.maximum[i])
            i += stride
        }
        return (mn == .greatestFiniteMagnitude ? -mx : mn, mx)
    }
}
