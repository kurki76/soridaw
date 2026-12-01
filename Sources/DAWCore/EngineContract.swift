import Foundation

// FROZEN CONTRACT v3 — the only surface DAWUI may use to reach audio.
// DAWAudio implements it; DAWUI and tests may use `SilentEngine` as a stand-in.

public struct TransportState: Equatable, Sendable {
    public var isPlaying: Bool
    public var isRecording: Bool
    public var position: Tick
    public var isCycleEnabled: Bool
    public var cycleStart: Tick
    public var cycleEnd: Tick
    public var isMetronomeOn: Bool
    /// v2: true while the count-in plays before recording; `position` stays at the record start.
    public var isCountingIn: Bool
    /// v3: when enabled, recording only captures between `punchStart` and `punchEnd`.
    public var isPunchEnabled: Bool
    public var punchStart: Tick
    public var punchEnd: Tick
    public init() {
        isPlaying = false; isRecording = false; position = 0
        isCycleEnabled = false; cycleStart = 0; cycleEnd = ticksPerQuarter * 16
        isMetronomeOn = false; isCountingIn = false
        isPunchEnabled = false; punchStart = 0; punchEnd = ticksPerQuarter * 16
    }
}

public struct MeterLevel: Equatable, Sendable {
    public var peakLeft: Float     // linear 0...1+
    public var peakRight: Float
    public init(peakLeft: Float = 0, peakRight: Float = 0) { self.peakLeft = peakLeft; self.peakRight = peakRight }
}

public enum EngineError: Error, Sendable {
    case microphonePermissionDenied
    case audioFileUnreadable(String)
    case renderFailed(String)
    case noArmedTrack
    /// v2: the selected input device disappeared or cannot be opened.
    case inputDeviceUnavailable(String)
}

/// v3: file format for bounces and stems (Apple encoders only).
public enum ExportFormat: Hashable, Sendable {
    case wav(bitDepth: Int)        // 16, 24 or 32 (float)
    case aiff(bitDepth: Int)       // 16 or 24
    case caf                       // 32-bit float
    case m4a(kilobitsPerSecond: Int) // AAC, e.g. 256
    public var fileExtension: String {
        switch self {
        case .wav: "wav"
        case .aiff: "aiff"
        case .caf: "caf"
        case .m4a: "m4a"
        }
    }
}

/// v2: an audio input device.
public struct AudioInputDevice: Equatable, Hashable, Identifiable, Sendable {
    /// Stable device UID.
    public var id: String
    public var name: String
    public var channelCount: Int
    public init(id: String, name: String, channelCount: Int) {
        self.id = id; self.name = name; self.channelCount = channelCount
    }
}

/// v2: min/max envelope of an audio file, mono-summed, for drawing waveforms.
public struct WaveformPeaks: Equatable, Sendable {
    public var sampleRate: Double
    /// Source frames covered by each bucket.
    public var framesPerBucket: Int
    public var minimum: [Float]
    public var maximum: [Float]
    public init(sampleRate: Double, framesPerBucket: Int, minimum: [Float], maximum: [Float]) {
        self.sampleRate = sampleRate; self.framesPerBucket = framesPerBucket
        self.minimum = minimum; self.maximum = maximum
    }
    public var durationSeconds: Double { Double(minimum.count * framesPerBucket) / sampleRate }
}

@MainActor
public protocol AudioEngineControlling: AnyObject {
    /// Latest transport state. UI polls this from a display-linked timer (~30 Hz).
    var transport: TransportState { get }

    /// Called whenever the project changes. The engine diffs and rebuilds its graph.
    /// `bundleURL` is the project bundle used to resolve audio file paths (nil = unsaved).
    func load(project: Project, bundleURL: URL?)

    func play()
    func stop()
    func seek(to tick: Tick)
    func setCycle(enabled: Bool, start: Tick, end: Tick)
    func setMetronome(_ on: Bool)

    /// Starts recording into every record-armed track. Audio tracks capture the input
    /// device into `<bundle>/audio/`; instrument tracks capture `noteOn/noteOff` calls.
    func startRecording() throws
    /// Stops recording and returns the new regions keyed by track id. Caller inserts them.
    func stopRecording() -> [UUID: Region]

    /// Live note input (on-screen keyboard, piano-roll audition, MIDI device).
    func noteOn(trackID: UUID, pitch: UInt8, velocity: UInt8)
    func noteOff(trackID: UUID, pitch: UInt8)

