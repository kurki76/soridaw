import Foundation

// FROZEN CONTRACT v3 — shared by every agent. v2/v3 only add fields; v1 files still decode.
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
    // v3
    private var storedTakes: [Take]?
    private var storedComp: [CompSegment]?
    private var storedControllers: [MIDIControlEvent]?

    enum CodingKeys: String, CodingKey {
        case id, name, start, length, content, isMuted
        case storedFadeIn = "fadeInSeconds", storedFadeOut = "fadeOutSeconds"
        case storedTakes = "takes", storedComp = "compSegments", storedControllers = "midiControllers"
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
    /// v3: alternative recordings of this region (cycle/loop recording). Empty = `content` only.
    var takes: [Take] {
        get { storedTakes ?? [] }
        set { storedTakes = newValue.isEmpty ? nil : newValue }
    }
    /// v3: comp — which take plays where (ticks relative to region start, sorted, non-overlapping).
    /// Empty = play `content`. Gaps are silent.
    var compSegments: [CompSegment] {
        get { storedComp ?? [] }
        set { storedComp = newValue.isEmpty ? nil : newValue }
    }
    /// v3: MIDI regions only — controller, pitch-bend and pressure events (ticks relative to region start).
    var midiControllers: [MIDIControlEvent] {
        get { storedControllers ?? [] }
        set { storedControllers = newValue.isEmpty ? nil : newValue }
    }
}

/// v3: one recorded pass of a region.
public struct Take: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var content: RegionContent
    public init(id: UUID = UUID(), name: String, content: RegionContent) {
        self.id = id; self.name = name; self.content = content
    }

    // v3.2 (optional in JSON).
    private var storedControllers: [MIDIControlEvent]?

    enum CodingKeys: String, CodingKey {
        case id, name, content
        case storedControllers = "midiControllers"
    }
}

public extension Take {
    /// v3.2: MIDI takes only — this pass's controller events (ticks relative to the region start).
    var midiControllers: [MIDIControlEvent] {
        get { storedControllers ?? [] }
        set { storedControllers = newValue.isEmpty ? nil : newValue }
    }
}

/// v3.2: saved punch-in/out range.
public struct PunchSettings: Codable, Hashable, Sendable {
    public var isEnabled: Bool
    public var start: Tick
    public var end: Tick
    public init(isEnabled: Bool = false, start: Tick = 0, end: Tick = ticksPerQuarter * 16) {
        self.isEnabled = isEnabled; self.start = start; self.end = end
    }
}

/// v3: a span of a region taken from one take.
public struct CompSegment: Codable, Hashable, Sendable {
    public var start: Tick   // relative to region start
    public var length: Tick
    public var takeID: UUID
    public init(start: Tick, length: Tick, takeID: UUID) {
        self.start = start; self.length = length; self.takeID = takeID
    }
}

/// v3: MIDI controller data. `value` is normalised: CC and pressure 0...1, pitch bend -1...1.
public struct MIDIControlEvent: Codable, Hashable, Sendable {
    public enum Kind: Codable, Hashable, Sendable {
        case controlChange(UInt8) // controller number 0...127 (1 = modulation, 64 = sustain)
        case pitchBend
        case channelPressure
    }
    public var tick: Tick
    public var kind: Kind
    public var value: Double
    public init(tick: Tick, kind: Kind, value: Double) {
        self.tick = tick; self.kind = kind; self.value = value
    }
}

public enum TrackKind: String, Codable, Sendable { case audio, instrument }

public enum EffectKind: String, Codable, CaseIterable, Sendable {
    case eq, compressor, delay, reverb, distortion
    case chorus, limiter, gate // v3
}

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
    // v3
    private var storedSends: [Send]?
    /// nil = master bus.
    public var outputBusID: UUID?
    private var storedAutomation: [AutomationLane]?
    private var storedAutomationMode: AutomationMode?

    enum CodingKeys: String, CodingKey {
        case id, name, kind, colorIndex, volume, pan, isMuted, isSoloed, isRecordArmed, regions, effects, synth
        case storedInput = "input", storedMonitoring = "isInputMonitored"
        case storedSends = "sends", outputBusID, storedAutomation = "automation", storedAutomationMode = "automationMode"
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
    /// v3: sends to buses.
    var sends: [Send] {
        get { storedSends ?? [] }
        set { storedSends = newValue.isEmpty ? nil : newValue }
    }
    /// v3: automation lanes of this track.
    var automation: [AutomationLane] {
        get { storedAutomation ?? [] }
        set { storedAutomation = newValue.isEmpty ? nil : newValue }
    }
    /// v3: how this track's automation is played/recorded.
    var automationMode: AutomationMode {
        get { storedAutomationMode ?? .read }
        set { storedAutomationMode = newValue == .read ? nil : newValue }
    }
}

