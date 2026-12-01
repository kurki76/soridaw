import DAWCore
import Foundation

/// Pure helpers for take rows under expanded regions (comping).
enum TakeRows {
    /// The expanded region on `track` that spans `tick` and has a take for `row`.
    static func region(at tick: Tick, row: Int, in track: Track, expanded: Set<UUID>) -> Region? {
        track.regions.last { r in
            expanded.contains(r.id) && r.takes.count > row && tick >= r.start && tick < r.start + r.length
        }
    }

    /// Comp after painting `takeID` over the absolute range `from..<to` (later segments win in
    /// `setCompSegments`, which also clips, merges and sorts).
    static func comp(_ region: Region, adding takeID: UUID, from: Tick, to: Tick) -> [CompSegment] {
        let start = min(max(from - region.start, 0), region.length)
        let end = min(max(to - region.start, 0), region.length)
        guard end > start else { return region.compSegments }
        return region.compSegments + [CompSegment(start: start, length: end - start, takeID: takeID)]
    }

    /// Segments (relative ticks) that play `takeID`.
    static func segments(of takeID: UUID, in region: Region) -> [CompSegment] {
        region.compSegments.filter { $0.takeID == takeID }
    }

    /// Short badge text for a region header, e.g. "3 테이크" or "3 테이크 · 컴프".
    static func badge(_ region: Region) -> String? {
        guard !region.takes.isEmpty else { return nil }
        let comped = region.activeTakeID == nil && !region.compSegments.isEmpty
        return "\(region.takes.count) 테이크" + (comped ? " · 컴프" : "")
    }
}
