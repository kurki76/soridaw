import Foundation

/// Notes the piano roll is sounding through the engine, remembered with the track they started on.
/// A note-off always goes to that track, even if the piano roll switched regions/tracks meanwhile,
/// so the engine's per-call voice counting (shared with the MIDI keyboard) stays balanced.
struct HeldNotes: Equatable {
    struct Note: Hashable {
        let trackID: UUID
        let pitch: UInt8
    }

    private(set) var notes: [UInt8: UUID] = [:]

    /// Records a note-on. Returns the note that must be released first when the pitch was already
    /// held by this piano roll (never two of our own voices on one pitch).
    mutating func press(pitch: UInt8, trackID: UUID) -> Note? {
        let previous = notes[pitch].map { Note(trackID: $0, pitch: pitch) }
        notes[pitch] = trackID
        return previous
    }

    /// Note to send a note-off for, or nil when this piano roll is not holding the pitch.
    mutating func release(pitch: UInt8) -> Note? {
        notes.removeValue(forKey: pitch).map { Note(trackID: $0, pitch: pitch) }
    }

    /// Everything still held (view disappearing, region switch).
    mutating func releaseAll() -> [Note] {
        let all = notes.map { Note(trackID: $1, pitch: $0) }.sorted { $0.pitch < $1.pitch }
        notes = [:]
        return all
    }
}