/// v3: an auxiliary bus. Buses always feed the master bus.
public struct Bus: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var colorIndex: Int
    public var volume: Double      // linear 0...2
    public var pan: Double         // -1...1
    public var isMuted: Bool
    public var effects: [EffectSlot]
    public var automation: [AutomationLane]
    public init(id: UUID = UUID(), name: String, colorIndex: Int = 0) {
        self.id = id; self.name = name; self.colorIndex = colorIndex
        self.volume = 1; self.pan = 0; self.isMuted = false; self.effects = []; self.automation = []
    }

    // v3.1 (optional in JSON so earlier v3 files decode).
    private var storedAutomationMode: AutomationMode?

    enum CodingKeys: String, CodingKey {
        case id, name, colorIndex, volume, pan, isMuted, effects, automation
        case storedAutomationMode = "automationMode"
    }
}

public extension Bus {
    /// v3.1: how this bus's automation is played/recorded (same rules as `Track.automationMode`).
    var automationMode: AutomationMode {
        get { storedAutomationMode ?? .read }
        set { storedAutomationMode = newValue == .read ? nil : newValue }
    }
}

/// v3: a track → bus send.
public struct Send: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var busID: UUID
    public var level: Double       // linear 0...2
    public var isPreFader: Bool
    public init(id: UUID = UUID(), busID: UUID, level: Double = 0.5, isPreFader: Bool = false) {
        self.id = id; self.busID = busID; self.level = level; self.isPreFader = isPreFader
    }
}

/// v3: what an automation lane controls.
public enum AutomationTarget: Codable, Hashable, Sendable {
    case volume                    // normalised 0...1 ↔ linear gain 0...2
    case pan                       // 0...1 ↔ -1...1
    case mute                      // < 0.5 = unmuted
    case sendLevel(UUID)           // send id, 0...1 ↔ 0...2
    case effect(UUID, String)      // effect slot id, parameter key (0...1 as in the effect table)
}

public enum AutomationCurve: String, Codable, Sendable { case linear, hold }

/// v3: one automation breakpoint; `curve` shapes the segment that starts here.
public struct AutomationPoint: Codable, Hashable, Sendable {
    public var tick: Tick
    public var value: Double       // 0...1
    public var curve: AutomationCurve
    public init(tick: Tick, value: Double, curve: AutomationCurve = .linear) {
        self.tick = tick; self.value = value; self.curve = curve
    }
}

/// v3: a lane of automation points (sorted by tick).
public struct AutomationLane: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var target: AutomationTarget
    public var points: [AutomationPoint]
    public var isEnabled: Bool
    public init(id: UUID = UUID(), target: AutomationTarget, points: [AutomationPoint] = [], isEnabled: Bool = true) {
        self.id = id; self.target = target; self.points = points; self.isEnabled = isEnabled
    }
}

public extension AutomationLane {
    /// Value at `tick` (0...1): before the first point = first value, after the last = last value,
    /// between points `.linear` interpolates and `.hold` keeps the earlier point's value.
    /// Points must be sorted by tick (core-model keeps them sorted). nil when the lane has no points.
    func value(at tick: Tick) -> Double? {
        guard let first = points.first, let last = points.last else { return nil }
        if tick <= first.tick { return first.value }
        if tick >= last.tick { return last.value }
        // Binary search for the last point at or before `tick`.
        var low = 0, high = points.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if points[mid].tick <= tick { low = mid } else { high = mid - 1 }
        }
        let a = points[low], b = points[low + 1]
        guard a.curve == .linear, b.tick > a.tick else { return a.value }
        let t = Double(tick - a.tick) / Double(b.tick - a.tick)
        return a.value + (b.value - a.value) * t
    }
}

