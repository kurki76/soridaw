import AppKit
import DAWCore
import Observation
import SwiftUI

/// Turns pointer gestures on the timeline into selection changes and `ProjectStore` edits.
/// While dragging only `preview` changes; the store is touched once, on release.
@MainActor
@Observable
final class TimelineInteraction {
    private enum Session {
        case move(anchorID: UUID, anchorStart: Tick, ids: Set<UUID>, wasSelected: Bool)
        case resize(id: UUID, edge: TimelineHit.Zone, start: Tick, length: Tick)
        case fade(id: UUID, edge: TimelineHit.Zone, geometry: FadeGeometry)
        case rubberBand(origin: CGPoint, base: Set<UUID>)
        case lane(trackIndex: Int, origin: CGPoint)
        case automationPoint(trackID: UUID, laneID: UUID, index: Int, original: [AutomationPoint], geometry: AutomationGeometry)
        case automationLane(trackID: UUID, laneID: UUID, origin: CGPoint, geometry: AutomationGeometry)
        case take(regionID: UUID, takeID: UUID, originTick: Tick)
    }

    /// Pixels of travel before a press becomes a drag.
    private static let dragThreshold: CGFloat = 3
    private static let minimumRegionLength: Tick = ticksPerQuarter / 16

    private(set) var preview: DragPreview = .none
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private var isDragging = false
    @ObservationIgnored private var lastClick: (id: UUID?, track: Int?, time: TimeInterval)?

    /// Called on region double-click.
    @ObservationIgnored var onOpenRegion: (UUID) -> Void = { _ in }

    // MARK: Gesture entry points (points are in content space)

    func changed(start: CGPoint, current: CGPoint, store: ProjectStore, ui: ArrangeViewState) {
        if session == nil { begin(at: start, store: store, ui: ui) }
        let dx = current.x - start.x, dy = current.y - start.y
        if !isDragging, hypot(dx, dy) < Self.dragThreshold { return }
        isDragging = true
        update(dx: dx, dy: dy, start: start, current: current, store: store, ui: ui)
    }

    func ended(start: CGPoint, current: CGPoint, store: ProjectStore, ui: ArrangeViewState) {
        if session == nil { begin(at: start, store: store, ui: ui) }
        if isDragging { commit(store: store) } else { click(store: store, ui: ui) }
        session = nil
        isDragging = false
        preview = .none
    }

    // MARK: Phases

    private func begin(at p: CGPoint, store: ProjectStore, ui: ArrangeViewState) {
        let project = store.project
        let geometry = TimelineGeometry(scale: ui.scale, lanes: ui.lanes(for: project))
        let shift = NSEvent.modifierFlags.contains(.shift)

        let hit = geometry.hit(p, in: project)
        if case .subRow = hit {} else { ui.automationSelection = nil }
        switch hit {
        case let .subRow(ti, row):
            beginSubRow(ti, row: row, at: p, geometry: geometry, store: store, ui: ui)
        case let .region(ti, id, zone):
            store.selection.trackID = project.tracks[ti].id
            let wasSelected = store.selection.regionIDs.contains(id)
            if !wasSelected {
                if shift { store.selection.regionIDs.insert(id) } else { store.selection.regionIDs = [id] }
            }
            guard let region = project.tracks[ti].regions.first(where: { $0.id == id }) else { return }
            switch zone {
            case .body:
                session = .move(anchorID: id, anchorStart: region.start, ids: store.selection.regionIDs, wasSelected: wasSelected)
            case .fadeIn, .fadeOut:
                session = .fade(id: id, edge: zone, geometry: FadeGeometry(region: region, project: project, scale: ui.scale))
            case .leftEdge, .rightEdge:
                session = .resize(id: id, edge: zone, start: region.start, length: region.length)
            }
        case let .lane(ti):
            store.selection.trackID = project.tracks[ti].id
            session = .lane(trackIndex: ti, origin: p)
        case .empty:
            session = .rubberBand(origin: p, base: shift ? store.selection.regionIDs : [])
        }
    }

