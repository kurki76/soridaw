import Foundation

// Takes and comping (contract v3 `Region.takes` / `compSegments`). Each call is one undo step.
//
// - The first `addTake` on a region without takes first turns the region's current content into
//   "Take 1", so it can be comped against the new take.
// - A take "is active" when one comp segment covers the whole region; the region's `content` then
//   mirrors that take so code that ignores comps still plays and draws the right recording. For
//   MIDI the region's `midiControllers` mirror the active take's controllers the same way.
// - Comp segments are sorted, clipped to the region, never overlap (later segments in the array
//   passed to `setCompSegments` paint over earlier ones) and adjacent segments of one take merge.

public extension Region {
    /// The take covering the whole region, or nil when the region is comped or has no takes.
    var activeTakeID: UUID? {
        guard compSegments.count == 1, let s = compSegments.first, s.start == 0, s.length == length else { return nil }
        return s.takeID
    }

    func take(id: UUID) -> Take? { takes.first { $0.id == id } }
}

extension Region {
    /// After an edit of `old`: comp segments are clipped to the length, and when the edit moved an
    /// edge of a region whose active take covered it, that take keeps covering the whole region.
    func keepingCompConsistent(with old: Region) -> Region {
        guard !compSegments.isEmpty else { return self }
        var r = self
        if let active = old.activeTakeID, start != old.start || length != old.length,
           compSegments.allSatisfy({ $0.takeID == active }) {
            r.compSegments = [CompSegment(start: 0, length: length, takeID: active)]
        } else if compSegments.contains(where: { $0.start < 0 || $0.start + $0.length > length }) {
            r.compSegments = ProjectStore.normalizedComp(compSegments, length: length)
        }
        return r.mutedIfOnlyCompGap(from: old)
    }

    /// Comp-gap rule: a region with takes plays silence where no comp segment covers it, but a
    /// region with no segments at all plays `content` (contract). So when a split or trim leaves a
    /// piece of a comped region with no segments (it lay entirely in a gap), the piece is muted
    /// instead; its takes are kept so it can be re-comped (and unmuted) later.
    func mutedIfOnlyCompGap(from old: Region) -> Region {
        guard !takes.isEmpty, compSegments.isEmpty, !old.compSegments.isEmpty else { return self }
        var r = self
        r.isMuted = true
        return r
    }
}

extension ProjectStore {
    /// Adds a take to a region (the take's content must be the same kind as the region's).
    /// A blank name becomes "Take N". With `makeActive` the new take covers the whole region.
    /// - Returns: the take id, or nil when the region is missing, the kind differs or the id is taken.
    @discardableResult
    public func addTake(regionID: UUID, _ take: Take, makeActive: Bool = true) -> UUID? {
        guard let r = region(id: regionID)?.region, r.content.isAudio == take.content.isAudio,
              r.take(id: take.id) == nil else { return nil }
        mutateRegion(id: regionID, actionName: "Add Take") { r in
            if r.takes.isEmpty {
                var first = Take(name: "Take 1", content: r.content)
                if first.id == take.id { first.id = UUID() }
                if case .midi = r.content { first.midiControllers = r.midiControllers }
                r.takes = [first]
            }
            var t = take
            t.name = t.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.name.isEmpty { t.name = "Take \(r.takes.count + 1)" }
            t.midiControllers = t.content.isAudio ? [] : Self.sanitizedControllers(t.midiControllers)
            r.takes.append(t)
            if makeActive { Self.activate(t, in: &r) }
        }
        return take.id
    }

    /// Makes one take play across the whole region.
    public func setActiveTake(regionID: UUID, takeID: UUID) {
        mutateRegion(id: regionID, actionName: "Select Take") { r in
            guard let t = r.take(id: takeID) else { return }
            Self.activate(t, in: &r)
        }
    }

    /// Replaces the comp (see file header for the cleanup rules). Segments naming unknown takes or
    /// with no length are dropped.
    public func setCompSegments(regionID: UUID, _ segments: [CompSegment]) {
        mutateRegion(id: regionID, actionName: "Comp") { r in
            let ids = Set(r.takes.map(\.id))
            r.compSegments = Self.normalizedComp(segments.filter { ids.contains($0.takeID) }, length: r.length)
            if let active = r.activeTakeID, let t = r.take(id: active) { Self.activate(t, in: &r) }
        }
    }

    public func renameTake(regionID: UUID, takeID: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        mutateRegion(id: regionID, actionName: "Rename Take") { r in
            guard let i = r.takes.firstIndex(where: { $0.id == takeID }) else { return }
            r.takes[i].name = trimmed
        }
    }

