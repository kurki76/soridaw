import Foundation

// FROZEN CONTRACT v1 — shared by every agent.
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
}

public enum TrackKind: String, Codable, Sendable { case audio, instrument }

public enum EffectKind: String, Codable, CaseIterable, Sendable { case eq, compressor, delay, reverb }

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
}

public extension Project {
    func seconds(at tick: Tick) -> Double { Double(tick) / Double(ticksPerQuarter) * 60.0 / tempoBPM }
    func tick(at seconds: Double) -> Tick { Tick((seconds * tempoBPM / 60.0 * Double(ticksPerQuarter)).rounded()) }
}