    private func update(dx: CGFloat, dy: CGFloat, start: CGPoint, current: CGPoint, store: ProjectStore, ui: ArrangeViewState) {
        let project = store.project
        let map = project.meterMap
        let bypassSnap = NSEvent.modifierFlags.contains(.command)

        switch session {
        case let .move(_, anchorStart, ids, _):
            let snapped = ui.snap.snap(anchorStart + ui.scale.tick(dx), map, bypass: bypassSnap)
            let lanes = ui.lanes(for: project)
            let deltaTracks: Int
            if let from = lanes.trackIndex(atY: start.y) {
                let to = lanes.trackIndex(atY: max(0, current.y)) ?? (current.y < 0 ? 0 : project.tracks.count - 1)
                deltaTracks = to - from
            } else {
                deltaTracks = Int((dy / max(ui.trackHeight, 1)).rounded())
            }
            let placements = RegionEdits.placements(in: project, ids: ids, deltaTicks: snapped - anchorStart, deltaTracks: deltaTracks)
            preview = .move(placements: placements, copy: NSEvent.modifierFlags.contains(.option))

        case let .resize(id, edge, s, l):
            let minLen = Self.minimumRegionLength
            if edge == .leftEdge {
                let newStart = min(max(0, ui.snap.snap(s + ui.scale.tick(dx), map, bypass: bypassSnap)), s + l - minLen)
                preview = .resize(id: id, start: newStart, length: s + l - newStart)
            } else {
                let newEnd = max(ui.snap.snap(s + l + ui.scale.tick(dx), map, bypass: bypassSnap), s + minLen)
                preview = .resize(id: id, start: s, length: newEnd - s)
            }

        case let .fade(id, edge, fades):
            let values = fades.dragged(edge, dx: dx)
            preview = .fade(id: id, fadeIn: values.fadeIn, fadeOut: values.fadeOut)

        case let .rubberBand(origin, base):
            rubberBand(from: origin, to: current, base: base, store: store, ui: ui)

        case let .lane(_, origin):
            // Dragging from an empty lane starts a rubber band too.
            let shift = NSEvent.modifierFlags.contains(.shift)
            session = .rubberBand(origin: origin, base: shift ? store.selection.regionIDs : [])
            rubberBand(from: origin, to: current, base: shift ? store.selection.regionIDs : [], store: store, ui: ui)

        case let .automationPoint(trackID, laneID, index, original, geo):
            let tick = ui.snap.snap(original[index].tick + ui.scale.tick(dx), in: project, bypass: bypassSnap)
            let points = AutomationGeometry.moved(original, index: index, toTick: tick, value: geo.value(atY: current.y))
            preview = .automation(laneID: laneID, points: points)
            ui.automationSelection = AutomationSelection(trackID: trackID, laneID: laneID, pointIndex: index)

        case let .automationLane(trackID, laneID, origin, _):
            let a = ui.snap.snap(ui.scale.tick(min(origin.x, current.x)), in: project, bypass: bypassSnap)
            let b = ui.snap.snap(ui.scale.tick(max(origin.x, current.x)), in: project, bypass: bypassSnap)
            ui.automationSelection = AutomationSelection(trackID: trackID, laneID: laneID, range: b > a ? a...b : nil)

        case let .take(regionID, takeID, originTick):
            guard let region = store.region(id: regionID)?.region else { return }
            let tick = ui.snap.snap(ui.scale.tick(current.x), in: project, bypass: bypassSnap)
            let lo = min(max(min(originTick, tick), region.start), region.start + region.length)
            let hi = min(max(max(originTick, tick), region.start), region.start + region.length)
            preview = hi > lo ? .comp(regionID: regionID, takeID: takeID, start: lo, end: hi) : .none

        case nil:
            break
        }
    }

    // MARK: Sub-rows (automation lanes and take rows)