    /// Removes a take and its comp segments. When no segment is left but takes remain, the last
    /// remaining take becomes active. The region's content is left as it is when no takes remain.
    public func removeTake(regionID: UUID, takeID: UUID) {
        mutateRegion(id: regionID, actionName: "Delete Take") { r in
            guard r.take(id: takeID) != nil else { return }
            r.takes.removeAll { $0.id == takeID }
            r.compSegments = Self.normalizedComp(r.compSegments.filter { $0.takeID != takeID }, length: r.length)
            if r.compSegments.isEmpty, let last = r.takes.last { Self.activate(last, in: &r) }
        }
    }

    /// Bakes the comp into plain content and drops the takes.
    /// - MIDI: one region whose notes are each segment's take notes that start inside it.
    /// - Audio: one region per segment (gaps stay empty), each playing its take's file from the
    ///   right offset; the first piece keeps the region id, the fade-in survives on a piece starting
    ///   at the region start and the fade-out on one ending at the region end.
    /// Without segments the content is kept and only the takes are dropped.
    /// - Returns: ids of the resulting regions (empty when the region is missing or has no takes).
    @discardableResult
    public func flattenComp(regionID: UUID) -> [UUID] {
        guard let (trackID, r) = region(id: regionID), !r.takes.isEmpty else { return [] }
        let pieces = Self.flattened(r, in: project)
        apply("Flatten Comp") { p in
            guard let ti = p.tracks.firstIndex(where: { $0.id == trackID }),
                  let ri = p.tracks[ti].regions.firstIndex(where: { $0.id == regionID }) else { return }
            p.tracks[ti].regions.replaceSubrange(ri...ri, with: pieces)
        }
        if selection.regionIDs.contains(regionID) { selection.regionIDs.formUnion(pieces.map(\.id)) }
        return pieces.map(\.id)
    }

    // MARK: Helpers

    static func activate(_ take: Take, in r: inout Region) {
        r.compSegments = [CompSegment(start: 0, length: r.length, takeID: take.id)]
        r.content = take.content
        if case .midi = take.content { r.midiControllers = take.midiControllers }
    }

    /// Paints segments in order (later wins), clips to 0..<length, merges touching segments of the
    /// same take and sorts by start.
    nonisolated static func normalizedComp(_ segments: [CompSegment], length: Tick) -> [CompSegment] {
        var painted: [CompSegment] = []
        for seg in segments {
            let s = max(0, seg.start), e = min(seg.start.saturatingAdding(seg.length), length)
            guard e > s else { continue }
            painted = painted.flatMap { old -> [CompSegment] in
                let oe = old.start + old.length
                guard old.start < e, s < oe else { return [old] }
                var out: [CompSegment] = []
                if old.start < s { out.append(CompSegment(start: old.start, length: s - old.start, takeID: old.takeID)) }
                if oe > e { out.append(CompSegment(start: e, length: oe - e, takeID: old.takeID)) }
                return out
            }
            painted.append(CompSegment(start: s, length: e - s, takeID: seg.takeID))
        }
        var merged: [CompSegment] = []
        for seg in painted.sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, last.takeID == seg.takeID, last.start + last.length == seg.start {
                merged[merged.count - 1].length += seg.length
            } else {
                merged.append(seg)
            }
        }
        return merged
    }

    /// Each segment's take controllers inside the segment (region-relative), with the value each
    /// controller held at the segment start restated there.
    static func compControllers(_ segments: [(CompSegment, Take)]) -> [MIDIControlEvent] {
        sanitizedControllers(segments.flatMap { seg, take in
            Region.slicedControllers(take.midiControllers, cut: seg.start, length: seg.length)
                .map { e -> MIDIControlEvent in var e = e; e.tick += seg.start; return e }
        })
    }

    static func flattened(_ r: Region, in project: Project) -> [Region] {
        var base = r
        base.takes = []
        base.compSegments = []
        let segments = r.compSegments.compactMap { seg in r.take(id: seg.takeID).map { (seg, $0) } }
        guard !segments.isEmpty else { return [base] }
        if case .midi = r.content {
            let notes = segments.flatMap { seg, take -> [MIDINote] in
                guard case let .midi(n) = take.content else { return [] }
                return n.filter { $0.start >= seg.start && $0.start < seg.start + seg.length }
            }
            base.content = RegionContent.midi(notes: notes.sorted { $0.start < $1.start }).withFreshNoteIDs()
            base.midiControllers = compControllers(segments)
            return [base]
        }
        return segments.enumerated().map { i, pair in
            let (seg, take) = pair
            var piece = base
            if i > 0 { piece.id = UUID() }
            piece.start = r.start + seg.start
            piece.length = seg.length
            piece.content = take.content.sliced(cut: seg.start, length: seg.length,
                                                offsetShift: project.seconds(from: r.start, to: piece.start))
            if seg.start > 0 { piece.fadeInSeconds = 0 }
            if seg.start + seg.length < r.length { piece.fadeOutSeconds = 0 }
            return piece.clampingFades(in: project)
        }
    }
}
