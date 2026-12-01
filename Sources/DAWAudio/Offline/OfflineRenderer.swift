import AVFoundation
import DAWCore

/// Renders a project faster than real time with AVAudioEngine's offline manual rendering mode.
///
/// Uses the same `EngineGraph` as the live engine, so bounces and tests exercise the real
/// signal path (synth, players, effects, mixers).
final class OfflineRenderer {
    static let maximumFrameCount: AVAudioFrameCount = 4096
    /// Frames per render cycle: effect automation is applied once per cycle (≤ 256 frames).
    static let cycleFrames: AVAudioFrameCount = 256
    static let maximumRetries = 100

    let engine = AVAudioEngine()
    let graph: EngineGraph
    /// Frames per render cycle (tests may raise it up to `maximumFrameCount`).
    var cycleFrames = OfflineRenderer.cycleFrames

    /// `inputRings` attaches live-input monitor nodes (tests only; bounces never monitor).
    init(project: Project, bundleURL: URL?, inputRings: SnapshotBox<InputRing>? = nil) throws {
        let sampleRate = project.sampleRate > 0 ? project.sampleRate : 48_000
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else {
            throw EngineError.renderFailed("Unsupported sample rate \(sampleRate)")
        }
        do {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: Self.maximumFrameCount)
        } catch {
            throw EngineError.renderFailed("Manual rendering unavailable: \(error.localizedDescription)")
        }
        graph = EngineGraph(engine: engine, sampleRate: sampleRate, installsMeters: false, inputRings: inputRings)
        graph.apply(project: project, bundleURL: bundleURL)
        if let error = graph.loadErrors.first { throw error }
        do {
            try engine.start()
        } catch {
            throw EngineError.renderFailed("Engine failed to start: \(error.localizedDescription)")
        }
    }

    deinit {
        engine.stop()
        graph.teardown()
    }

    /// Renders the tick range, handing each rendered block to `consume` in order.
    func render(from start: Tick, to end: Tick, settings: TransportSettings = TransportSettings(),
                consume: (AVAudioPCMBuffer) throws -> Void) throws {
        let total = graph.tempo.samples(at: end) - graph.tempo.samples(at: start)
        guard total > 0 else { throw EngineError.renderFailed("Empty render range") }
        let anchor = Int64(engine.manualRenderingSampleTime)
        graph.startTransport(atTick: start, anchor: anchor, settings: settings, horizon: total + 1)
        defer { graph.stopTransport(atTick: start, settings: settings) }

        guard let block = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: Self.maximumFrameCount) else {
            throw EngineError.renderFailed("Could not allocate render buffer")
        }
        var remaining = total
        var retries = 0
        while remaining > 0 {
            let frames = AVAudioFrameCount(min(Int64(min(cycleFrames, Self.maximumFrameCount)), remaining))
            let status: AVAudioEngineManualRenderingStatus
            do {
                status = try engine.renderOffline(frames, to: block)
            } catch {
                throw EngineError.renderFailed(error.localizedDescription)
            }
            switch status {
            case .success:
                retries = 0
                remaining -= Int64(block.frameLength)
                try consume(block)
            case .cannotDoInCurrentContext, .insufficientDataFromInputNode:
                retries += 1
                if retries > Self.maximumRetries { throw EngineError.renderFailed("Renderer stalled") }
            case .error:
                throw EngineError.renderFailed("Offline render error")
            @unknown default:
                throw EngineError.renderFailed("Unknown render status")
            }
        }
    }

    /// Renders the tick range into one buffer (for analysis and tests).
    func renderBuffer(from start: Tick, to end: Tick, settings: TransportSettings = TransportSettings()) throws -> AVAudioPCMBuffer {
        let total = graph.tempo.samples(at: end) - graph.tempo.samples(at: start)
        guard total > 0, let output = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat,
                                                       frameCapacity: AVAudioFrameCount(total)) else {
            throw EngineError.renderFailed("Empty render range")
        }
        try render(from: start, to: end, settings: settings) { block in
            let offset = Int(output.frameLength)
            for channel in 0..<Int(output.format.channelCount) {
                output.floatChannelData![channel].advanced(by: offset)
                    .update(from: block.floatChannelData![channel], count: Int(block.frameLength))
            }
            output.frameLength += block.frameLength
        }
        return output
    }

    /// 24-bit PCM WAV settings.
    static func wavSettings(sampleRate: Double, channels: Int) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatLinearPCM,
         AVSampleRateKey: sampleRate,
         AVNumberOfChannelsKey: channels,
         AVLinearPCMBitDepthKey: 24,
         AVLinearPCMIsFloatKey: false,
         AVLinearPCMIsBigEndianKey: false,
         AVLinearPCMIsNonInterleaved: false]
    }

    /// Bounces the tick range (no metronome, no cycle) to a 24-bit WAV file.
    static func bounce(project: Project, bundleURL: URL?, to url: URL, from start: Tick, to end: Tick) throws {
        guard end > start else { throw EngineError.renderFailed("Bounce range is empty") }
        let renderer = try OfflineRenderer(project: project, bundleURL: bundleURL)
        let format = renderer.engine.manualRenderingFormat
        try? FileManager.default.removeItem(at: url)
        do {
            let file = try AVAudioFile(forWriting: url,
                                       settings: wavSettings(sampleRate: format.sampleRate, channels: Int(format.channelCount)),
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            try renderer.render(from: start, to: end) { try file.write(from: $0) }
        } catch let error as EngineError {
            try? FileManager.default.removeItem(at: url)
            throw error
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw EngineError.renderFailed(error.localizedDescription)
        }
    }
}
