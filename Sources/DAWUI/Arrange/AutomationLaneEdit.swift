import CoreGraphics
import DAWCore
import Foundation

/// One press on an automation lane of any owner (track, bus, master): dragging a point, or dragging a
/// time range / clicking to add a point. Shared by the track sub-rows (`TimelineInteraction`) and the
/// bus & master section (`ArrangeBusLaneInteraction`) so both edit the same way.
/// Points are content-space x and lane-frame y (see `geometry`).
struct AutomationLaneEdit {
    enum Kind: Equatable {
        case point(index: Int, original: [AutomationPoint])
        case range(origin: CGPoint)
    }

    let owner: AutomationOwner
    let laneID: UUID
    let geometry: AutomationGeometry
    let kind: Kind

    /// Starts an edit at `p`; a press near a point selects it. Nil when the lane does not exist.
    @MainActor
    init?(owner: AutomationOwner, laneID: UUID, geometry: AutomationGeometry, at p: CGPoint,
          store: ProjectStore, ui: ArrangeViewState) {
        guard let lane = store.automationLane(owner: owner, laneID: laneID) else { return nil }
        self.owner = owner; self.laneID = laneID; self.geometry = geometry
        if let index = geometry.pointIndex(near: p, in: lane.points) {
            kind = .point(index: index, original: lane.points)
            ui.automationSelection = AutomationSelection(owner: owner, laneID: laneID, pointIndex: index)
        } else {
            kind = .range(origin: p)
        }
    }

    /// Index of the pressed point (nil for a range press); used for double-click detection.
    var pointIndex: Int? {
        if case let .point(index, _) = kind { return index }
        return nil
    }

    /// Drag update: returns the previewed points of a point drag; a range drag updates the selection and returns nil.
    @MainActor
    func drag(to current: CGPoint, dx: CGFloat, project: Project, ui: ArrangeViewState, bypassSnap: Bool) -> [AutomationPoint]? {
        switch kind {
        case let .point(index, original):
            guard original.indices.contains(index) else { return nil }
            let tick = ui.snap.snap(original[index].tick + ui.scale.tick(dx), in: project, bypass: bypassSnap)
            ui.automationSelection = AutomationSelection(owner: owner, laneID: laneID, pointIndex: index)
            return AutomationGeometry.moved(original, index: index, toTick: tick, value: geometry.value(atY: current.y))
        case let .range(origin):
            let a = ui.snap.snap(ui.scale.tick(min(origin.x, current.x)), in: project, bypass: bypassSnap)
            let b = ui.snap.snap(ui.scale.tick(max(origin.x, current.x)), in: project, bypass: bypassSnap)
            ui.automationSelection = AutomationSelection(owner: owner, laneID: laneID, range: b > a ? a...b : nil)
            return nil
        }
    }

    /// Click without drag: a double-click on a point deletes it; a click on empty lane adds a point there
    /// (snapped, inheriting the curve of the point before it) and selects it.
    @MainActor
    func click(isDouble: Bool, store: ProjectStore, ui: ArrangeViewState, bypassSnap: Bool) {
        switch kind {
        case let .point(index, _):
            guard isDouble else { return }
            var points = store.automationLane(owner: owner, laneID: laneID)?.points ?? []
            guard points.indices.contains(index) else { return }
            points.remove(at: index)
            store.setAutomationPoints(owner: owner, laneID: laneID, points)
            ui.automationSelection = nil
        case let .range(origin):
            guard let lane = store.automationLane(owner: owner, laneID: laneID) else { return }
            let tick = ui.snap.snap(ui.scale.tick(origin.x), in: store.project, bypass: bypassSnap)
            let curve = lane.points.last { $0.tick <= tick }?.curve ?? .linear
            store.addAutomationPoint(owner: owner, laneID: laneID,
                                     AutomationPoint(tick: tick, value: geometry.value(atY: origin.y), curve: curve))
            let index = store.automationLane(owner: owner, laneID: laneID)?.points.lastIndex { $0.tick == tick }
            ui.automationSelection = AutomationSelection(owner: owner, laneID: laneID, pointIndex: index)
        }
    }

    /// Commits a point drag as one undo step (no-op when nothing moved).
    @MainActor
    func commit(_ points: [AutomationPoint], store: ProjectStore) {
        guard case let .point(_, original) = kind, points != original else { return }
        store.setAutomationPoints(owner: owner, laneID: laneID, points)
    }
}