/// v3: `read` plays lanes; `touch`/`latch` record while the user moves a control; `off` ignores lanes.
public enum AutomationMode: String, Codable, CaseIterable, Sendable { case off, read, touch, latch }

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
    // v3
    private var storedBuses: [Bus]?
    private var storedTempoChanges: [TempoChange]?
    private var storedMeterChanges: [MeterChange]?
    private var storedMasterAutomation: [AutomationLane]?
    // v3.2
    private var storedPunch: PunchSettings?

    enum CodingKeys: String, CodingKey {
        case formatVersion, name, tempoBPM, timeSignature, sampleRate, masterVolume, tracks
        case storedMarkers = "markers", storedCountInBars = "countInBars"
        case storedBuses = "buses", storedTempoChanges = "tempoChanges", storedMeterChanges = "meterChanges"
        case storedMasterAutomation = "masterAutomation", storedPunch = "punch"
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
    /// v3: auxiliary buses.
    var buses: [Bus] {
        get { storedBuses ?? [] }
        set { storedBuses = newValue.isEmpty ? nil : newValue }
    }
    /// v3: tempo changes after the initial `tempoBPM` (sorted by tick; a change at tick 0 replaces it).
    var tempoChanges: [TempoChange] {
        get { storedTempoChanges ?? [] }
        set { storedTempoChanges = newValue.isEmpty ? nil : newValue.sorted { $0.tick < $1.tick } }
    }
    /// v3: time-signature changes after the initial `timeSignature` (sorted by bar).
    var meterChanges: [MeterChange] {
        get { storedMeterChanges ?? [] }
        set { storedMeterChanges = newValue.isEmpty ? nil : newValue.sorted { $0.bar < $1.bar } }
    }
    /// v3: master bus automation (volume only in M3).
    var masterAutomation: [AutomationLane] {
        get { storedMasterAutomation ?? [] }
        set { storedMasterAutomation = newValue.isEmpty ? nil : newValue }
    }
    /// v3.2: punch range saved with the project (the engine still takes it via `setPunch`).
    var punch: PunchSettings {
        get { storedPunch ?? PunchSettings() }
        set { storedPunch = newValue == PunchSettings() ? nil : newValue }
    }
}

/// v3: tempo from `tick` onward (step change).
public struct TempoChange: Codable, Hashable, Sendable {
    public var tick: Tick
    public var bpm: Double
    public init(tick: Tick, bpm: Double) { self.tick = tick; self.bpm = bpm }
}

/// v3: time signature from bar `bar` (0-based) onward.
public struct MeterChange: Codable, Hashable, Sendable {
    public var bar: Int
    public var timeSignature: TimeSignature
    public init(bar: Int, timeSignature: TimeSignature) { self.bar = bar; self.timeSignature = timeSignature }
}

public extension Project {
    /// Seconds at `tick`, following `tempoBPM` then each `tempoChanges` step (v3 tempo map).
    func seconds(at tick: Tick) -> Double {
        var seconds = 0.0
        var segmentStart: Tick = 0
        var bpm = tempoBPM
        for change in tempoChanges {
            if change.tick >= tick { break }
            seconds += Self.secondsFor(ticks: change.tick - segmentStart, bpm: bpm)
            segmentStart = change.tick
            bpm = change.bpm
        }
        return seconds + Self.secondsFor(ticks: tick - segmentStart, bpm: bpm)
    }

    /// Inverse of `seconds(at:)`, rounded to the nearest tick.
    func tick(at seconds: Double) -> Tick {
        var elapsed = 0.0
        var segmentStart: Tick = 0
        var bpm = tempoBPM
        for change in tempoChanges where change.tick >= segmentStart {
            let segmentSeconds = Self.secondsFor(ticks: change.tick - segmentStart, bpm: bpm)
            if elapsed + segmentSeconds > seconds { break }
            elapsed += segmentSeconds
            segmentStart = change.tick
            bpm = change.bpm
        }
        return segmentStart + Tick(((seconds - elapsed) * bpm / 60.0 * Double(ticksPerQuarter)).rounded())
    }

    /// Tempo in effect at `tick`.
    func tempo(at tick: Tick) -> Double {
        tempoChanges.last { $0.tick <= tick }?.bpm ?? tempoBPM
    }

    private static func secondsFor(ticks: Tick, bpm: Double) -> Double {
        Double(ticks) / Double(ticksPerQuarter) * 60.0 / bpm
    }
}
