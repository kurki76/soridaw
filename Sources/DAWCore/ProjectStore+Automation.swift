import Foundation

// Automation lanes on tracks, buses and the master (contract v3). Each call is one undo step.
// Points are always stored sorted by tick (stable for equal ticks, which makes a vertical jump),
// with values clamped to 0...1. Interpolation is `AutomationLane.value(at:)` from the contract.
// Lanes belong to their owner, so moving or copying regions never moves automation.

/// Who owns an automation lane.
public enum AutomationOwner: Hashable, Sendable {
    case track(UUID)
    case bus(UUID)
    /// The master bus (volume only in M3).
    case master
}

extension ProjectStore {
    // MARK: Lookup

    /// Lanes of `owner` (empty when it does not exist).
    public func automationLanes(owner: AutomationOwner) -> [AutomationLane] {
        Self.lanes(of: owner, in: project) ?? []
    }

    public func automationLane(owner: AutomationOwner, laneID: UUID) -> AutomationLane? {
        automationLanes(owner: owner).first { $0.id == laneID }
    }

    /// True when `target` can be automated on `owner`: tracks take volume, pan, mute, their own
    /// sends and their own effect slots; buses volume, pan, mute and their effect slots; the
    /// master only volume.
    public func canAutomate(_ target: AutomationTarget, owner: AutomationOwner) -> Bool {
        switch (owner, target) {
        case (.master, .volume): return true
        case (.master, _): return false
        case (_, .volume), (_, .pan), (_, .mute): return Self.lanes(of: owner, in: project) != nil
        case let (.track(id), .sendLevel(sendID)): return track(id: id)?.sends.contains { $0.id == sendID } ?? false
        case (.bus, .sendLevel): return false
        case let (.track(id), .effect(slotID, key)):
            return !key.isEmpty && (track(id: id)?.effects.contains { $0.id == slotID } ?? false)
        case let (.bus(id), .effect(slotID, key)):
            return !key.isEmpty && (bus(id: id)?.effects.contains { $0.id == slotID } ?? false)
        }
    }

    // MARK: Lanes

    /// Adds an empty lane for `target`. When the owner already has a lane for that target its id
    /// is returned unchanged.
    /// - Returns: the lane id, or nil when the owner is missing or the target is not valid for it.
    @discardableResult
    public func addAutomationLane(owner: AutomationOwner, target: AutomationTarget) -> UUID? {
        guard canAutomate(target, owner: owner) else { return nil }
        if let existing = automationLanes(owner: owner).first(where: { $0.target == target }) { return existing.id }
        let lane = AutomationLane(target: target)
        updateLanes(owner: owner, actionName: "Add Automation Lane") { $0.append(lane) }
        return lane.id
    }

    public func removeAutomationLane(owner: AutomationOwner, laneID: UUID) {
        updateLanes(owner: owner, actionName: "Delete Automation Lane") { $0.removeAll { $0.id == laneID } }
    }

    /// Replaces a lane's points: ticks clamped to the timeline, values to 0...1 (non-finite
    /// values are dropped), then stably sorted by tick.
    public func setAutomationPoints(owner: AutomationOwner, laneID: UUID, _ points: [AutomationPoint]) {
        let cleaned = Self.sanitizedPoints(points)
        updateLane(owner: owner, laneID: laneID, actionName: "Edit Automation") { $0.points = cleaned }
    }

    /// Adds one point (replacing a point at the same tick).
    public func addAutomationPoint(owner: AutomationOwner, laneID: UUID, _ point: AutomationPoint) {
        guard let p = Self.sanitizedPoints([point]).first else { return }
        updateLane(owner: owner, laneID: laneID, actionName: "Add Automation Point") { lane in
            lane.points = Self.sanitizedPoints(lane.points.filter { $0.tick != p.tick } + [p])
        }
    }

    /// Removes the points whose tick lies in `range`.
    public func removeAutomationPoints(owner: AutomationOwner, laneID: UUID, in range: ClosedRange<Tick>) {
        updateLane(owner: owner, laneID: laneID, actionName: "Delete Automation Points") {
            $0.points.removeAll { range.contains($0.tick) }
        }
    }

    public func setAutomationLaneEnabled(owner: AutomationOwner, laneID: UUID, _ isEnabled: Bool) {
        updateLane(owner: owner, laneID: laneID, actionName: isEnabled ? "Enable Automation" : "Disable Automation") {
            $0.isEnabled = isEnabled
        }
    }

    /// Sets how a track plays/records automation.
    public func setAutomationMode(trackID: UUID, _ mode: AutomationMode) {
        updateTrack(id: trackID, actionName: "Automation Mode") { $0.automationMode = mode }
    }

    /// Sets how a bus plays/records automation (one undo step; setting the current mode adds none).
    public func setAutomationMode(busID: UUID, _ mode: AutomationMode) {
        updateBus(id: busID, actionName: "Automation Mode") { $0.automationMode = mode }
    }

    /// Removes an effect slot from a track and the track lanes that target it.
    public func removeTrackEffect(trackID: UUID, slotID: UUID) {
        updateTrack(id: trackID, actionName: "Remove Effect") { t in
            t.effects.removeAll { $0.id == slotID }
            t.automation.removeAll { $0.target.effectSlotID == slotID }
        }
    }

    // MARK: Helpers

    static func sanitizedPoints(_ points: [AutomationPoint]) -> [AutomationPoint] {
        points.enumerated()
            .filter { $0.element.value.isFinite }
            .map { i, p in (i, AutomationPoint(tick: clampTimeline(p.tick), value: min(max(p.value, 0), 1), curve: p.curve)) }
            .sorted { ($0.1.tick, $0.0) < ($1.1.tick, $1.0) }
            .map(\.1)
    }

    static func lanes(of owner: AutomationOwner, in p: Project) -> [AutomationLane]? {
        switch owner {
        case let .track(id): return p.tracks.first { $0.id == id }?.automation
        case let .bus(id): return p.buses.first { $0.id == id }?.automation
        case .master: return p.masterAutomation
        }
    }

    static func setLanes(_ lanes: [AutomationLane], of owner: AutomationOwner, in p: inout Project) {
        switch owner {
        case let .track(id):
            if let i = p.tracks.firstIndex(where: { $0.id == id }) { p.tracks[i].automation = lanes }
        case let .bus(id):
            if let i = p.buses.firstIndex(where: { $0.id == id }) {
                var buses = p.buses
                buses[i].automation = lanes
                p.buses = buses
            }
        case .master:
            p.masterAutomation = lanes
        }
    }

    func updateLanes(owner: AutomationOwner, actionName: String, _ change: (inout [AutomationLane]) -> Void) {
        apply(actionName) { p in
            guard var lanes = Self.lanes(of: owner, in: p) else { return }
            change(&lanes)
            Self.setLanes(lanes, of: owner, in: &p)
        }
    }

    func updateLane(owner: AutomationOwner, laneID: UUID, actionName: String, _ change: (inout AutomationLane) -> Void) {
        updateLanes(owner: owner, actionName: actionName) { lanes in
            guard let i = lanes.firstIndex(where: { $0.id == laneID }) else { return }
            change(&lanes[i])
        }
    }
}
