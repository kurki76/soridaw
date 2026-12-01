import Foundation

// Contract v3.2 punch range saved with the project. One undo step; unchanged values add none.

extension ProjectStore {
    /// Stores the punch-in/out range. Ticks are clamped to 0...maxTimelineTick, a reversed range
    /// is swapped, and an empty range is widened to 1 tick (end moves right, or start left at the
    /// timeline limit).
    public func setPunch(_ settings: PunchSettings) {
        let normalized = Self.normalizedPunch(settings)
        apply("Punch Range") { $0.punch = normalized }
    }

    static func normalizedPunch(_ settings: PunchSettings) -> PunchSettings {
        var start = clampTimeline(settings.start)
        var end = clampTimeline(settings.end)
        if end < start { swap(&start, &end) }
        if end == start {
            if end < maxTimelineTick { end += 1 } else { start -= 1 }
        }
        return PunchSettings(isEnabled: settings.isEnabled, start: start, end: end)
    }
}
