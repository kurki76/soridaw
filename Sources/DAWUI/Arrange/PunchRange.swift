import DAWCore
import Foundation

/// Punch-in/out range for recording. Owned by the UI and pushed to the engine with `setPunch`, so the
/// ruler and the transport toggle keep working even when an engine ignores punch.
public struct PunchRange: Equatable, Sendable {
    public var isEnabled = false
    public var start: Tick = 0
    public var end: Tick = ticksPerQuarter * 16

    public init(isEnabled: Bool = false, start: Tick = 0, end: Tick = ticksPerQuarter * 16) {
        self.isEnabled = isEnabled; self.start = start; self.end = end
    }

    public var isValid: Bool { end > start }
}
