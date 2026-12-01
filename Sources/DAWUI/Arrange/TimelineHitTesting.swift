import CoreGraphics
import DAWCore
import Foundation

/// What lies under a point in the timeline.
enum TimelineHit: Equatable {
    enum Zone: Equatable { case body, leftEdge, rightEdge, fadeIn, fadeOut }
    case region(trackIndex: Int, regionID: UUID, zone: Zone)
    case lane(trackIndex: Int)
    /// A take row or automation lane under a track.
    case subRow(trackIndex: Int, row: LaneRow)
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
        guard let (ti, row) = lanes.row(atY: p.y), project.tracks.indices.contains(ti) else { return .empty }
        if let row { return .subRow(trackIndex: ti, row: row) }
        let edge = SoriLayout.regionEdgeHitWidth
        // Later regions are drawn on top, so search back to front.
        for r in project.tracks[ti].regions.reversed() {
            let rect = rect(of: r, trackIndex: ti)
            guard rect.insetBy(dx: -edge / 2, dy: 0).contains(p) else { continue }
            if let fade = fadeZone(p, region: r, rect: rect, project: project) {
                return .region(trackIndex: ti, regionID: r.id, zone: fade)
            }
            // Keep a usable body on very narrow regions.
            let e = min(edge, rect.width / 3)
            if p.x <= rect.minX + e { return .region(trackIndex: ti, regionID: r.id, zone: .leftEdge) }
            if p.x >= rect.maxX - e { return .region(trackIndex: ti, regionID: r.id, zone: .rightEdge) }
            return .region(trackIndex: ti, regionID: r.id, zone: .body)
        }
        return .lane(trackIndex: ti)
    }

    /// Fade handle under `p` on an audio region's top edge (the nearer one when both are in reach).
    func fadeZone(_ p: CGPoint, region r: Region, rect: CGRect, project: Project) -> TimelineHit.Zone? {
        guard case .audio = r.content, rect.width >= FadeGeometry.minRegionWidthForHandles,
              p.y <= rect.minY + FadeGeometry.handleHitHeight else { return nil }
        let fades = FadeGeometry(region: r, project: project, scale: scale)
        let dIn = abs(p.x - fades.fadeInHandleX(in: rect))
        let dOut = abs(p.x - fades.fadeOutHandleX(in: rect))
        let reach = FadeGeometry.handleHitRadius
        guard min(dIn, dOut) <= reach else { return nil }
        return dIn <= dOut ? .fadeIn : .fadeOut
    }

    /// Ids of regions whose rect intersects `rect`.
    func regions(intersecting rect: CGRect, in project: Project) -> Set<UUID> {
        let rows = lanes.visibleTracks(top: rect.minY, height: rect.height)
        var ids = Set<UUID>()
        for ti in rows where project.tracks.indices.contains(ti) {
            let laneY = lanes.y(ofTrack: ti)
            guard rect.maxY >= laneY, rect.minY <= laneY + lanes.trackHeight else { continue }
            for r in project.tracks[ti].regions where self.rect(of: r, trackIndex: ti).intersects(rect) {
                ids.insert(r.id)
            }
        }
        return ids
    }
}
