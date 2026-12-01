import Foundation

// FROZEN CONTRACT v2 — shared by every agent. v2 only adds fields; v1 files still decode.
// Change only through the lead (main) workspace; see AGENTS.md.

/// Musical time in ticks. 960 ticks per quarter note.
public typealias Tick = Int64
public let ticksPerQuarter: Tick = 960

public struct TimeSignature: Codable, Hashable, Sendable {
    public var numerator: Int
    public var denominator: Int
    public init(numerator: Int = 4, denominator: Int = 4) {
        self.numerator = numerator
        self.denominator = denominator
    }
}

public struct MIDINote: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var pitch: UInt8        // 0...127
    public var velocity: UInt8     // 1...127
    public var start: Tick         // relative to region start
    public var length: Tick
    public init(id: UUID = UUID(), pitch: UInt8, velocity: UInt8 = 100, start: Tick, length: Tick) {
        self.id = id; self.pitch = pitch; self.velocity = velocity; self.start = start; self.length = length
    }
}

public enum RegionContent: Codable, Hashable, Sendable {
    /// Audio file path relative to the project bundle's `audio/` folder.
    /// `offsetSeconds` is where playback starts inside the file.
    case audio(file: String, offsetSeconds: Double)
    case midi(notes: [MIDINote])
}

public struct Region: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var start: Tick         // position on the timeline
    public var length: Tick
    public var content: RegionContent
    public var isMuted: Bool
    public init(id: UUID = UUID(), name: String, start: Tick, length: Tick, content: RegionContent, isMuted: Bool = false) {
        self.id = id; self.name = name; self.start = start; self.length = length
        self.content = content; self.isMuted = isMuted
    }

    // v2 (optional in JSON so v1 files decode).
    private var storedFadeIn: Double?
    private var storedFadeOut: Double?

    enum CodingKeys: String, CodingKey {
        case id, name, start, length, content, isMuted
        case storedFadeIn = "fadeInSeconds", storedFadeOut = "fadeOutSeconds"
    }
}

public extension Region {
    /// Audio regions only: linear fade-in length in seconds from the region start (0 = none).
    var fadeInSeconds: Double {
        get { storedFadeIn ?? 0 }
        set { storedFadeIn = newValue > 0 ? newValue : nil }
    }
    /// Audio regions only: linear fade-out length in seconds before the region end (0 = none).
    var fadeOutSeconds: Double {
        get { storedFadeOut ?? 0 }
        set { storedFadeOut = newValue > 0 ? newValue : nil }
    }
}

public enum TrackKind: String, Codable, Sendable { case audio, instrument }

public enum EffectKind: String, Codable, CaseIterable, Sendable { case eq, compressor, delay, reverb, distortion }

public struct EffectSlot: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var kind: EffectKind
    public var isBypassed: Bool
    /// Normalised 0...1 parameters keyed by name (documented per kind in docs/ARCHITECTURE.md).
    public var parameters: [String: Double]
    public init(id: UUID = UUID(), kind: EffectKind, isBypassed: Bool = false, parameters: [String: Double] = [:]) {
        self.id = id; self.kind = kind; self.isBypassed = isBypassed; self.parameters = parameters
    }
}

public struct SynthPatch: Codable, Hashable, Sendable {
    public enum Waveform: String, Codable, CaseIterable, Sendable { case sine, saw, square, triangle }
    public var waveform: Waveform
    public var attack: Double      // seconds
    public var decay: Double
    public var sustain: Double     // 0...1
    public var release: Double
    public var cutoff: Double      // Hz
    public init(waveform: Waveform = .saw, attack: Double = 0.005, decay: Double = 0.15,
                sustain: Double = 0.7, release: Double = 0.25, cutoff: Double = 8000) {
        self.waveform = waveform; self.attack = attack; self.decay = decay
        self.sustain = sustain; self.release = release; self.cutoff = cutoff
    }
}

