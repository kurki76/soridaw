import Foundation

// MIDI controller events (contract v3 `Region.midiControllers`) and content-aware region trimming.
//
// Controller events are region-relative like notes and travel with the region: split, overlap
// trimming and `trimRegion` cut them (restating each controller's value at a new left edge),
// copy/paste and duplicate carry them unchanged.

public extension MIDIControlEvent.Kind {
    /// Valid value range: pitch bend -1...1, everything else 0...1.
    var valueRange: ClosedRange<Double> {
        if case .pitchBend = self { return -1...1 }
        return 0...1
    }
}

extension ProjectStore {
    /// Replaces a MIDI region's controller events. With `kind` only events of that kind are
    /// replaced (events of other kinds in `events` are ignored). Ticks are clamped to the timeline,
    /// values to the kind's range (non-finite values dropped) and events stably sorted by tick.
    /// Ignored for audio regions.
    public func setControllers(_ events: [MIDIControlEvent], inRegion regionID: UUID,
                               kind: MIDIControlEvent.Kind? = nil) {
        let cleaned = Self.sanitizedControllers(kind.map { k in events.filter { $0.kind == k } } ?? events)
        mutateRegion(id: regionID, actionName: "Edit Controllers") { r in
            guard case .midi = r.content else { return }
            let kept = kind.map { k in r.midiControllers.filter { $0.kind != k } } ?? []
            r.midiControllers = Self.sanitizedControllers(kept + cleaned)
        }
    }

    /// Adds events to a MIDI region (an existing event of the same kind at the same tick is
    /// replaced).
    public func addControllers(_ events: [MIDIControlEvent], toRegion regionID: UUID) {
        let cleaned = Self.sanitizedControllers(events)
        guard !cleaned.isEmpty else { return }
        mutateRegion(id: regionID, actionName: "Add Controllers") { r in
            guard case .midi = r.content else { return }
            let kept = r.midiControllers.filter { e in !cleaned.contains { $0.kind == e.kind && $0.tick == e.tick } }
            r.midiControllers = Self.sanitizedControllers(kept + cleaned)
        }
    }

    /// Removes events of `kind` (nil = all kinds) whose tick lies in `range` (nil = everywhere).
    public func removeControllers(kind: MIDIControlEvent.Kind? = nil, in range: ClosedRange<Tick>? = nil,
                                  fromRegion regionID: UUID) {
        mutateRegion(id: regionID, actionName: "Delete Controllers") { r in
            r.midiControllers.removeAll { e in
                (kind.map { $0 == e.kind } ?? true) && (range.map { $0.contains(e.tick) } ?? true)
            }
        }
    }

    /// Moves a region's edges to the absolute ticks `start` and `end` while its content stays put
    /// on the timeline (notes, controllers, comp segments and audio offsets shift accordingly).
    /// Shrinking cuts like `splitRegion`; extending the left edge is limited so audio offsets never
    /// go below 0. The moved edge's fade gives way first. No-op unless start < end.
    public func trimRegion(id: UUID, start: Tick, end: Tick) {
        let s = clampTimeline(start), e = clampTimeline(end)
        guard s < e else { return }
        let project = self.project
        mutateRegion(id: id, actionName: "Trim Region") { r in
            r = r.trimmed(start: s, end: e, in: project)
        }
    }

    static func sanitizedControllers(_ events: [MIDIControlEvent]) -> [MIDIControlEvent] {
        events.enumerated()
            .filter { $0.element.value.isFinite }
            .map { i, e -> (Int, MIDIControlEvent) in
                let range = e.kind.valueRange
                var kind = e.kind
                if case let .controlChange(n) = e.kind { kind = .controlChange(min(n, 127)) }
                return (i, MIDIControlEvent(tick: clampTimeline(e.tick), kind: kind,
                                            value: min(max(e.value, range.lowerBound), range.upperBound)))
            }
            .sorted { ($0.1.tick, $0.0) < ($1.1.tick, $1.0) }
            .map(\.1)
    }
}

extension Region {
    /// See `ProjectStore.trimRegion(id:start:end:)`.
    func trimmed(start newStart: Tick, end newEnd: Tick, in project: Project) -> Region {
        var r = self
        if newStart > start {
            r = r.slice(from: newStart, to: r.end, in: project) ?? r
        } else if newStart < start {
            r = r.extendingLeft(to: newStart, in: project)
        }
        if newEnd < r.end, newEnd > r.start {
            r = r.slice(from: r.start, to: newEnd, in: project) ?? r
        } else if newEnd > r.end {
            r.length = newEnd - r.start
        }
        return r
    }

    /// Moves the left edge earlier, shifting region-relative content later by the same amount.
    private func extendingLeft(to target: Tick, in project: Project) -> Region {
        let offsets = ([content] + takes.map(\.content)).compactMap { c -> Double? in
            if case let .audio(_, offset) = c { return offset }
            return nil
        }
        var newStart = target
        if let minOffset = offsets.min() {
            let earliest = project.tick(at: max(0, project.seconds(at: start) - max(0, minOffset)))
            newStart = max(newStart, min(earliest, start))
        }
        let d = start - newStart
        guard d > 0 else { return self }
        let seconds = project.seconds(from: newStart, to: start)
        func shifted(_ c: RegionContent) -> RegionContent {
            switch c {
            case let .audio(file, offset): return .audio(file: file, offsetSeconds: max(0, offset - seconds))
            case let .midi(notes): return .midi(notes: notes.map { var n = $0; n.start += d; return n })
            }
        }
        var r = self
        r.start = newStart
        r.length = length + d
        r.content = shifted(content)
        r.takes = takes.map { take in
            var t = take
            t.content = shifted(take.content)
            t.midiControllers = take.midiControllers.map { var e = $0; e.tick += d; return e }
            return t
        }
        r.compSegments = compSegments.map { var s = $0; s.start += d; return s }
        r.midiControllers = midiControllers.map { var e = $0; e.tick += d; return e }
        return r
    }
}
