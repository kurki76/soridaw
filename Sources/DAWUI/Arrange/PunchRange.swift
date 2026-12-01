import DAWCore
import Foundation

/// Punch-in/out range for recording. Owned by the UI and pushed to the engine with `setPunch`, so the
/// ruler and the transport toggle keep working even when an engine ignores punch.
public struct PunchRange: Equatable, Sendable {
    public var isEnabled = false
    public var start: Tick = 0
    /// `end <= start` = no range set yet (nothing is drawn).
    public var end: Tick = 0

    public init(isEnabled: Bool = false, start: Tick = 0, end: Tick = 0) {
        self.isEnabled = isEnabled; self.start = start; self.end = end
    }

    public var isValid: Bool { end > start }
}

/// Punch bar on the ruler: hit zones and drag math (content-space x).
enum RulerPunch {
    enum Zone: Equatable { case leftEdge, rightEdge, body }

    /// Vertical band of the punch bar inside the ruler.
    static let band: ClosedRange<CGFloat> = 10...15
    static let edgeReach: CGFloat = 5

    static func zone(x: CGFloat, y: CGFloat, punch: PunchRange, scale: TimelineScale) -> Zone? {
        guard punch.isValid, band.contains(y) else { return nil }
        let x0 = scale.x(punch.start), x1 = scale.x(punch.end)
        guard x >= x0 - edgeReach, x <= x1 + edgeReach else { return nil }
        if abs(x - x0) <= edgeReach { return .leftEdge }
        if abs(x - x1) <= edgeReach { return .rightEdge }
        return .body
    }

    /// Range after dragging `zone` of `original` by `dx` px; snapped, never inverted or negative.
    static func dragged(_ original: PunchRange, zone: Zone, dx: CGFloat, scale: TimelineScale,
                        project: Project, snap: SnapGrid, bypassSnap: Bool = false) -> PunchRange {
        let grid = snap == .off ? SnapGrid.beat : snap
        var p = original
        let delta = scale.tick(dx)
        switch zone {
        case .leftEdge:
            p.start = min(grid.snap(original.start + delta, in: project, bypass: bypassSnap), original.end - 1)
        case .rightEdge:
            p.end = max(grid.snap(original.end + delta, in: project, bypass: bypassSnap), original.start + 1)
        case .body:
            let start = grid.snap(original.start + delta, in: project, bypass: bypassSnap)
            p.start = start
            p.end = start + (original.end - original.start)
        }
        return p
    }

    /// New enabled range from an ⌥-drag between two content-space x positions (nil if empty).
    static func range(from a: CGFloat, to b: CGFloat, scale: TimelineScale, project: Project,
                      snap: SnapGrid, bypassSnap: Bool = false) -> PunchRange? {
        let grid = snap == .off ? SnapGrid.beat : snap
        let t0 = grid.snap(scale.tick(min(a, b)), in: project, bypass: bypassSnap)
        let t1 = grid.snap(scale.tick(max(a, b)), in: project, bypass: bypassSnap)
        return t1 > t0 ? PunchRange(isEnabled: true, start: t0, end: t1) : nil
    }
}
