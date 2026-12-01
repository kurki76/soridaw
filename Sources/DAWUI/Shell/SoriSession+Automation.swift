import DAWCore
import Foundation

// Automation, takes and punch commands shared by context menus, headers and the keyboard handler.

extension SoriSession {
    // MARK: Automation lanes

    /// Shows or hides the track's automation lanes.
    public func toggleAutomationLanes(trackID: UUID) {
        if ui.automationTrackIDs.contains(trackID) {
            ui.automationTrackIDs.remove(trackID)
            if ui.automationSelection?.trackID == trackID { ui.automationSelection = nil }
        } else {
            ui.automationTrackIDs.insert(trackID)
        }
    }

    /// Adds (or reveals) a lane for `target` and shows the track's lanes.
    @discardableResult
    public func showAutomationLane(trackID: UUID, target: AutomationTarget) -> UUID? {
        showAutomationLane(owner: .track(trackID), target: target)
    }

    /// Adds (or reveals) a lane on any owner: track lanes open under the track, bus and master lanes
    /// open the "버스·마스터" section.
    @discardableResult
    public func showAutomationLane(owner: AutomationOwner, target: AutomationTarget) -> UUID? {
        let id = store.addAutomationLane(owner: owner, target: target)
        if id != nil {
            if case let .track(trackID) = owner { ui.automationTrackIDs.insert(trackID) } else { ui.isBusAutomationExpanded = true }
        }
        return id
    }

    public func removeAutomationLane(trackID: UUID, laneID: UUID) {
        removeAutomationLane(owner: .track(trackID), laneID: laneID)
    }

    public func removeAutomationLane(owner: AutomationOwner, laneID: UUID) {
        store.removeAutomationLane(owner: owner, laneID: laneID)
        if ui.automationSelection?.laneID == laneID { ui.automationSelection = nil }
    }

    /// Deletes the selected point, or erases every point in the selected range.
    /// - Returns: false when nothing automation-related was selected.
    @discardableResult
    public func eraseAutomationSelection() -> Bool {
        guard let sel = ui.automationSelection,
              let lane = store.automationLane(owner: sel.owner, laneID: sel.laneID) else { return false }
        if let range = sel.range {
            store.removeAutomationPoints(owner: sel.owner, laneID: sel.laneID, in: range)
        } else if let i = sel.pointIndex, lane.points.indices.contains(i) {
            var points = lane.points
            points.remove(at: i)
            store.setAutomationPoints(owner: sel.owner, laneID: sel.laneID, points)
        } else {
            return false
        }
        ui.automationSelection = nil
        return true
    }

    /// Curve of the selected point (nil without a point selection).
    var selectedAutomationCurve: AutomationCurve? {
        guard let sel = ui.automationSelection, let i = sel.pointIndex,
              let lane = store.automationLane(owner: sel.owner, laneID: sel.laneID),
              lane.points.indices.contains(i) else { return nil }
        return lane.points[i].curve
    }

    /// Sets the curve of the selected point, or of every point in the selected range.
    public func setAutomationCurve(_ curve: AutomationCurve) {
        guard let sel = ui.automationSelection,
              let lane = store.automationLane(owner: sel.owner, laneID: sel.laneID) else { return }
        let points = lane.points.enumerated().map { i, p in
            var q = p
            if i == sel.pointIndex || sel.range?.contains(p.tick) == true { q.curve = curve }
            return q
        }
        guard points != lane.points else { return }
        store.setAutomationPoints(owner: sel.owner, laneID: sel.laneID, points)
    }

    // MARK: Takes

    /// The single selected region when it has takes.
    var selectedTakeRegion: Region? {
        guard store.selection.regionIDs.count == 1, let id = store.selection.regionIDs.first,
              let r = store.region(id: id)?.region, !r.takes.isEmpty else { return nil }
        return r
    }

    public func toggleTakes(regionID: UUID) {
        if ui.expandedTakeRegionIDs.contains(regionID) {
            ui.expandedTakeRegionIDs.remove(regionID)
        } else {
            ui.expandedTakeRegionIDs.insert(regionID)
        }
    }

    /// Flattens the comp into plain region(s) and collapses the take rows.
    public func flattenTakes(regionID: UUID) {
        let ids = store.flattenComp(regionID: regionID)
        ui.expandedTakeRegionIDs.remove(regionID)
        if !ids.isEmpty { store.selection.regionIDs = Set(ids) }
    }

    // MARK: Punch

    /// The project's saved punch range (`project.punch`, contract v3.2).
    public var punch: PunchRange { PunchRange(store.project.punch) }

