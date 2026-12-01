import AVFoundation
import DAWCore

/// Resolves region file names and loads them as in-memory buffers in the engine format.
///
/// Files are decoded once (and resampled / up-mixed when needed) and reused until the
/// file on disk changes. Main thread only.
final class AudioFileCache {
    private struct Entry {
        let modified: Date?
        let buffer: AVAudioPCMBuffer
    }

    let format: AVAudioFormat
    private var entries: [String: Entry] = [:]

    init(format: AVAudioFormat) { self.format = format }

    /// Region audio paths are relative to `<bundle>/audio/`. Absolute paths are used as-is,
    /// and unsaved projects resolve against the temporary recordings folder.
    static func resolve(file: String, bundleURL: URL?) -> URL {
        if file.hasPrefix("/") { return URL(fileURLWithPath: file) }
        if let bundleURL { return bundleURL.appendingPathComponent("audio", isDirectory: true).appendingPathComponent(file) }
        return temporaryRecordingsFolder.appendingPathComponent(file)
    }

    static var temporaryRecordingsFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("SoriDAW-Recordings", isDirectory: true)
    }

    func buffer(for url: URL) throws -> AVAudioPCMBuffer {
        let key = url.standardizedFileURL.path
        let modified = (try? FileManager.default.attributesOfItem(atPath: key))?[.modificationDate] as? Date
        if let entry = entries[key], entry.modified == modified { return entry.buffer }
        let buffer = try load(url)
        entries[key] = Entry(modified: modified, buffer: buffer)
        return buffer
    }

    /// Drops decoded files that are no longer referenced.
    func prune(keeping urls: Set<URL>) {
        let keep = Set(urls.map { $0.standardizedFileURL.path })
        entries = entries.filter { keep.contains($0.key) }
    }

    var cachedFileCount: Int { entries.count }

    private func load(_ url: URL) throws -> AVAudioPCMBuffer {
        let name = url.lastPathComponent
        do {
            let file = try AVAudioFile(forReading: url)
            let sourceFormat = file.processingFormat
            guard file.length > 0,
                  let source = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
                throw EngineError.audioFileUnreadable(name)
            }
            try file.read(into: source)
            let resampled = sourceFormat.sampleRate == format.sampleRate && !sourceFormat.isInterleaved
                && sourceFormat.commonFormat == .pcmFormatFloat32
                ? source : try convert(source, channels: sourceFormat.channelCount, name: name)
            return try upmix(resampled, name: name)
        } catch let error as EngineError {
            throw error
        } catch {
            throw EngineError.audioFileUnreadable(name)
        }
    }

    /// Sample-rate / sample-format conversion keeping the channel count.
    private func convert(_ source: AVAudioPCMBuffer, channels: AVAudioChannelCount, name: String) throws -> AVAudioPCMBuffer {
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate,
                                         channels: channels, interleaved: false),
              let converter = AVAudioConverter(from: source.format, to: target) else {
            throw EngineError.audioFileUnreadable(name)
        }
        let ratio = format.sampleRate / source.format.sampleRate
        let capacity = AVAudioFrameCount((Double(source.frameLength) * ratio).rounded(.up)) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            throw EngineError.audioFileUnreadable(name)
        }
        var delivered = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            if delivered {
                inputStatus.pointee = .endOfStream
                return nil
            }
            delivered = true
            inputStatus.pointee = .haveData
            return source
        }
        if status == .error || conversionError != nil { throw EngineError.audioFileUnreadable(name) }
        return output
    }

    /// Produces a stereo buffer in the engine format (mono is duplicated, extra channels dropped).
    private func upmix(_ source: AVAudioPCMBuffer, name: String) throws -> AVAudioPCMBuffer {
        if source.format == format { return source }
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: source.frameLength),
              let input = source.floatChannelData, let destination = output.floatChannelData else {
            throw EngineError.audioFileUnreadable(name)
        }
        output.frameLength = source.frameLength
        let sourceChannels = Int(source.format.channelCount)
        for channel in 0..<Int(format.channelCount) {
            destination[channel].update(from: input[min(channel, sourceChannels - 1)], count: Int(source.frameLength))
        }
        return output
    }
}
