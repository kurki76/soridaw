import AVFoundation
import DAWCore

/// Offline bounces in every `ExportFormat`, optional peak normalisation, and per-track stems.
///
/// Rendering goes through `OfflineRenderer` (the live graph code, no metronome or cycle).
/// Files are written under a temporary name with the format's extension (AVAudioFile picks the
/// container from it) and moved into place when complete, so a failed export leaves nothing behind.
enum Exporter {
    /// Peak level after normalising.
    static let normalizeTargetDB = -0.3
    static let aacBitRateRange = 32...320
    static let aacMaximumSampleRate = 48_000.0
    private static let chunkFrames: AVAudioFrameCount = 4_096

    /// AVAudioFile settings for `format` (throws for unsupported bit depths and AAC rates).
    static func settings(for format: ExportFormat, sampleRate: Double, channels: Int) throws -> [String: Any] {
        func pcm(bits: Int, float: Bool, bigEndian: Bool) -> [String: Any] {
            [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
             AVLinearPCMBitDepthKey: bits, AVLinearPCMIsFloatKey: float, AVLinearPCMIsBigEndianKey: bigEndian,
             AVLinearPCMIsNonInterleaved: false]
        }
        switch format {
        case let .wav(bits) where bits == 16 || bits == 24:
            return pcm(bits: bits, float: false, bigEndian: false)
        case .wav(32):
            return pcm(bits: 32, float: true, bigEndian: false)
        case let .aiff(bits) where bits == 16 || bits == 24:
            return pcm(bits: bits, float: false, bigEndian: true)
        case .caf:
            return pcm(bits: 32, float: true, bigEndian: false)
        case let .m4a(kbps):
            guard sampleRate <= aacMaximumSampleRate else {
                throw EngineError.renderFailed("AAC export supports sample rates up to 48 kHz")
            }
            let rate = min(max(kbps, aacBitRateRange.lowerBound), aacBitRateRange.upperBound)
            return [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
                    AVEncoderBitRateKey: rate * 1_000]
        case let .wav(bits), let .aiff(bits):
            throw EngineError.renderFailed("Unsupported bit depth \(bits) for .\(format.fileExtension)")
        }
    }

    /// Gain that brings `peak` to -0.3 dBFS (1 for silence).
    static func normalizeGain(peak: Float) -> Float {
        peak > 0 ? Float(EffectMapping.decibelsToGain(normalizeTargetDB)) / peak : 1
    }

