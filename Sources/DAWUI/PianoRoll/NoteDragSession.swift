import DAWCore
import Foundation

enum PianoRollTool: String, CaseIterable, Identifiable {
    case pointer, pencil
    var id: String { rawValue }
    var label: String { self == .pointer ? "선택" : "그리기" }
    var symbolName: String { self == .pointer ? "cursorarrow" : "pencil" }
}

/// Grid position under the pointer.
struct GridPoint: Equatable {
    var tick: Tick
    var pitch: Int
}

/// One drag gesture in the note grid. Pure: given the pointer position it returns the
/// preview notes and selection; the view commits `notes` to the store once on release.
struct NoteDragSession {
    enum Mode: Equatable {
        case move(anchor: MIDINote)
        case resize(anchor: MIDINote)
        case create(noteID: UUID)
        case marquee(base: Set<UUID>)
    }

    let original: [MIDINote]
    let origin: GridPoint
    let mode: Mode
    /// Selection at the start of the gesture (after click-selection rules are applied).
    let startSelection: Set<UUID>

    private(set) var notes: [MIDINote]
    private(set) var selection: Set<UUID>
    private(set) var current: GridPoint

    /// - Parameters:
    ///   - hit: note under the pointer, if any.
    ///   - onResizeEdge: pointer is on the hit note's right edge.
    ///   - additive: ⇧ held — toggles/extends selection instead of replacing it.
    ///   - newNote: template used by the pencil tool (pitch/start/length/velocity already resolved).
    init(notes: [MIDINote], selection: Set<UUID>, at point: GridPoint, hit: MIDINote?,
         onResizeEdge: Bool, additive: Bool, tool: PianoRollTool, newNote: MIDINote?) {
        original = notes
        origin = point
        current = point

        if let hit {
            var sel = selection
            if additive {
                sel.insert(hit.id)
            } else if !sel.contains(hit.id) {
                sel = [hit.id]
            }
            mode = onResizeEdge ? .resize(anchor: hit) : .move(anchor: hit)
            startSelection = sel
            self.notes = notes
            self.selection = sel
        } else if tool == .pencil, let newNote {
            mode = .create(noteID: newNote.id)
            startSelection = [newNote.id]
            self.notes = notes + [newNote]
            self.selection = [newNote.id]
        } else {
            let base = additive ? selection : []
            mode = .marquee(base: base)
            startSelection = base
            self.notes = notes
            self.selection = base
        }
    }

    /// Updates the preview for a new pointer position. `grid` nil = free (no snapping).
    mutating func update(to point: GridPoint, grid: Tick?) {
        current = point
        let rawDT = point.tick - origin.tick
        // A press without movement must not snap off-grid notes into place.
        if point == origin, case .move = mode { notes = original; return }
        if point == origin, case .resize = mode { notes = original; return }
        switch mode {
        case let .move(anchor):
            let snappedStart = NoteEditing.snap(anchor.start + rawDT, grid: grid)
            notes = NoteEditing.move(original, ids: selection, byTicks: snappedStart - anchor.start,
                                     bySemitones: point.pitch - origin.pitch)
        case let .resize(anchor):
            let end = anchor.start + anchor.length
            let snappedEnd = NoteEditing.snap(end + rawDT, grid: grid)
            let minEnd = anchor.start + (grid ?? NoteEditing.minLength)
            notes = NoteEditing.resize(original, ids: selection, byTicks: max(snappedEnd, minEnd) - end)
        case let .create(noteID):
            guard let created = notes.first(where: { $0.id == noteID }) else { return }
            let step = grid ?? NoteEditing.minLength
            let snappedEnd = NoteEditing.snap(point.tick, grid: grid)
            let length = max(step, snappedEnd - created.start)
            let base = original + [created]
            notes = base.map { note in
                guard note.id == noteID else { return note }
                var resized = note
                resized.length = length
                return resized
            }
        case let .marquee(base):
            let ticks = min(origin.tick, point.tick)...max(origin.tick, point.tick)
            let pitches = min(origin.pitch, point.pitch)...max(origin.pitch, point.pitch)
            selection = base.union(NoteEditing.notes(in: original, ticks: ticks, pitches: pitches))
        }
    }

    /// True when the pointer has not moved to a different grid cell / tick.
    var isClick: Bool { current == origin }

    /// Notes to commit on release, or nil when nothing changed.
    var changedNotes: [MIDINote]? { notes == original ? nil : notes }
}
