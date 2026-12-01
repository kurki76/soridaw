import AVFoundation
import DAWCore

/// Computes and caches waveform envelopes off the main thread.
///
/// Entries are keyed by the resolved file path and its modification date, so a re-recorded or
/// replaced file is analysed again. Concurrent requests for the same file share one computation.
actor WaveformCache {
    static let framesPerBucket = 256
    static let maximumEntries = 256
    /// Frames read per chunk while analysing (a whole number of buckets).
    static let chunkFrames: AVAudioFrameCount = 256 * 1_024

    private struct Key: Hashable {
        let path: String
        let modified: Date?
    }

    private var entries: [Key: WaveformPeaks] = [:]
    private var pending: [Key: Task<WaveformPeaks?, Never>] = [:]

    func peaks(for url: URL) async -> WaveformPeaks? {
        let path = url.standardizedFileURL.path
        let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        let key = Key(path: path, modified: modified)
        if let cached = entries[key] { return cached }
        if let task = pending[key] { return await task.value }
        let task = Task.detached(priority: .utility) { Self.compute(url: URL(fileURLWithPath: path)) }
        pending[key] = task
        let result = await task.value
        pending[key] = nil
        if let result {
            entries = entries.filter { $0.key.path != path } // older versions of the same file
            if entries.count >= Self.maximumEntries, let victim = entries.keys.first { entries[victim] = nil }
            entries[key] = result
        }
        return result
    }

    var cachedCount: Int { entries.count }

    /// Mono-summed (channel average) min/max per bucket of `framesPerBucket` source frames.
    nonisolated static func compute(url: URL, framesPerBucket: Int = framesPerBucket) -> WaveformPeaks? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let chunk = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunkFrames) else { return nil }
        let bucketCount = Int((file.length + Int64(framesPerBucket) - 1) / Int64(framesPerBucket))
        var minimum = [Float](repeating: 0, count: bucketCount)
        var maximum = [Float](repeating: 0, count: bucketCount)
        let channels = Int(file.processingFormat.channelCount)
        let scale = 1 / Float(max(channels, 1))
        var frameIndex = 0
        while file.framePosition < file.length {
            do { try file.read(into: chunk) } catch { return nil }
            let frames = Int(chunk.frameLength)
            guard frames > 0, let data = chunk.floatChannelData else { break }
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<channels { sum += data[channel][frame] }
                let value = sum * scale
                let bucket = (frameIndex + frame) / framesPerBucket
                if (frameIndex + frame) % framesPerBucket == 0 {
                    minimum[bucket] = value
                    maximum[bucket] = value
                } else {
                    minimum[bucket] = min(minimum[bucket], value)
                    maximum[bucket] = max(maximum[bucket], value)
                }
            }
            frameIndex += frames
        }
        return WaveformPeaks(sampleRate: file.fileFormat.sampleRate, framesPerBucket: framesPerBucket,
                             minimum: minimum, maximum: maximum)
    }

    /// Length in seconds of any file AVAudioFile can decode.
    nonisolated static func duration(of url: URL) throws -> Double {
        do {
            let file = try AVAudioFile(forReading: url)
            guard file.fileFormat.sampleRate > 0 else { throw EngineError.audioFileUnreadable(url.lastPathComponent) }
            return Double(file.length) / file.fileFormat.sampleRate
        } catch let error as EngineError {
            throw error
        } catch {
            throw EngineError.audioFileUnreadable(url.lastPathComponent)
        }
    }
}
