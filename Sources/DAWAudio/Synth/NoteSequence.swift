import DAWCore

/// A note event on the timeline, in samples.
struct NoteEvent: Equatable, Sendable {
    var time: Int64
    var pitch: UInt8
    var velocity: UInt8
    var isOn: Bool
}

/// Converts MIDI regions into a time-sorted event list. Pure; runs on the main thread.
enum NoteSequenceBuilder {
    static func events(for track: Track, tempo: TempoMap) -> [NoteEvent] {
        var events: [NoteEvent] = []
        for region in track.regions where !region.isMuted && region.length > 0 {
            guard case let .midi(notes) = region.content else { continue }
            let regionEnd = region.start + region.length
            for note in notes where note.length > 0 && note.start >= 0 && note.start < region.length {
                let startTick = region.start + note.start
                let endTick = min(startTick + note.length, regionEnd)
                let on = tempo.samples(at: startTick)
                let off = max(tempo.samples(at: endTick), on + 1)
                let pitch = min(note.pitch, 127)
                events.append(NoteEvent(time: on, pitch: pitch, velocity: max(1, min(note.velocity, 127)), isOn: true))
                events.append(NoteEvent(time: off, pitch: pitch, velocity: 0, isOn: false))
            }
        }
        // Note-offs sort before note-ons at the same sample so repeated notes retrigger.
        events.sort { lhs, rhs in
            lhs.time != rhs.time ? lhs.time < rhs.time : (!lhs.isOn && rhs.isOn)
        }
        return events
    }
}

/// Immutable synth program handed to the render thread: patch plus sequenced events.
final class SynthProgram: @unchecked Sendable {
    /// A sequenced note span, used to resume notes already sounding when playback starts mid-note.
    struct Span {
        var on: Int64
        var off: Int64
        var pitch: UInt8
        var velocity: UInt8
    }

    let patch: SynthPatch
    let events: UnsafeMutableBufferPointer<NoteEvent>
    let eventCount: Int
    let spans: UnsafeMutableBufferPointer<Span>
    let spanCount: Int

    init(patch: SynthPatch, events: [NoteEvent]) {
        self.patch = patch
        self.eventCount = events.count
        self.events = UnsafeMutableBufferPointer<NoteEvent>.allocate(capacity: max(events.count, 1))
        _ = self.events.initialize(from: events)
        let spans = Self.spans(from: events)
        spanCount = spans.count
        self.spans = UnsafeMutableBufferPointer<Span>.allocate(capacity: max(spans.count, 1))
        _ = self.spans.initialize(from: spans)
    }

    deinit {
        events.deallocate()
        spans.deallocate()
    }

    /// Pairs each note-on with the next note-off of the same pitch.
    private static func spans(from events: [NoteEvent]) -> [Span] {
        var open: [UInt8: [Int]] = [:]
        var spans: [Span] = []
        for event in events {
            if event.isOn {
                open[event.pitch, default: []].append(spans.count)
                spans.append(Span(on: event.time, off: .max, pitch: event.pitch, velocity: event.velocity))
            } else if var indices = open[event.pitch], !indices.isEmpty {
                spans[indices.removeFirst()].off = event.time
                open[event.pitch] = indices
            }
        }
        return spans
    }

    /// First index whose time is >= `time`. Allocation free.
    @inline(__always)
    func firstEventIndex(atOrAfter time: Int64) -> Int {
        var low = 0, high = eventCount
        while low < high {
            let mid = (low + high) / 2
            if events[mid].time < time { low = mid + 1 } else { high = mid }
        }
        return low
    }
}