    private func beginSubRow(_ ti: Int, row: LaneRow, at p: CGPoint, geometry: TimelineGeometry,
                             store: ProjectStore, ui: ArrangeViewState) {
        let track = store.project.tracks[ti]
        store.selection.trackID = track.id
        switch row {
        case let .automation(laneID):
            guard let lane = track.automation.first(where: { $0.id == laneID }),
                  let frame = geometry.lanes.frame(of: row, track: ti) else { return }
            store.selection.regionIDs = []
            let geo = AutomationGeometry(scale: ui.scale, top: frame.y, height: frame.height)
            if let index = geo.pointIndex(near: p, in: lane.points) {
                session = .automationPoint(trackID: track.id, laneID: laneID, index: index, original: lane.points, geometry: geo)
                ui.automationSelection = AutomationSelection(trackID: track.id, laneID: laneID, pointIndex: index)
            } else {
                session = .automationLane(trackID: track.id, laneID: laneID, origin: p, geometry: geo)
            }
        case let .take(index):
            ui.automationSelection = nil
            let tick = ui.scale.tick(p.x)
            guard let region = TakeRows.region(at: tick, row: index, in: track, expanded: ui.expandedTakeRegionIDs) else { return }
            store.selection.regionIDs = [region.id]
            let origin = ui.snap.snap(tick, in: store.project, bypass: NSEvent.modifierFlags.contains(.command))
            session = .take(regionID: region.id, takeID: region.takes[index].id, originTick: origin)
        }
    }

    private func clickSubRow(store: ProjectStore, ui: ArrangeViewState, now: TimeInterval,
                             isDouble: (UUID?, Int?) -> Bool) {
        switch session {
        case let .automationPoint(trackID, laneID, index, _, _):
            if isDouble(laneID, index) {
                lastClick = nil
                var points = store.automationLane(owner: .track(trackID), laneID: laneID)?.points ?? []
                guard points.indices.contains(index) else { return }
                points.remove(at: index)
                store.setAutomationPoints(owner: .track(trackID), laneID: laneID, points)
                ui.automationSelection = nil
                return
            }
            lastClick = (laneID, index, now)
        case let .automationLane(trackID, laneID, origin, geo):
            lastClick = nil
            guard let lane = store.automationLane(owner: .track(trackID), laneID: laneID) else { return }
            let tick = ui.snap.snap(ui.scale.tick(origin.x), in: store.project, bypass: NSEvent.modifierFlags.contains(.command))
            let curve = lane.points.last { $0.tick <= tick }?.curve ?? .linear
            store.addAutomationPoint(owner: .track(trackID), laneID: laneID,
                                     AutomationPoint(tick: tick, value: geo.value(atY: origin.y), curve: curve))
            let index = store.automationLane(owner: .track(trackID), laneID: laneID)?.points.lastIndex { $0.tick == tick }
            ui.automationSelection = AutomationSelection(trackID: trackID, laneID: laneID, pointIndex: index)
        case let .take(regionID, takeID, _):
            if isDouble(takeID, nil) {
                lastClick = nil
                store.setActiveTake(regionID: regionID, takeID: takeID)
                return
            }
            lastClick = (takeID, nil, now)
        default:
            break
        }
    }

    private func rubberBand(from a: CGPoint, to b: CGPoint, base: Set<UUID>, store: ProjectStore, ui: ArrangeViewState) {
        let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        let geometry = TimelineGeometry(scale: ui.scale, lanes: ui.lanes(for: store.project))
        preview = .rubberBand(rect)
        let hits = geometry.regions(intersecting: rect, in: store.project)
        let next = base.union(hits)
        if store.selection.regionIDs != next { store.selection.regionIDs = next }
    }

