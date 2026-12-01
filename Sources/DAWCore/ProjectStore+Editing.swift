import Foundation

// Track and region editing commands beyond the v1 contract.

extension ProjectStore {
    /// Number of track colours in the UI palette (`Theme/TrackPalette.swift`).
    public static let trackColorCount = 8

    // MARK: Tracks

    /// Renames a track. Whitespace is trimmed; empty names are ignored.
    public func renameTrack(id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        updateTrack(id: id, actionName: "Rename Track") { $0.name = trimmed }
    }

    /// Sets a track's palette index, wrapped into 0..<trackColorCount.
    public func setTrackColor(id: UUID, colorIndex: Int) {
        let n = Self.trackColorCount
        updateTrack(id: id, actionName: "Track Color") { $0.colorIndex = ((colorIndex % n) + n) % n }
    }

    /// Moves a track so it ends up at `index` in the final list (clamped to the valid range).
    public func moveTrack(id: UUID, to index: Int) {
        apply("Reorder Tracks") { p in
            guard let from = p.tracks.firstIndex(where: { $0.id == id }) else { return }
            let track = p.tracks.remove(at: from)
            p.tracks.insert(track, at: min(max(index, 0), p.tracks.count))
        }
    }

    /// SwiftUI `onMove` semantics: `destination` is an index in the list *before* the move.
    public func moveTracks(fromOffsets source: IndexSet, toOffset destination: Int) {
        apply("Reorder Tracks") { p in
            let valid = IndexSet(source.filter { p.tracks.indices.contains($0) })
            guard !valid.isEmpty else { return }
            let dest = min(max(destination, 0), p.tracks.count)
            let moving = valid.map { p.tracks[$0] }
            let before = valid.filter { $0 < dest }.count
            for i in valid.reversed() { p.tracks.remove(at: i) }
            p.tracks.insert(contentsOf: moving, at: dest - before)
        }
    }

    // MARK: Regions

    /// Duplicates a region (fresh ids) right after itself on the same track and selects the copy.
    /// - Returns: the new region's id, or nil when `id` does not exist.
    @discardableResult
    public func duplicateRegion(id: UUID) -> UUID? {
        duplicateRegions(ids: [id]).first
    }

    /// Duplicates regions as a block: copies keep their relative positions and are placed right
    /// after the end of the selection span, on their own tracks. Selects the copies.
    /// - Returns: new ids in timeline order.
    @discardableResult
    public func duplicateRegions(ids: Set<UUID>) -> [UUID] {
        let originals = ids.compactMap { region(id: $0) }.sorted { $0.region.start < $1.region.start }
        guard let first = originals.first else { return [] }
        let offset = (originals.map(\.region.end).max() ?? first.region.end) - first.region.start
        let copies = originals.map { o -> (trackID: UUID, region: Region) in
            var r = o.region.withFreshIDs()
            r.start += offset
            return (o.trackID, r)
        }
        let newIDs = copies.map(\.region.id)
        apply(originals.count == 1 ? "Duplicate Region" : "Duplicate Regions", overlapWinners: Set(newIDs)) { p in
            for c in copies {
                guard let ti = p.tracks.firstIndex(where: { $0.id == c.trackID }) else { continue }
                p.tracks[ti].regions.append(c.region)
            }
        }
        selection.regionIDs = Set(newIDs)
        return newIDs
    }

    /// Shifts several regions in time by `delta` ticks (as one step). The whole group is clamped
    /// so it stays within 0...maxTimelineTick.
    public func moveRegions(ids: Set<UUID>, by delta: Tick) {
        let found = ids.compactMap { region(id: $0)?.region }
        guard let earliest = found.map(\.start).min() else { return }
        let latest = found.map(\.start).max() ?? earliest
        let d = min(max(delta, -earliest), maxTimelineTick - latest)
        guard d != 0 else { return }
        apply("Move Regions", overlapWinners: Set(found.map(\.id))) { p in
            for ti in p.tracks.indices {
                for ri in p.tracks[ti].regions.indices where ids.contains(p.tracks[ti].regions[ri].id) {
                    p.tracks[ti].regions[ri].start += d
                }
            }
        }
    }

    public func setRegionMuted(ids: Set<UUID>, _ muted: Bool) {
        apply(muted ? "Mute Region" : "Unmute Region") { p in
            for ti in p.tracks.indices {
                for ri in p.tracks[ti].regions.indices where ids.contains(p.tracks[ti].regions[ri].id) {
                    p.tracks[ti].regions[ri].isMuted = muted
                }
            }
        }
    }

    public func renameRegion(id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        mutateRegion(id: id, actionName: "Rename Region") { $0.name = trimmed }
    }

    /// Trims everything on the region's track that it overlaps, regardless of `overlapPolicy`.
    public func resolveOverlaps(keeping id: UUID) {
        guard region(id: id) != nil else { return }
        apply("Resolve Overlaps") { p in p = Self.resolvingOverlaps(in: p, winners: [id]) }
    }
}
