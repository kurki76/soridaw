import DAWCore

/// Controllers the synth responds to.
enum SynthController: UInt8, Sendable {
    case none
    /// CC64: >= 0.5 holds released notes.
    case sustain
    /// CC1: opens the filter cutoff by up to `SynthParameters.modulationOctaves`.
    case modulation
    /// -1...1 ↔ ±`SynthParameters.bendSemitones`.
    case pitchBend

    init(_ kind: MIDIControlEvent.Kind) {
        switch kind {
        case .controlChange(64): self = .sustain
        case .controlChange(1): self = .modulation
        case .pitchBend: self = .pitchBend
        default: self = .none // other CCs and channel pressure are recorded but not voiced
        }
    }

    /// Value when no event has been seen.
    var resting: Float { 0 }
}

/// A note or controller event on the timeline, in samples. Trivial type (render thread).
struct NoteEvent: Equatable, Sendable {
    var time: Int64
    var pitch: UInt8
    var velocity: UInt8
    var isOn: Bool
    /// `.none` for notes; otherwise a controller change to `value`.
    var controller: SynthController = .none
    var value: Float = 0

    var isNote: Bool { controller == .none }

    static func control(_ controller: SynthController, _ value: Float, at time: Int64) -> NoteEvent {
        NoteEvent(time: time, pitch: 0, velocity: 0, isOn: false, controller: controller, value: value)
    }

    /// Order at equal times: note-offs, then controllers, then note-ons (repeated notes retrigger,
    /// a pedal change at a note boundary applies to the new note).
    var sortRank: Int { isNote ? (isOn ? 2 : 0) : 1 }
}

/// Converts MIDI regions into a time-sorted event list. Pure; runs on the main thread.
enum NoteSequenceBuilder {
    static func events(for track: Track, tempo: TempoMap) -> [NoteEvent] {
        var events: [NoteEvent] = []
        for region in track.regions where !region.isMuted && region.length > 0 {
            for span in PlayableMIDI.spans(of: region) {
                let regionEnd = region.start + region.length
                for note in span.notes where note.length > 0 && note.start >= span.start && note.start < span.end {
                    let startTick = region.start + note.start
                    let endTick = min(startTick + note.length, region.start + span.end, regionEnd)
                    let on = tempo.samples(at: startTick)
                    let off = max(tempo.samples(at: endTick), on + 1)
                    let pitch = min(note.pitch, 127)
                    events.append(NoteEvent(time: on, pitch: pitch, velocity: max(1, min(note.velocity, 127)), isOn: true))
                    events.append(NoteEvent(time: off, pitch: pitch, velocity: 0, isOn: false))
                }
            }
            events += controllerEvents(for: region, tempo: tempo)
        }
        events.sort { lhs, rhs in
            lhs.time != rhs.time ? lhs.time < rhs.time : lhs.sortRank < rhs.sortRank
        }
        return events
    }

    /// The region's sustain, modulation and pitch-bend events, plus a reset of sustain and
    /// bend at the region end so nothing hangs past it.
    static func controllerEvents(for region: Region, tempo: TempoMap) -> [NoteEvent] {
        var events: [NoteEvent] = []
        var last: [SynthController: Float] = [:]
        let sorted = region.midiControllers.enumerated().sorted { ($0.element.tick, $0.offset) < ($1.element.tick, $1.offset) }
        for (_, event) in sorted where event.tick >= 0 && event.tick < region.length {
            let controller = SynthController(event.kind)
            guard controller != .none, event.value.isFinite else { continue }
            let value = Float(controller == .pitchBend ? min(max(event.value, -1), 1) : min(max(event.value, 0), 1))
            events.append(.control(controller, value, at: tempo.samples(at: region.start + event.tick)))
            last[controller] = value
        }
        let end = tempo.samples(at: region.start + region.length)
        for controller in [SynthController.sustain, .pitchBend] where (last[controller] ?? 0) != controller.resting {
            events.append(.control(controller, controller.resting, at: end))
        }
        return events
    }
}

/// Which notes of a MIDI region play where: the region's own notes, or its comp segments' takes.
enum PlayableMIDI {
    struct Span {
        var start: Tick   // region-relative
        var end: Tick
        var notes: [MIDINote]
    }

    static func spans(of region: Region) -> [Span] {
        guard !region.compSegments.isEmpty else {
            guard case let .midi(notes) = region.content else { return [] }
            return [Span(start: 0, end: region.length, notes: notes)]
        }
        return region.compSegments.compactMap { segment in
            guard segment.length > 0, let take = region.takes.first(where: { $0.id == segment.takeID }),
                  case let .midi(notes) = take.content else { return nil }
            return Span(start: max(0, segment.start), end: min(region.length, segment.start + segment.length), notes: notes)
        }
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
        for event in events where event.isNote {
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