    private func commit(store: ProjectStore) {
        switch (session, preview) {
        case let (.move(_, _, ids, _), .move(placements, copy)):
            let moved = placements.contains { id, p in
                guard let (tid, r) = store.region(id: id) else { return false }
                return p.start != r.start || store.project.tracks[p.trackIndex].id != tid
            }
            guard moved || copy else { return }
            let staysOnTracks = placements.allSatisfy { id, p in
                store.region(id: id)?.trackID == store.project.tracks[p.trackIndex].id
            }
            if !copy, ids.count == 1, let (id, p) = placements.first {
                store.moveRegion(id: id, toTrack: store.project.tracks[p.trackIndex].id, start: p.start)
            } else if !copy, staysOnTracks, let (id, p) = placements.first, let old = store.region(id: id)?.region {
                store.moveRegions(ids: Set(placements.keys), by: p.start - old.start)
            } else {
                // Cross-track moves and ⌥-copies have no single core call; one apply keeps them one undo step.
                var newIDs = Set<UUID>()
                store.apply(copy ? "Copy Regions" : "Move Regions") { project in
                    newIDs = RegionEdits.move(&project, placements: placements, copy: copy)
                }
                store.selection.regionIDs = newIDs
            }

        case let (.resize(id, edge, s, l), .resize(_, newStart, newLength)):
            guard newStart != s || newLength != l else { return }
            if edge == .rightEdge {
                store.resizeRegion(id: id, start: s, length: newLength)
            } else {
                // Content stays anchored; notes, controllers, takes and comp segments follow (core-model).
                store.trimRegion(id: id, start: newStart, end: s + l)
            }

        case let (.fade(id, _, fades), .fade(_, fadeIn, fadeOut)):
            guard fadeIn != fades.fadeIn || fadeOut != fades.fadeOut else { return }
            store.setRegionFades(id: id, fadeIn: fadeIn, fadeOut: fadeOut)

        case let (.automationPoint(trackID, laneID, _, original, _), .automation(_, points)):
            guard points != original else { return }
            store.setAutomationPoints(owner: .track(trackID), laneID: laneID, points)

        case let (.take(regionID, _, _), .comp(_, takeID, start, end)):
            guard let region = store.region(id: regionID)?.region else { return }
            store.setCompSegments(regionID: regionID, TakeRows.comp(region, adding: takeID, from: start, to: end))

        default:
            break
        }
    }

    private func click(store: ProjectStore, ui: ArrangeViewState) {
        let shift = NSEvent.modifierFlags.contains(.shift)
        let now = ProcessInfo.processInfo.systemUptime
        let isDouble: (UUID?, Int?) -> Bool = { [lastClick] id, track in
            guard let last = lastClick else { return false }
            return last.id == id && last.track == track && now - last.time <= NSEvent.doubleClickInterval
        }

        switch session {
        case let .move(anchorID, _, _, wasSelected):
            if isDouble(anchorID, nil) {
                lastClick = nil
                onOpenRegion(anchorID)
                return
            }
            if shift, wasSelected {
                store.selection.regionIDs.remove(anchorID)
            } else if !shift {
                store.selection.regionIDs = [anchorID]
            }
            lastClick = (anchorID, nil, now)

        case let .lane(ti, origin):
            if !shift { store.selection.regionIDs = [] }
            if isDouble(nil, ti) {
                lastClick = nil
                createMIDIRegion(trackIndex: ti, atX: origin.x, store: store, ui: ui)
                return
            }
            lastClick = (nil, ti, now)

        case .rubberBand:
            if !shift { store.selection.regionIDs = [] }
            lastClick = nil

        case .automationPoint, .automationLane, .take:
            clickSubRow(store: store, ui: ui, now: now, isDouble: isDouble)

        case .resize, .fade, nil:
            lastClick = nil
        }
    }

    /// Double-click on an empty instrument lane creates a one-bar MIDI region there.
    private func createMIDIRegion(trackIndex: Int, atX x: CGFloat, store: ProjectStore, ui: ArrangeViewState) {
        guard store.project.tracks.indices.contains(trackIndex) else { return }
        let track = store.project.tracks[trackIndex]
        guard track.kind == .instrument else { return }
        let bar = store.project.meterMap.bar(at: max(0, ui.scale.tick(x)))
        let region = Region(name: track.name, start: bar.startTick, length: bar.signature.ticksPerBar, content: .midi(notes: []))
        store.addRegion(region, toTrack: track.id)
        store.selection.regionIDs = [region.id]
    }
}