public struct Track: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: TrackKind
    public var colorIndex: Int
    public var volume: Double      // linear gain 0...2 (1 = unity)
    public var pan: Double         // -1...1
    public var isMuted: Bool
    public var isSoloed: Bool
    public var isRecordArmed: Bool
    public var regions: [Region]
    public var effects: [EffectSlot]
    public var synth: SynthPatch?  // instrument tracks only
    public init(id: UUID = UUID(), name: String, kind: TrackKind, colorIndex: Int = 0) {
        self.id = id; self.name = name; self.kind = kind; self.colorIndex = colorIndex
        self.volume = 1; self.pan = 0
        self.isMuted = false; self.isSoloed = false; self.isRecordArmed = false
        self.regions = []; self.effects = []
        self.synth = kind == .instrument ? SynthPatch() : nil
    }

    // v2 (optional in JSON so v1 files decode).
    private var storedInput: TrackInput?
    private var storedMonitoring: Bool?

    enum CodingKeys: String, CodingKey {
        case id, name, kind, colorIndex, volume, pan, isMuted, isSoloed, isRecordArmed, regions, effects, synth
        case storedInput = "input", storedMonitoring = "isInputMonitored"
    }
}

/// Which channels of the selected input device an audio track records.
public struct TrackInput: Codable, Hashable, Sendable {
    /// 0-based first channel on the input device.
    public var firstChannel: Int
    /// true = record `firstChannel` and `firstChannel + 1` as stereo; false = mono from `firstChannel`.
    public var isStereo: Bool
    public init(firstChannel: Int = 0, isStereo: Bool = false) {
        self.firstChannel = firstChannel; self.isStereo = isStereo
    }
}

public extension Track {
    /// Audio tracks only. Default: mono from channel 1 (index 0).
    var input: TrackInput {
        get { storedInput ?? TrackInput() }
        set { storedInput = newValue }
    }
    /// Audio tracks only: route live input through this track's strip while it is record-armed.
    var isInputMonitored: Bool {
        get { storedMonitoring ?? false }
        set { storedMonitoring = newValue ? true : nil }
    }
}

public struct Project: Codable, Hashable, Sendable {
    public var formatVersion: Int
    public var name: String
    public var tempoBPM: Double
    public var timeSignature: TimeSignature
    public var sampleRate: Double
    public var masterVolume: Double
    public var tracks: [Track]
    public init(name: String = "Untitled", tempoBPM: Double = 120) {
        self.formatVersion = 1; self.name = name; self.tempoBPM = tempoBPM
        self.timeSignature = TimeSignature(); self.sampleRate = 48_000
        self.masterVolume = 1; self.tracks = []
    }

    // v2 (optional in JSON so v1 files decode).
    private var storedMarkers: [Marker]?
    private var storedCountInBars: Int?

    enum CodingKeys: String, CodingKey {
        case formatVersion, name, tempoBPM, timeSignature, sampleRate, masterVolume, tracks
        case storedMarkers = "markers", storedCountInBars = "countInBars"
    }
}

/// A named position on the timeline.
public struct Marker: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var tick: Tick
    public init(id: UUID = UUID(), name: String, tick: Tick) {
        self.id = id; self.name = name; self.tick = tick
    }
}

public extension Project {
    /// Markers sorted by the caller as needed (stored in insertion order).
    var markers: [Marker] {
        get { storedMarkers ?? [] }
        set { storedMarkers = newValue.isEmpty ? nil : newValue }
    }
    /// Bars of metronome count-in before recording starts (0 = off, 0...4).
    var countInBars: Int {
        get { storedCountInBars ?? 0 }
        set { storedCountInBars = newValue > 0 ? min(newValue, 4) : nil }
    }
}

public extension Project {
    func seconds(at tick: Tick) -> Double { Double(tick) / Double(ticksPerQuarter) * 60.0 / tempoBPM }
    func tick(at seconds: Double) -> Tick { Tick((seconds * tempoBPM / 60.0 * Double(ticksPerQuarter)).rounded()) }
}