    /// Meter for a track id, or nil for the master bus.
    func meter(for trackID: UUID?) -> MeterLevel

    /// Offline bounce of the tick range to a 24-bit WAV file.
    func bounce(to url: URL, from start: Tick, to end: Tick) async throws

    // MARK: v2

    /// Available input devices (refreshed when devices change).
    var inputDevices: [AudioInputDevice] { get }
    /// Device used for recording/monitoring; nil = system default input.
    var selectedInputDeviceID: String? { get }
    /// Selects the input device (nil = follow the system default). Throws `inputDeviceUnavailable`.
    func selectInputDevice(id: String?) throws
    /// Waveform envelope for a region's audio file (`RegionContent.audio(file:)` naming rules).
    /// Cached; nil when the file cannot be read.
    func waveformPeaks(file: String) async -> WaveformPeaks?
    /// Duration of any audio file the engine can decode (for importing formats DAWCore cannot parse).
    func audioFileDuration(at url: URL) throws -> Double

    // MARK: v3

    /// Punch recording range (see `TransportState.isPunchEnabled`).
    func setPunch(enabled: Bool, start: Tick, end: Tick)
    /// Live MIDI controller input (MIDI device, on-screen controls). Recorded into
    /// `Region.midiControllers` like notes when the track is recording.
    func controlChange(trackID: UUID, kind: MIDIControlEvent.Kind, value: Double)
    /// Offline bounce in the given format; `normalize` scales the peak to -0.3 dBFS.
    func bounce(to url: URL, from start: Tick, to end: Tick, format: ExportFormat, normalize: Bool) async throws
    /// One file per track (`<folder>/<track name>.<ext>`), each with the track's own strip and sends' buses muted.
    /// Returns the written file URLs keyed by track id.
    func bounceStems(to folder: URL, trackIDs: [UUID], from start: Tick, to end: Tick,
                     format: ExportFormat) async throws -> [UUID: URL]
}

/// Temporary v3 defaults so every conformer still compiles while audio-engine implements them.
/// TODO(M3, audio-engine): implement in `LiveAudioEngine`; lead deletes this extension afterwards.
public extension AudioEngineControlling {
    func setPunch(enabled: Bool, start: Tick, end: Tick) {}
    func controlChange(trackID: UUID, kind: MIDIControlEvent.Kind, value: Double) {}
    func bounce(to url: URL, from start: Tick, to end: Tick, format: ExportFormat, normalize: Bool) async throws {
        guard case .wav(24) = format, !normalize else {
            throw EngineError.renderFailed("Export format not implemented yet")
        }
        try await bounce(to: url, from: start, to: end)
    }
    func bounceStems(to folder: URL, trackIDs: [UUID], from start: Tick, to end: Tick,
                     format: ExportFormat) async throws -> [UUID: URL] {
        throw EngineError.renderFailed("Stem export not implemented yet")
    }
}

/// No-op engine for previews and tests.
@MainActor
public final class SilentEngine: AudioEngineControlling {
    public private(set) var transport = TransportState()
    public init() {}
    public func load(project: Project, bundleURL: URL?) {}
    public func play() { transport.isPlaying = true }
    public func stop() { transport.isPlaying = false; transport.isRecording = false }
    public func seek(to tick: Tick) { transport.position = max(0, tick) }
    public func setCycle(enabled: Bool, start: Tick, end: Tick) {
        transport.isCycleEnabled = enabled; transport.cycleStart = start; transport.cycleEnd = end
    }
    public func setMetronome(_ on: Bool) { transport.isMetronomeOn = on }
    public func startRecording() throws { transport.isRecording = true; transport.isPlaying = true }
    public func stopRecording() -> [UUID: Region] { stop(); return [:] }
    public func noteOn(trackID: UUID, pitch: UInt8, velocity: UInt8) {}
    public func noteOff(trackID: UUID, pitch: UInt8) {}
    public func meter(for trackID: UUID?) -> MeterLevel { MeterLevel() }
    public func bounce(to url: URL, from start: Tick, to end: Tick) async throws {}
    public var inputDevices: [AudioInputDevice] { [] }
    public var selectedInputDeviceID: String? { nil }
    public func selectInputDevice(id: String?) throws {}
    public func waveformPeaks(file: String) async -> WaveformPeaks? { nil }
    public func audioFileDuration(at url: URL) throws -> Double {
        throw EngineError.audioFileUnreadable(url.lastPathComponent)
    }
}
