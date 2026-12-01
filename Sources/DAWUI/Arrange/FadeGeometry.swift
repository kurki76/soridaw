import CoreGraphics
import DAWCore

/// Pixel geometry of an audio region's fades at the current zoom. Pure, shared by drawing and hit-testing.
struct FadeGeometry {
    /// Handle square size (px) and the half-width of its hit area.
    static let handleSize: CGFloat = 7
    static let handleHitRadius: CGFloat = 6
    /// Height of the strip along the top edge where handles take the pointer.
    static let handleHitHeight: CGFloat = 9
    /// Regions narrower than this show no handles (edges need the room).
    static let minRegionWidthForHandles: CGFloat = 28

    let fadeIn: Double
    let fadeOut: Double
    let durationSeconds: Double
    let secondsPerPixel: Double

    init(region: Region, project: Project, scale: TimelineScale) {
        fadeIn = region.fadeInSeconds
        fadeOut = region.fadeOutSeconds
        durationSeconds = project.seconds(at: region.length)
        secondsPerPixel = project.seconds(at: ticksPerQuarter) / scale.pixelsPerQuarter
    }

    var fadeInWidth: CGFloat { CGFloat(fadeIn / max(secondsPerPixel, .ulpOfOne)) }
    var fadeOutWidth: CGFloat { CGFloat(fadeOut / max(secondsPerPixel, .ulpOfOne)) }

    /// Handle positions, kept inside the region so a zero fade still has a grabbable handle.
    func fadeInHandleX(in rect: CGRect) -> CGFloat {
        min(max(rect.minX + fadeInWidth, rect.minX + Self.handleSize / 2), rect.maxX - Self.handleSize / 2)
    }

    func fadeOutHandleX(in rect: CGRect) -> CGFloat {
        max(min(rect.maxX - fadeOutWidth, rect.maxX - Self.handleSize / 2), rect.minX + Self.handleSize / 2)
    }

    /// Linear fade gain (0...1) at `seconds` from the region start.
    func gain(atSeconds t: Double) -> Double {
        var g = 1.0
        if fadeIn > 0 { g = min(g, max(0, t / fadeIn)) }
        if fadeOut > 0 { g = min(g, max(0, (durationSeconds - t) / fadeOut)) }
        return g
    }

    /// Fades after dragging one handle by `dx` pixels from (`fadeIn`, `fadeOut`).
    /// The dragged fade stays within 0...(duration − other fade); the other fade is unchanged.
    func dragged(_ edge: TimelineHit.Zone, dx: CGFloat) -> (fadeIn: Double, fadeOut: Double) {
        let delta = Double(dx) * secondsPerPixel
        switch edge {
        case .fadeIn:
            return (min(max(0, fadeIn + delta), max(0, durationSeconds - fadeOut)), fadeOut)
        case .fadeOut:
            return (fadeIn, min(max(0, fadeOut - delta), max(0, durationSeconds - fadeIn)))
        default:
            return (fadeIn, fadeOut)
        }
    }
}
