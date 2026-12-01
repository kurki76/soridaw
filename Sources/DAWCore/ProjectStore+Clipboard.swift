import Foundation

// Region copy / cut / paste. The clipboard is a plain value owned by the caller (UI); it has no
// connection to the system pasteboard.

/// Regions captured by `copyRegions(ids:)` / `cutRegions(ids:)`.
public struct RegionClipboard: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        /// The region as copied, except `start` is relative to the earliest copied region (≥ 0).
        public var region: Region
        /// Kind of the track it came from; paste skips tracks of a different kind.
        public var trackKind: TrackKind
        /// Track index relative to the top-most source track (0 = same lane as the paste target).
        public var laneOffset: Int
    }

    /// Items in timeline order.
    public var items: [Item]

    public init(items: [Item] = []) { self.items = items }

    public var isEmpty: Bool { items.isEmpty }

    /// Span from the earliest start to the latest end, in ticks.
    public var length: Tick { items.map { $0.region.end }.max() ?? 0 }
}

extension ProjectStore {
    /// Captures regions with their offsets from the earliest one and their relative track lanes.
    /// Does not change the project. Unknown ids are ignored.
    public func copyRegions(ids: Set<UUID>) -> RegionClipboard {
        var found: [(trackIndex: Int, kind: TrackKind, region: Region)] = []
        for (ti, t) in project.tracks.enumerated() {
            for r in t.regions where ids.contains(r.id) { found.append((ti, t.kind, r)) }
        }
        guard let origin = found.map(\.region.start).min(),
              let topLane = found.map(\.trackIndex).min() else { return RegionClipboard() }
        let items = found
            .sorted { ($0.region.start, $0.trackIndex) < ($1.region.start, $1.trackIndex) }
            .map { f -> RegionClipboard.Item in
                var r = f.region
                r.start -= origin
                return RegionClipboard.Item(region: r, trackKind: f.kind, laneOffset: f.trackIndex - topLane)
            }
        return RegionClipboard(items: items)
    }

    /// Copies the regions, then deletes them as one undo step ("Cut Regions").
    @discardableResult
    public func cutRegions(ids: Set<UUID>) -> RegionClipboard {
        let clipboard = copyRegions(ids: ids)
        guard !clipboard.isEmpty else { return clipboard }
        apply(clipboard.items.count == 1 ? "Cut Region" : "Cut Regions") { p in
            for i in p.tracks.indices { p.tracks[i].regions.removeAll { ids.contains($0.id) } }
        }
        selection.regionIDs.subtract(ids)
        return clipboard
    }

    /// Pastes copies (fresh region and note ids) so the earliest item starts at `tick`.
    /// Items copied from one track all land on `trackID`; items from several tracks keep their
    /// lane spacing below it. Items whose lane is missing or whose kind differs from the
    /// destination track are skipped. Pasted regions win overlaps and become the selection.
    /// - Returns: new region ids in timeline order (empty when nothing could be pasted).
    @discardableResult
    public func pasteRegions(_ clipboard: RegionClipboard, toTrack trackID: UUID, at tick: Tick) -> [UUID] {
        guard let base = project.tracks.firstIndex(where: { $0.id == trackID }) else { return [] }
        let origin = clampTimeline(tick)
        let placed: [(trackID: UUID, region: Region)] = clipboard.items.compactMap { item in
            let ti = base + item.laneOffset
            guard project.tracks.indices.contains(ti), project.tracks[ti].kind == item.trackKind else { return nil }
            var r = item.region.withFreshIDs()
            r.start = clampTimeline(origin.saturatingAdding(item.region.start))
            return (project.tracks[ti].id, r)
        }
        guard !placed.isEmpty else { return [] }
        let newIDs = placed.map(\.region.id)
        apply(placed.count == 1 ? "Paste Region" : "Paste Regions", overlapWinners: Set(newIDs)) { p in
            for item in placed {
                guard let ti = p.tracks.firstIndex(where: { $0.id == item.trackID }) else { continue }
                p.tracks[ti].regions.append(item.region)
            }
        }
        selection.regionIDs = Set(newIDs)
        return newIDs
    }
}
