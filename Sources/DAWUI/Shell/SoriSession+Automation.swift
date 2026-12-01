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
        let id = store.addAutomationLane(owner: .track(trackID), target: target)
        if id != nil { ui.automationTrackIDs.insert(trackID) }
        return id
    }

    public func removeAutomationLane(trackID: UUID, laneID: UUID) {
        store.removeAutomationLane(owner: .track(trackID), laneID: laneID)
        if ui.automationSelection?.laneID == laneID { ui.automationSelection = nil }
    }

    /// Deletes the selected point, or erases every point in the selected range.
    /// - Returns: false when nothing automation-related was selected.
    @discardableResult
    public func eraseAutomationSelection() -> Bool {
        guard let sel = ui.automationSelection,
              let lane = store.automationLane(owner: .track(sel.trackID), laneID: sel.laneID) else { return false }
        if let range = sel.range {
            store.removeAutomationPoints(owner: .track(sel.trackID), laneID: sel.laneID, in: range)
        } else if let i = sel.pointIndex, lane.points.indices.contains(i) {
            var points = lane.points
            points.remove(at: i)
            store.setAutomationPoints(owner: .track(sel.trackID), laneID: sel.laneID, points)
        } else {
            return false
        }
        ui.automationSelection = nil
        return true
    }

    /// Curve of the selected point (nil without a point selection).
    var selectedAutomationCurve: AutomationCurve? {
        guard let sel = ui.automationSelection, let i = sel.pointIndex,
              let lane = store.automationLane(owner: .track(sel.trackID), laneID: sel.laneID),
              lane.points.indices.contains(i) else { return nil }
        return lane.points[i].curve
    }

    /// Sets the curve of the selected point, or of every point in the selected range.
    public func setAutomationCurve(_ curve: AutomationCurve) {
        guard let sel = ui.automationSelection,
              let lane = store.automationLane(owner: .track(sel.trackID), laneID: sel.laneID) else { return }
        let points = lane.points.enumerated().map { i, p in
            var q = p
            if i == sel.pointIndex || sel.range?.contains(p.tick) == true { q.curve = curve }
            return q
        }
        guard points != lane.points else { return }
        store.setAutomationPoints(owner: .track(sel.trackID), laneID: sel.laneID, points)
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

    /// Turns punch recording on/off with the current range.
    public func togglePunch() {
        var punch = ui.punch
        punch.isEnabled.toggle()
        if punch.isEnabled, !punch.isValid {
            // No range yet: use the cycle range, else four bars from the playhead.
            let t = transport
            if t.cycleEnd > t.cycleStart {
                punch.start = t.cycleStart; punch.end = t.cycleEnd
            } else {
                punch.start = t.position; punch.end = t.position + store.project.ticksPerBar * 4
            }
        }
        setPunch(punch)
    }

    /// Stores the punch range and tells the engine.
    public func setPunch(_ punch: PunchRange) {
        ui.punch = punch
        engine.setPunch(enabled: punch.isEnabled && punch.isValid, start: punch.start, end: punch.end)
    }
}

// MARK: Touch / latch writing from the header volume slider

extension SoriSession {
    /// Starts a write pass on the track's volume lane when the track is in touch or latch mode
    /// (the lane is created and shown if needed). Returns false in read/off mode.
    public func beginVolumeAutomationWrite(trackID: UUID) -> Bool {
        guard let track = store.track(id: trackID), track.automationMode == .touch || track.automationMode == .latch else {
            return false
        }
        if store.isWritingAutomation { finishAutomationWrite() }
        guard let laneID = showAutomationLane(trackID: trackID, target: .volume),
              store.beginAutomationWrite(owner: .track(trackID), laneID: laneID) else { return false }
        ui.automationWriteTrackID = trackID
        return true
    }

    /// Records the slider's gain (linear 0...2) at the playhead.
    public func writeVolumeAutomation(trackID: UUID, gain: Double) {
        guard store.isWritingAutomation else { return }
        store.writeAutomation(value: gain / 2, at: transport.position)
    }

    /// Slider released: touch passes end now; latch passes keep holding the value until playback stops.
    public func releaseVolumeAutomationWrite() {
        guard store.isWritingAutomation else { return }
        let isLatch = ui.automationWriteTrackID.flatMap { store.track(id: $0) }?.automationMode == .latch
        if isLatch, transport.isPlaying { return }
        finishAutomationWrite()
    }

    /// Ends an open write pass at the playhead (latch holds up to here). Called when the transport stops.
    public func finishAutomationWrite() {
        ui.automationWriteTrackID = nil
        guard store.isWritingAutomation else { return }
        store.endAutomationWrite(at: transport.position)
    }
}
