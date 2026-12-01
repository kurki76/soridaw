import Foundation

// Recording automation while the user moves a control (touch / latch). The whole pass is one
// undo step ("Write Automation"): it runs inside a store gesture, so every write is applied and
// sent to `onChange` immediately but only `endAutomationWrite` registers undo.
//
// Written points replace the lane's original points between the first and last written tick.
// - touch: on release the lane returns to its original curve (when it had points): original
//   points within `automationTouchReturnTicks` after the last write are replaced by one point
//   carrying the original value there, so the value glides back.
// - latch: the last written value is held up to the tick passed to `endAutomationWrite(at:)`
//   (typically where playback stopped); original points in between are replaced.

struct AutomationWriteSession {
    var owner: AutomationOwner
    var laneID: UUID
    var mode: AutomationMode
    var original: [AutomationPoint]
    var written: [AutomationPoint] = []
}

extension ProjectStore {
    /// How long a touch write takes to glide back to the lane's original curve.
    public static let automationTouchReturnTicks: Tick = 240

    /// True while an automation write pass is open.
    public var isWritingAutomation: Bool { automationWrite != nil && isInGesture }

    /// Starts writing to a lane. `mode` defaults to the owning track's or bus's mode when it is
    /// latch, otherwise touch (the master has no mode of its own and counts as read). An open pass
    /// is ended first.
    /// - Returns: false when the lane does not exist.
    @discardableResult
    public func beginAutomationWrite(owner: AutomationOwner, laneID: UUID, mode: AutomationMode? = nil) -> Bool {
        if automationWrite != nil { endAutomationWrite() }
        guard let lane = automationLane(owner: owner, laneID: laneID) else { return false }
        var resolved = mode ?? storedAutomationMode(of: owner)
        if resolved != .latch { resolved = .touch }
        beginGesture("Write Automation")
        automationWrite = AutomationWriteSession(owner: owner, laneID: laneID, mode: resolved, original: lane.points)
        return true
    }

    /// Records `value` (clamped to 0...1) at `tick`. Writing at or before an earlier written tick
    /// overwrites from there (scrubbing back). Runs of equal values are thinned to their ends.
    public func writeAutomation(value: Double, at tick: Tick) {
        guard var session = activeAutomationWrite(), value.isFinite else { return }
        let point = AutomationPoint(tick: clampTimeline(tick), value: min(max(value, 0), 1))
        session.written.removeAll { $0.tick >= point.tick }
        let n = session.written.count
        if n >= 2, session.written[n - 1].value == point.value, session.written[n - 2].value == point.value {
            session.written[n - 1].tick = point.tick
        } else {
            session.written.append(point)
        }
        automationWrite = session
        applyAutomationWrite(session, holdUntil: nil)
    }

    /// Finishes the pass as one undo step. For latch passes `tick` is where the held value ends
    /// (ignored when it is not after the last write). No-op without an open pass.
    public func endAutomationWrite(at tick: Tick? = nil) {
        guard let session = activeAutomationWrite() else { return }
        automationWrite = nil
        if !session.written.isEmpty {
            applyAutomationWrite(session, holdUntil: session.mode == .latch ? tick.map(clampTimeline) : nil,
                                 isFinal: true)
        }
        endGesture()
    }

    /// Abandons the pass and restores the lane as it was.
    public func cancelAutomationWrite() {
        guard activeAutomationWrite() != nil else { return }
        automationWrite = nil
        cancelGesture()
    }

    /// The owner's stored mode; the master has none and reads as `.read`.
    private func storedAutomationMode(of owner: AutomationOwner) -> AutomationMode {
        switch owner {
        case let .track(id): track(id: id)?.automationMode ?? .read
        case let .bus(id): bus(id: id)?.automationMode ?? .read
        case .master: .read
        }
    }

    /// The open session, dropping a stale one whose gesture was ended elsewhere (e.g. by undo).
    private func activeAutomationWrite() -> AutomationWriteSession? {
        guard let s = automationWrite else { return nil }
        guard isInGesture else { automationWrite = nil; return nil }
        return s
    }

    private func applyAutomationWrite(_ session: AutomationWriteSession, holdUntil: Tick?, isFinal: Bool = false) {
        guard let first = session.written.first, var last = session.written.last else { return }
        var written = session.written
        if let end = holdUntil, end > last.tick {
            last = AutomationPoint(tick: end, value: last.value)
            written.append(last)
        }
        var kept = session.original.filter { $0.tick < first.tick || $0.tick > last.tick }
        if isFinal, session.mode == .touch {
            let returnTick = last.tick.saturatingAdding(Self.automationTouchReturnTicks)
            let originalLane = AutomationLane(target: .volume, points: session.original)
            if let back = originalLane.value(at: returnTick) {
                kept.removeAll { $0.tick > last.tick && $0.tick <= returnTick }
                kept.append(AutomationPoint(tick: returnTick, value: back))
            }
        }
        let points = Self.sanitizedPoints(kept + written)
        updateLane(owner: session.owner, laneID: session.laneID, actionName: "Write Automation") { $0.points = points }
    }
}
