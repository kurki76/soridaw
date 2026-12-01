import DAWCore
import Foundation

/// Snap / quantize grid for the piano roll. Local until core-model's grid type lands.
enum NoteGrid: String, CaseIterable, Identifiable {
    case off, whole, half, quarter, eighth, sixteenth, thirtySecond, eighthTriplet, sixteenthTriplet

    var id: String { rawValue }

    /// Grid size in ticks, or nil when snapping is off.
    var ticks: Tick? {
        switch self {
        case .off: return nil
        case .whole: return ticksPerQuarter * 4
        case .half: return ticksPerQuarter * 2
        case .quarter: return ticksPerQuarter
        case .eighth: return ticksPerQuarter / 2
        case .sixteenth: return ticksPerQuarter / 4
        case .thirtySecond: return ticksPerQuarter / 8
        case .eighthTriplet: return ticksPerQuarter / 3
        case .sixteenthTriplet: return ticksPerQuarter / 6
        }
    }

    var label: String {
        switch self {
        case .off: return "끔"
        case .whole: return "1/1"
        case .half: return "1/2"
        case .quarter: return "1/4"
        case .eighth: return "1/8"
        case .sixteenth: return "1/16"
        case .thirtySecond: return "1/32"
        case .eighthTriplet: return "1/8T"
        case .sixteenthTriplet: return "1/16T"
        }
    }
}

/// Pure note-editing operations. Every function returns new values; inputs are never mutated.
enum NoteEditing {
    static let minPitch: Int = 0
    static let maxPitch: Int = 127
    static let minLength: Tick = 1

    /// Rounds to the nearest grid line. `nil` grid returns the tick unchanged.
    static func snap(_ tick: Tick, grid: Tick?) -> Tick {
        guard let grid, grid > 0 else { return tick }
        let q = (Double(tick) / Double(grid)).rounded()
        return Tick(q) * grid
    }

    /// Floors to the grid line at or before the tick.
    static func snapDown(_ tick: Tick, grid: Tick?) -> Tick {
        guard let grid, grid > 0 else { return tick }
        let q = (Double(tick) / Double(grid)).rounded(.down)
        return Tick(q) * grid
    }

    /// Rounds up to the grid line at or after the tick.
    static func snapUp(_ tick: Tick, grid: Tick?) -> Tick {
        guard let grid, grid > 0 else { return tick }
        let q = (Double(tick) / Double(grid)).rounded(.up)
        return Tick(q) * grid
    }

    static func clampPitch(_ pitch: Int) -> UInt8 { UInt8(min(max(pitch, minPitch), maxPitch)) }
    static func clampVelocity(_ velocity: Int) -> UInt8 { UInt8(min(max(velocity, 1), 127)) }

    /// Moves the selected notes by a tick/pitch delta. The delta is clamped so the
    /// whole selection keeps its shape (no note crosses tick 0 or the pitch range).
    static func move(_ notes: [MIDINote], ids: Set<UUID>, byTicks dt: Tick, bySemitones dp: Int) -> [MIDINote] {
        let selected = notes.filter { ids.contains($0.id) }
        guard !selected.isEmpty else { return notes }
        let minStart = selected.map(\.start).min() ?? 0
        let lowPitch = selected.map { Int($0.pitch) }.min() ?? 0
        let highPitch = selected.map { Int($0.pitch) }.max() ?? 0
        let clampedDT = max(dt, -minStart)
        let clampedDP = min(max(dp, minPitch - lowPitch), maxPitch - highPitch)
        return notes.map { note in
            guard ids.contains(note.id) else { return note }
            var moved = note
            moved.start = note.start + clampedDT
            moved.pitch = UInt8(Int(note.pitch) + clampedDP)
            return moved
        }
    }

    /// Changes the length of selected notes by a delta (never below `minLength`).
    static func resize(_ notes: [MIDINote], ids: Set<UUID>, byTicks dl: Tick) -> [MIDINote] {
        notes.map { note in
            guard ids.contains(note.id) else { return note }
            var resized = note
            resized.length = max(minLength, note.length + dl)
            return resized
        }
    }

    static func delete(_ notes: [MIDINote], ids: Set<UUID>) -> [MIDINote] {
        notes.filter { !ids.contains($0.id) }
    }

    /// Snaps start (and length) of the selected notes, or all notes when `ids` is empty.
    static func quantize(_ notes: [MIDINote], ids: Set<UUID>, grid: Tick?) -> [MIDINote] {
        guard let grid, grid > 0 else { return notes }
        return notes.map { note in
            guard ids.isEmpty || ids.contains(note.id) else { return note }
            var q = note
            q.start = max(0, snap(note.start, grid: grid))
            q.length = max(grid, snap(note.length, grid: grid))
            return q
        }
    }

    /// Sets velocity on the given notes.
    static func setVelocity(_ notes: [MIDINote], ids: Set<UUID>, to velocity: Int) -> [MIDINote] {
        let v = clampVelocity(velocity)
        return notes.map { note in
            guard ids.contains(note.id) else { return note }
            var changed = note
            changed.velocity = v
            return changed
        }
    }

    /// Notes covering `tick` at `pitch`, topmost (last drawn) first.
    static func hit(_ notes: [MIDINote], tick: Tick, pitch: Int) -> MIDINote? {
        notes.last { Int($0.pitch) == pitch && tick >= $0.start && tick < $0.start + $0.length }
    }

    /// Notes intersecting a tick × pitch rectangle (inclusive pitch bounds).
    static func notes(in notes: [MIDINote], ticks: ClosedRange<Tick>, pitches: ClosedRange<Int>) -> Set<UUID> {
        Set(notes.filter { note in
            pitches.contains(Int(note.pitch))
                && note.start <= ticks.upperBound
                && note.start + note.length >= ticks.lowerBound
        }.map(\.id))
    }

    /// Copies notes with fresh ids, shifted so the earliest note starts at `position`.
    static func paste(_ clipboard: [MIDINote], at position: Tick) -> [MIDINote] {
        guard let origin = clipboard.map(\.start).min() else { return [] }
        let offset = max(0, position) - origin
        return clipboard.map { note in
            MIDINote(pitch: note.pitch, velocity: note.velocity, start: note.start + offset, length: note.length)
        }
    }
}

/// Session-wide note clipboard (shared by every piano roll instance).
@MainActor
enum NoteClipboard {
    static var notes: [MIDINote] = []
}
