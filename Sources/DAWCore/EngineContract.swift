import Foundation

// FROZEN CONTRACT v1 — the only surface DAWUI may use to reach audio.
// DAWAudio implements it; DAWUI and tests may use `SilentEngine` as a stand-in.

public struct TransportState: Equatable, Sendable {
    public var isPlaying: Bool
    public var isRecording: Bool
    public var position: Tick
    public var isCycleEnabled: Bool
    public var cycleStart: Tick
    public var cycleEnd: Tick
    public var isMetronomeOn: Bool
    public init() {
        isPlaying = false; isRecording = false; position = 0
        isCycleEnabled = false; cycleStart = 0; cycleEnd = ticksPerQuarter * 16
        isMetronomeOn = false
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
}
