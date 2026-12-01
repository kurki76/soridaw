import Foundation

// MIDI note editing. Note starts are relative to the region start; quantizing snaps the
// absolute timeline position so notes line up with the song grid even in offset regions.

public extension MIDINote {
    static let pitchRange: ClosedRange<Int> = 0...127
    static let velocityRange: ClosedRange<Int> = 1...127
}

extension ProjectStore {
    /// Snaps note starts to `grid`. `strength` (0...1) moves each note that fraction of the way
    /// to the grid line. `noteIDs` limits the edit (nil = all notes). Lengths are kept.
    /// Notes that would land before the region start are clamped to 0.
    public func quantize(regionID: UUID, grid: Grid, noteIDs: Set<UUID>? = nil, strength: Double = 1) {
        guard let regionStart = region(id: regionID)?.region.start else { return }
        let s = strength.isFinite ? min(max(strength, 0), 1) : 1
        editNotes(regionID: regionID, ids: noteIDs, actionName: "Quantize") { n in
            let absolute = regionStart + n.start
            let target = snap(absolute, grid: grid)
            let moved = absolute + Tick((Double(target - absolute) * s).rounded())
            n.start = max(0, moved - regionStart)
        }
    }

    /// Snaps note ends to `grid` (length becomes at least one grid step).
    public func quantizeLengths(regionID: UUID, grid: Grid, noteIDs: Set<UUID>? = nil) {
        guard let regionStart = region(id: regionID)?.region.start else { return }
        editNotes(regionID: regionID, ids: noteIDs, actionName: "Quantize Lengths") { n in
            let absStart = regionStart + n.start
            let end = snap(absStart + n.length, grid: grid)
            n.length = max(grid.ticks, end - absStart)
        }
    }

    /// Moves notes in time and pitch. Each note is clamped individually (start ≥ 0, pitch 0...127).
    public func moveNotes(ids: Set<UUID>, inRegion regionID: UUID, by ticks: Tick, pitch semitones: Int = 0) {
        editNotes(regionID: regionID, ids: ids, actionName: "Move Notes") { n in
            n.start = n.start.saturatingAdding(ticks)
            n.pitch = UInt8(Self.clamp(Int(n.pitch) + semitones, MIDINote.pitchRange))
        }
    }

    /// Sets every note's length (minimum 1 tick).
    public func setNoteLength(ids: Set<UUID>, inRegion regionID: UUID, to length: Tick) {
        editNotes(regionID: regionID, ids: ids, actionName: "Note Length") { $0.length = max(1, length) }
    }

    /// Changes lengths by `delta` ticks (minimum 1 tick).
    public func resizeNotes(ids: Set<UUID>, inRegion regionID: UUID, by delta: Tick) {
        editNotes(regionID: regionID, ids: ids, actionName: "Note Length") { $0.length = $0.length.saturatingAdding(delta) }
    }

    /// Sets velocity, clamped to 1...127.
    public func setVelocity(ids: Set<UUID>, inRegion regionID: UUID, to velocity: Int) {
        let v = UInt8(Self.clamp(velocity, MIDINote.velocityRange))
        editNotes(regionID: regionID, ids: ids, actionName: "Velocity") { $0.velocity = v }
    }

    /// Adds `delta` to each velocity, clamped to 1...127.
    public func adjustVelocity(ids: Set<UUID>, inRegion regionID: UUID, by delta: Int) {
        editNotes(regionID: regionID, ids: ids, actionName: "Velocity") {
            $0.velocity = UInt8(Self.clamp(Int($0.velocity) + delta, MIDINote.velocityRange))
        }
    }

    /// Adds notes (pitch/velocity clamped, start ≥ 0, length ≥ 1). Ignored for audio regions.
    public func addNotes(_ notes: [MIDINote], toRegion regionID: UUID) {
        guard !notes.isEmpty else { return }
        let cleaned = notes.map(Self.sanitized)
        mutateRegion(id: regionID, actionName: notes.count == 1 ? "Add Note" : "Add Notes") { r in
            guard case let .midi(existing) = r.content else { return }
            r.content = .midi(notes: existing + cleaned)
        }
    }

    public func deleteNotes(ids: Set<UUID>, fromRegion regionID: UUID) {
        mutateRegion(id: regionID, actionName: ids.count == 1 ? "Delete Note" : "Delete Notes") { r in
            guard case let .midi(existing) = r.content else { return }
            r.content = .midi(notes: existing.filter { !ids.contains($0.id) })
        }
    }

    /// Generic batch edit: applies `change` to the selected notes (nil = all) of a MIDI region.
    /// Results are sanitized (pitch/velocity ranges, start/length within 0/1...maxTimelineTick).
    public func editNotes(regionID: UUID, ids: Set<UUID>?, actionName: String, _ change: (inout MIDINote) -> Void) {
        mutateRegion(id: regionID, actionName: actionName) { r in
            guard case let .midi(notes) = r.content else { return }
            r.content = .midi(notes: notes.map { note in
                guard ids?.contains(note.id) ?? true else { return note }
                var n = note
                change(&n)
                return Self.sanitized(n)
            })
        }
    }

    static func sanitized(_ note: MIDINote) -> MIDINote {
        var n = note
        n.start = clampTimeline(n.start)
        n.length = min(max(1, n.length), maxTimelineTick)
        n.pitch = UInt8(clamp(Int(n.pitch), MIDINote.pitchRange))
        n.velocity = UInt8(clamp(Int(n.velocity), MIDINote.velocityRange))
        return n
    }

    static func clamp(_ v: Int, _ range: ClosedRange<Int>) -> Int { min(max(v, range.lowerBound), range.upperBound) }
}
