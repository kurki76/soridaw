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
    /// Audio offsets advance by the trimmed amount; MIDI keeps notes that start inside the
    /// slice (rebased to the new start). A fade survives only on an edge that was not cut and is
    /// clamped to the slice length. Returns nil when the slice is empty.
    func slice(from: Tick, to: Tick, in project: Project) -> Region? {
        let lo = max(from, start), hi = min(to, end)
        guard hi > lo else { return nil }
        var r = self
        if lo > start { r.fadeInSeconds = 0 }
        if hi < end { r.fadeOutSeconds = 0 }
        let cut = lo - start
        r.start = lo
        r.length = hi - lo
        switch content {
        case let .audio(file, offset):
            r.content = .audio(file: file, offsetSeconds: offset + project.seconds(at: cut))
        case let .midi(notes):
            r.content = .midi(notes: notes
                .filter { $0.start >= cut && $0.start < cut + r.length }
                .map { var n = $0; n.start -= cut; return n })
        }
        return r == self ? r : r.clampingFades(in: project)
    }

    /// Copy with fresh ids for the region and every note.
    func withFreshIDs() -> Region {
        var r = self
        r.id = UUID()
        if case let .midi(notes) = content {
            r.content = .midi(notes: notes.map { var n = $0; n.id = UUID(); return n })
        }
        return r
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