    /// Turns punch recording on/off. Enabling a never-set (default) or empty range uses the cycle range,
    /// else four bars from the playhead.
    public func togglePunch() {
        let current = punch
        var next = current
        next.isEnabled.toggle()
        if next.isEnabled, !current.isValid || current.isUnset {
            let t = transport
            if t.cycleEnd > t.cycleStart {
                next.start = t.cycleStart; next.end = t.cycleEnd
            } else {
                next.start = t.position; next.end = t.position + store.project.ticksPerBar * 4
            }
        }
        setPunch(next)
    }

    /// Saves the punch range in the project (one undo step) and tells the engine. Empty ranges are ignored.
    public func setPunch(_ punch: PunchRange) {
        guard punch.isValid else { return }
        store.arrangeSetPunch(punch.settings)
        syncEnginePunch()
    }

    /// Pushes `project.punch` to the engine (project open/switch, undo/redo).
    public func syncEnginePunch() {
        let p = store.project.punch
        engine.setPunch(enabled: p.isEnabled && p.end > p.start, start: p.start, end: p.end)
    }
}

// MARK: Touch / latch writing from header controls (volume, pan)

extension SoriSession {
    /// Write mode of an owner: tracks and buses use their own; the master has none (nil).
    func automationMode(of owner: AutomationOwner) -> AutomationMode? {
        switch owner {
        case let .track(id): store.track(id: id)?.automationMode
        case let .bus(id): store.bus(id: id)?.automationMode
        case .master: nil
        }
    }

    /// Starts a write pass on `owner`'s `target` lane when it is in touch or latch mode (the lane is created
    /// and shown if needed). An open pass — including a held latch pass — is finished first.
    /// - Returns: false in read/off mode or when the target cannot be automated.
    public func beginAutomationWrite(owner: AutomationOwner, target: AutomationTarget) -> Bool {
        guard let mode = automationMode(of: owner), mode == .touch || mode == .latch else { return false }
        if store.isWritingAutomation || ui.automationWriteOwner != nil { finishAutomationWrite() }
        guard let laneID = showAutomationLane(owner: owner, target: target),
              store.beginAutomationWrite(owner: owner, laneID: laneID) else { return false }
        ui.automationWriteOwner = owner
        return true
    }

    /// Records a normalised lane value (0...1) at the playhead.
    public func writeAutomation(value: Double) {
        guard store.isWritingAutomation else { return }
        store.writeAutomation(value: value, at: transport.position)
    }

    /// Control released: touch passes end now; latch passes stay open (held) while playing and end when
    /// the transport stops — by the user or by itself (`closeLatchPassIfStopped`).
    public func releaseAutomationWrite() {
        guard store.isWritingAutomation else { return }
        if ui.automationWriteOwner.flatMap(automationMode(of:)) == .latch, transport.isPlaying {
            ui.isLatchPassHeld = true
            return
        }
        finishAutomationWrite()
    }

    /// Ends an open write pass at the playhead (latch holds up to here). Called when the transport stops.
    public func finishAutomationWrite() {
        ui.automationWriteOwner = nil
        ui.isLatchPassHeld = false
        guard store.isWritingAutomation else { return }
        store.endAutomationWrite(at: transport.position)
    }

    /// Closes a held latch pass once playback has stopped without a user stop (end of song, engine stop).
    /// Polled while `ui.isLatchPassHeld` (see `RootView`).
    /// - Returns: true when a pass was closed.
    @discardableResult
    public func closeLatchPassIfStopped() -> Bool {
        guard ui.isLatchPassHeld, !transport.isPlaying else { return false }
        finishAutomationWrite()
        return true
    }

    // MARK: Header volume / pan

    public func beginVolumeAutomationWrite(trackID: UUID) -> Bool {
        beginAutomationWrite(owner: .track(trackID), target: .volume)
    }

    /// Records the slider's gain (linear 0...2) at the playhead.
    public func writeVolumeAutomation(trackID: UUID, gain: Double) {
        writeAutomation(value: gain / 2)
    }

    public func releaseVolumeAutomationWrite() { releaseAutomationWrite() }

    public func beginPanAutomationWrite(trackID: UUID) -> Bool {
        beginAutomationWrite(owner: .track(trackID), target: .pan)
    }

    /// Records the pan control's position (-1...1) at the playhead.
    public func writePanAutomation(trackID: UUID, pan: Double) {
        writeAutomation(value: (pan + 1) / 2)
    }

    public func releasePanAutomationWrite() { releaseAutomationWrite() }
}
