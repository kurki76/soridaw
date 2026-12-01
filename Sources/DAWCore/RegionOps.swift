import Foundation

// Pure region/track helpers used by ProjectStore editing commands.

/// How the store treats a region that is placed on top of others on the same track.
public enum OverlapPolicy: Sendable {
    /// Regions may overlap freely.
    case allow
    /// The region just added, moved, resized or duplicated wins: anything it covers on the
    /// same track is trimmed, split around it, or removed when fully covered.
    case trimUnderlying
}

public extension Region {
    /// First tick after the region.
    var end: Tick { start + length }

    /// True when the half-open ranges [start, end) intersect.
    func overlaps(_ other: Region) -> Bool { start < other.end && other.start < end }

    /// The part of the region inside the absolute range [from, to), keeping this region's id.
    /// Audio offsets advance by the trimmed time (tempo map aware); MIDI keeps notes that start
    /// inside the slice (rebased to the new start). Takes are cut the same way, comp segments are
    /// clipped and rebased, controller events inside are rebased and the value each controller
    /// had at the cut is carried to the new start. A slice lying entirely in a comp gap is muted
    /// (see `mutedIfOnlyCompGap`). A fade survives only on an edge that was not
    /// cut and is clamped to the slice length. Returns nil when the slice is empty.
    func slice(from: Tick, to: Tick, in project: Project) -> Region? {
        let lo = max(from, start), hi = min(to, end)
        guard hi > lo else { return nil }
        var r = self
        if lo > start { r.fadeInSeconds = 0 }
        if hi < end { r.fadeOutSeconds = 0 }
        let cut = lo - start
        let shift = project.seconds(from: start, to: lo)
        r.start = lo
        r.length = hi - lo
        r.content = content.sliced(cut: cut, length: r.length, offsetShift: shift)
        r.takes = takes.map { t in
            var t = t
            t.content = t.content.sliced(cut: cut, length: r.length, offsetShift: shift)
            t.midiControllers = Self.slicedControllers(t.midiControllers, cut: cut, length: r.length)
            return t
        }
        r.compSegments = compSegments.compactMap { seg in
            let s = max(seg.start, cut), e = min(seg.start + seg.length, cut + r.length)
            return e > s ? CompSegment(start: s - cut, length: e - s, takeID: seg.takeID) : nil
        }
        r.midiControllers = Self.slicedControllers(midiControllers, cut: cut, length: r.length)
        r = r.mutedIfOnlyCompGap(from: self)
        return r == self ? r : r.clampingFades(in: project)
    }

    /// Controller events inside [cut, cut + length) rebased to 0. For every controller kind whose
    /// last event before `cut` is not followed by one exactly at `cut`, that value is re-inserted at
    /// tick 0 so a held pedal or bend stays in effect.
    static func slicedControllers(_ events: [MIDIControlEvent], cut: Tick, length: Tick) -> [MIDIControlEvent] {
        guard cut > 0 || events.contains(where: { $0.tick >= length }) else { return events }
        let inside = events.filter { $0.tick >= cut && $0.tick < cut + length }
            .map { e -> MIDIControlEvent in var e = e; e.tick -= cut; return e }
        guard cut > 0 else { return inside }
        var carried: [MIDIControlEvent] = []
        for e in events where e.tick < cut {
            if let i = carried.firstIndex(where: { $0.kind == e.kind }) {
                if e.tick >= carried[i].tick { carried[i] = e }
            } else {
                carried.append(e)
            }
        }
        let restated = carried
            .filter { c in !inside.contains { $0.kind == c.kind && $0.tick == 0 } }
            .map { MIDIControlEvent(tick: 0, kind: $0.kind, value: $0.value) }
        return restated + inside
    }

    /// Copy with fresh ids for the region and every note (take ids are kept; they are only
    /// referenced from this region's comp segments).
    func withFreshIDs() -> Region {
        var r = self
        r.id = UUID()
        r.content = content.withFreshNoteIDs()
        r.takes = takes.map { var t = $0; t.content = t.content.withFreshNoteIDs(); return t }
        return r
    }
}

extension RegionContent {
    /// Content of the window [cut, cut + length) relative to the old start.
    func sliced(cut: Tick, length: Tick, offsetShift: Double) -> RegionContent {
        switch self {
        case let .audio(file, offset):
            return .audio(file: file, offsetSeconds: offset + offsetShift)
        case let .midi(notes):
            return .midi(notes: notes
                .filter { $0.start >= cut && $0.start < cut + length }
                .map { var n = $0; n.start -= cut; return n })
        }
    }

    func withFreshNoteIDs() -> RegionContent {
        guard case let .midi(notes) = self else { return self }
        return .midi(notes: notes.map { var n = $0; n.id = UUID(); return n })
    }

    var isAudio: Bool {
        if case .audio = self { return true }
        return false
    }
}

extension Track {
    /// Trims every region that is not in `winners` where it overlaps a winner.
    /// Winners never trim each other. Order of untouched regions is preserved; pieces created
    /// by splitting a covering region are inserted right after the original.
    func resolvingOverlaps(winners: Set<UUID>, in project: Project) -> Track {
        let winnerRegions = regions.filter { winners.contains($0.id) }
        guard !winnerRegions.isEmpty else { return self }
        var result: [Region] = []
        for region in regions {
            if winners.contains(region.id) { result.append(region); continue }
            var pieces = [region]
            for w in winnerRegions {
                pieces = pieces.flatMap { piece -> [Region] in
                    guard piece.overlaps(w) else { return [piece] }
                    var out: [Region] = []
                    if let left = piece.slice(from: piece.start, to: w.start, in: project) { out.append(left) }
                    if var right = piece.slice(from: w.end, to: piece.end, in: project) {
                        if !out.isEmpty { right = right.withFreshIDs() }
                        out.append(right)
                    }
                    return out
                }
            }
            result.append(contentsOf: pieces)
        }
        var t = self
        t.regions = result
        return t
    }
}
