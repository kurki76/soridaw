import CoreGraphics
import DAWCore
import Foundation

/// One automation lane shown in the bus & master section.
struct ArrangeBusLaneRow: Hashable, Identifiable {
    let owner: AutomationOwner
    let laneID: UUID
    var id: UUID { laneID }
}

/// Rows and size of the "버스·마스터" automation section (master lanes first, then each bus in mixer order).
enum ArrangeBusLanes {
    static func rows(in project: Project) -> [ArrangeBusLaneRow] {
        project.masterAutomation.map { ArrangeBusLaneRow(owner: .master, laneID: $0.id) }
            + project.buses.flatMap { bus in bus.automation.map { ArrangeBusLaneRow(owner: .bus(bus.id), laneID: $0.id) } }
    }

    static func lane(_ row: ArrangeBusLaneRow, in project: Project) -> AutomationLane? {
        switch row.owner {
        case .master: project.masterAutomation.first { $0.id == row.laneID }
        case let .bus(id): project.buses.first { $0.id == id }?.automation.first { $0.id == row.laneID }
        case .track: nil
        }
    }

    /// Height of the lane area: up to `busSectionMaxVisibleLanes` lanes, then it scrolls. An expanded
    /// section without lanes keeps one short hint row.
    static func lanesHeight(rowCount: Int, isExpanded: Bool) -> CGFloat {
        guard isExpanded else { return 0 }
        guard rowCount > 0 else { return SoriLayout.takeRowHeight }
        return CGFloat(min(rowCount, SoriLayout.busSectionMaxVisibleLanes)) * SoriLayout.automationLaneHeight
    }

    /// Bus colour index of the owner (the master uses nil = accent).
    static func colorIndex(_ owner: AutomationOwner, in project: Project) -> Int? {
        if case let .bus(id) = owner { return project.buses.first { $0.id == id }?.colorIndex }
        return nil
    }
}

/// Pointer editing on a bus or master lane: the same gestures as track lanes (`AutomationLaneEdit`).
/// Points are content-space x and lane-local y (top 0).
@MainActor
@Observable
final class ArrangeBusLaneInteraction {
    private static let dragThreshold: CGFloat = 3

    private(set) var preview: DragPreview = .none
    @ObservationIgnored private var edit: AutomationLaneEdit?
    @ObservationIgnored private var isDragging = false
    @ObservationIgnored private var lastClick: (laneID: UUID, index: Int, time: TimeInterval)?

    func changed(_ row: ArrangeBusLaneRow, start: CGPoint, current: CGPoint, height: CGFloat,
                 store: ProjectStore, ui: ArrangeViewState, bypassSnap: Bool) {
        if edit == nil { begin(row, at: start, height: height, store: store, ui: ui) }
        let dx = current.x - start.x, dy = current.y - start.y
        if !isDragging, hypot(dx, dy) < Self.dragThreshold { return }
        isDragging = true
        guard let edit else { return }
        if let points = edit.drag(to: current, dx: dx, project: store.project, ui: ui, bypassSnap: bypassSnap) {
            preview = .automation(laneID: edit.laneID, points: points)
        }
    }

    func ended(_ row: ArrangeBusLaneRow, start: CGPoint, height: CGFloat, store: ProjectStore, ui: ArrangeViewState,
               bypassSnap: Bool, now: TimeInterval, doubleClickInterval: TimeInterval) {
        if edit == nil { begin(row, at: start, height: height, store: store, ui: ui) }
        defer { edit = nil; isDragging = false; preview = .none }
        guard let edit else { return }
        if isDragging {
            if case let .automation(_, points) = preview { edit.commit(points, store: store) }
            return
        }
        guard let index = edit.pointIndex else {
            lastClick = nil
            edit.click(isDouble: false, store: store, ui: ui, bypassSnap: bypassSnap)
            return
        }
        let isDouble = lastClick.map { $0.laneID == edit.laneID && $0.index == index && now - $0.time <= doubleClickInterval } ?? false
        edit.click(isDouble: isDouble, store: store, ui: ui, bypassSnap: bypassSnap)
        lastClick = isDouble ? nil : (edit.laneID, index, now)
    }

    private func begin(_ row: ArrangeBusLaneRow, at p: CGPoint, height: CGFloat, store: ProjectStore, ui: ArrangeViewState) {
        store.selection.regionIDs = []
        let geo = AutomationGeometry(scale: ui.scale, top: 0, height: height)
        edit = AutomationLaneEdit(owner: row.owner, laneID: row.laneID, geometry: geo, at: p, store: store, ui: ui)
    }
}