    /// Bounces the tick range of `project` to `url`.
    static func bounce(project: Project, bundleURL: URL?, to url: URL, from start: Tick, to end: Tick,
                       format: ExportFormat, normalize: Bool) throws {
        guard end > start else { throw EngineError.renderFailed("Bounce range is empty") }
        let renderer = try OfflineRenderer(project: project, bundleURL: bundleURL)
        let renderFormat = renderer.engine.manualRenderingFormat
        let settings = try settings(for: format, sampleRate: renderFormat.sampleRate, channels: Int(renderFormat.channelCount))
        let fileManager = FileManager.default
        let staging = url.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).\(format.fileExtension)")
        var scratch: URL?
        defer {
            try? fileManager.removeItem(at: staging)
            if let scratch { try? fileManager.removeItem(at: scratch) }
        }
        do {
            if normalize {
                // Pass 1: render to a float scratch file and measure the peak; pass 2: scale into the target.
                let scratchURL = fileManager.temporaryDirectory.appendingPathComponent("SoriDAW-\(UUID().uuidString).caf")
                scratch = scratchURL
                let scratchSettings = try self.settings(for: .caf, sampleRate: renderFormat.sampleRate,
                                                        channels: Int(renderFormat.channelCount))
                let peak = try write(renderer, from: start, to: end, into: scratchURL, settings: scratchSettings)
                try copy(from: scratchURL, to: staging, settings: settings, gain: normalizeGain(peak: peak))
            } else {
                try write(renderer, from: start, to: end, into: staging, settings: settings)
            }
            if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) }
            try fileManager.moveItem(at: staging, to: url)
        } catch let error as EngineError {
            throw error
        } catch {
            throw EngineError.renderFailed(error.localizedDescription)
        }
    }

    /// One file per track, each rendered with only that track (its strip, its output bus and the
    /// buses it sends to, then the master). Returns the written files keyed by track id.
    static func stems(project: Project, bundleURL: URL?, folder: URL, trackIDs: [UUID], from start: Tick, to end: Tick,
                      format: ExportFormat) throws -> [UUID: URL] {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw EngineError.renderFailed("Could not create stem folder: \(error.localizedDescription)")
        }
        var usedNames = Set<String>()
        var written: [UUID: URL] = [:]
        for id in trackIDs {
            guard var track = project.tracks.first(where: { $0.id == id }) else { continue }
            track.isSoloed = false
            var single = project
            single.tracks = [track]
            let name = uniqueName(fileName(track.name), used: &usedNames)
            let url = folder.appendingPathComponent(name).appendingPathExtension(format.fileExtension)
            try bounce(project: single, bundleURL: bundleURL, to: url, from: start, to: end, format: format, normalize: false)
            written[id] = url
        }
        return written
    }

    /// A file-system-safe version of a track name.
    static func fileName(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\\0").union(.controlCharacters)
        let cleaned = String(name.unicodeScalars.map { forbidden.contains($0) ? "_" : Character($0) })
            .trimmingCharacters(in: .whitespaces)
        let safe = cleaned.hasPrefix(".") ? "_" + cleaned.dropFirst() : cleaned
        return safe.isEmpty ? "Track" : String(safe.prefix(100))
    }

    private static func uniqueName(_ base: String, used: inout Set<String>) -> String {
        var candidate = base
        var number = 2
        while used.contains(candidate.lowercased()) {
            candidate = "\(base) \(number)"
            number += 1
        }
        used.insert(candidate.lowercased())
        return candidate
    }

    /// Renders into a new file (closed on return). Returns the peak sample.
    @discardableResult
    private static func write(_ renderer: OfflineRenderer, from start: Tick, to end: Tick, into url: URL,
                              settings: [String: Any]) throws -> Float {
        let file = try AudioFileSink(url: url, settings: settings, processingFormat: renderer.engine.manualRenderingFormat)
        var peak: Float = 0
        try renderer.render(from: start, to: end) { block in
            peak = max(peak, Self.peak(of: block))
            try file.write(from: block)
        }
        return peak
    }

    private static func peak(of buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData else { return 0 }
        var peak: Float = 0
        for channel in 0..<Int(buffer.format.channelCount) {
            for frame in 0..<Int(buffer.frameLength) { peak = max(peak, abs(data[channel][frame])) }
        }
        return peak
    }

    /// Copies a float file into a new file with `settings`, scaled by `gain`.
    private static func copy(from source: URL, to destination: URL, settings: [String: Any], gain: Float) throws {
        let input = try AVAudioFile(forReading: source, commonFormat: .pcmFormatFloat32, interleaved: false)
        let output = try AudioFileSink(url: destination, settings: settings, processingFormat: input.processingFormat)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: chunkFrames) else {
            throw EngineError.renderFailed("Could not allocate export buffer")
        }
        while input.framePosition < input.length {
            try input.read(into: buffer, frameCount: min(chunkFrames, AVAudioFrameCount(input.length - input.framePosition)))
            if buffer.frameLength == 0 { break }
            if gain != 1, let data = buffer.floatChannelData {
                for channel in 0..<Int(buffer.format.channelCount) {
                    for frame in 0..<Int(buffer.frameLength) { data[channel][frame] *= gain }
                }
            }
            try output.write(from: buffer)
        }
    }
}

/// Writes float buffers to a file. AVAudioFile picks the container from the extension but
/// writes AIFF-C for `.aiff`, so plain AIFF goes through ExtAudioFile.
final class AudioFileSink {
    private var file: AVAudioFile?
    private var extFile: ExtAudioFileRef?

    init(url: URL, settings: [String: Any], processingFormat: AVAudioFormat) throws {
        guard url.pathExtension.lowercased() == "aiff" else {
            file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            return
        }
        guard let fileFormat = AVAudioFormat(settings: settings) else {
            throw EngineError.renderFailed("Unsupported AIFF settings")
        }
        var description = fileFormat.streamDescription.pointee
        var ref: ExtAudioFileRef?
        var status = ExtAudioFileCreateWithURL(url as CFURL, kAudioFileAIFFType, &description, nil,
                                               AudioFileFlags.eraseFile.rawValue, &ref)
        guard status == noErr, let ref else { throw EngineError.renderFailed("Could not create AIFF file (\(status))") }
        extFile = ref
        var client = processingFormat.streamDescription.pointee
        status = ExtAudioFileSetProperty(ref, kExtAudioFileProperty_ClientDataFormat,
                                         UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client)
        guard status == noErr else { throw EngineError.renderFailed("Could not set AIFF client format (\(status))") }
    }

    deinit { if let extFile { ExtAudioFileDispose(extFile) } }

    func write(from buffer: AVAudioPCMBuffer) throws {
        if let file { return try file.write(from: buffer) }
        guard let extFile else { return }
        let status = ExtAudioFileWrite(extFile, buffer.frameLength, buffer.audioBufferList)
        guard status == noErr else { throw EngineError.renderFailed("AIFF write failed (\(status))") }
    }
}
