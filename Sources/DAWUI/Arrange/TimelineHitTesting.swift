import CoreGraphics
import DAWCore
import Foundation

/// What lies under a point in the timeline.
enum TimelineHit: Equatable {
    enum Zone: Equatable { case body, leftEdge, rightEdge }
    case region(trackIndex: Int, regionID: UUID, zone: Zone)
    case lane(trackIndex: Int)
    case empty
}

/// Geometry snapshot used for hit-testing and drawing. All rects are in content space.
struct TimelineGeometry {
    var scale: TimelineScale
    var lanes: LaneLayout

    func rect(of region: Region, trackIndex: Int) -> CGRect {
        CGRect(x: scale.x(region.start), y: lanes.y(ofTrack: trackIndex) + 1,
               width: max(2, scale.width(region.length)), height: lanes.trackHeight - 2)
    }

    func hit(_ p: CGPoint, in project: Project) -> TimelineHit {
        guard let ti = lanes.trackIndex(atY: p.y), project.tracks.indices.contains(ti) else { return .empty }
        let edge = SoriLayout.regionEdgeHitWidth
        // Later regions are drawn on top, so search back to front.
        for r in project.tracks[ti].regions.reversed() {
            let rect = rect(of: r, trackIndex: ti)
            guard rect.insetBy(dx: -edge / 2, dy: 0).contains(p) else { continue }
            // Keep a usable body on very narrow regions.
            let e = min(edge, rect.width / 3)
            if p.x <= rect.minX + e { return .region(trackIndex: ti, regionID: r.id, zone: .leftEdge) }
            if p.x >= rect.maxX - e { return .region(trackIndex: ti, regionID: r.id, zone: .rightEdge) }
            return .region(trackIndex: ti, regionID: r.id, zone: .body)
        }
        return .lane(trackIndex: ti)
    }

    /// Ids of regions whose rect intersects `rect`.
    func regions(intersecting rect: CGRect, in project: Project) -> Set<UUID> {
        let rows = lanes.visibleTracks(top: rect.minY, height: rect.height)
        var ids = Set<UUID>()
        for ti in rows where project.tracks.indices.contains(ti) {
            for r in project.tracks[ti].regions where self.rect(of: r, trackIndex: ti).intersects(rect) {
                ids.insert(r.id)
            }
        }
        return ids
    }
}
