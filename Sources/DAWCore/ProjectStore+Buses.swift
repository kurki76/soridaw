import Foundation

// Auxiliary buses, bus effects, sends and track outputs (contract v3). Each call is one undo step.
//
// Routing can never loop: tracks send/output only to buses and buses always feed the master.
// Every edit that names a bus checks it exists, and removing a bus removes the sends to it, resets
// outputs pointing at it to the master and drops automation lanes of the removed sends.

extension ProjectStore {
    /// Send level range (linear gain, 1 = unity).
    public static let sendLevelRange: ClosedRange<Double> = 0...2

    public func bus(id: UUID) -> Bus? { project.buses.first { $0.id == id } }

    // MARK: Buses

    /// Adds a bus. A blank name becomes "Bus N".
    /// - Returns: the new bus id.
    @discardableResult
    public func addBus(name: String = "") -> UUID {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let bus = Bus(name: trimmed.isEmpty ? "Bus \(project.buses.count + 1)" : trimmed,
                      colorIndex: project.buses.count % Self.trackColorCount)
        apply("Add Bus") { $0.buses.append(bus) }
        return bus.id
    }

    /// Removes a bus together with the sends to it (and their automation lanes); tracks that
    /// output to it go back to the master.
    public func removeBus(id: UUID) {
        apply("Delete Bus") { p in
            guard p.buses.contains(where: { $0.id == id }) else { return }
            p.buses.removeAll { $0.id == id }
            for ti in p.tracks.indices {
                let removed = Set(p.tracks[ti].sends.filter { $0.busID == id }.map(\.id))
                if !removed.isEmpty {
                    p.tracks[ti].sends.removeAll { removed.contains($0.id) }
                    p.tracks[ti].automation.removeAll { lane in
                        if case let .sendLevel(sendID) = lane.target { return removed.contains(sendID) }
                        return false
                    }
                }
                if p.tracks[ti].outputBusID == id { p.tracks[ti].outputBusID = nil }
            }
        }
    }

    /// Edits a bus. The id cannot change; volume is clamped to 0...2, pan to -1...1 and the colour
    /// wrapped into the palette. A blank name keeps the old one.
    public func updateBus(id: UUID, actionName: String = "Edit Bus", _ change: (inout Bus) -> Void) {
        apply(actionName) { p in
            guard let i = p.buses.firstIndex(where: { $0.id == id }) else { return }
            let old = p.buses[i]
            var b = old
            change(&b)
            b.id = old.id
            b.name = b.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if b.name.isEmpty { b.name = old.name }
            b.volume = b.volume.isFinite ? min(max(b.volume, 0), 2) : old.volume
            b.pan = b.pan.isFinite ? min(max(b.pan, -1), 1) : old.pan
            let n = Self.trackColorCount
            b.colorIndex = ((b.colorIndex % n) + n) % n
            p.buses[i] = b
        }
    }

    public func renameBus(id: UUID, to name: String) {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        updateBus(id: id, actionName: "Rename Bus") { $0.name = name }
    }

    /// Moves a bus so it ends up at `index` (clamped).
    public func moveBus(id: UUID, to index: Int) {
        apply("Reorder Buses") { p in
            guard let from = p.buses.firstIndex(where: { $0.id == id }) else { return }
            var buses = p.buses
            let bus = buses.remove(at: from)
            buses.insert(bus, at: min(max(index, 0), buses.count))
            p.buses = buses
        }
    }

    // MARK: Bus effects

    /// Inserts an effect slot into a bus chain at `index` (nil = end, clamped). Ignored when the
    /// bus is missing or a slot with the same id already exists on it.
    public func addBusEffect(_ slot: EffectSlot, toBus busID: UUID, at index: Int? = nil) {
        updateBus(id: busID, actionName: "Add Effect") { b in
            guard !b.effects.contains(where: { $0.id == slot.id }) else { return }
            b.effects.insert(slot, at: min(max(index ?? b.effects.count, 0), b.effects.count))
        }
    }

    /// Removes an effect slot from a bus and drops the bus automation lanes that target it.
    public func removeBusEffect(busID: UUID, slotID: UUID) {
        updateBus(id: busID, actionName: "Remove Effect") { b in
            b.effects.removeAll { $0.id == slotID }
            b.automation.removeAll { $0.target.effectSlotID == slotID }
        }
    }

    /// Moves an effect slot within a bus chain so it ends up at `index` (clamped).
    public func moveBusEffect(busID: UUID, slotID: UUID, to index: Int) {
        updateBus(id: busID, actionName: "Reorder Effects") { b in
            guard let from = b.effects.firstIndex(where: { $0.id == slotID }) else { return }
            let slot = b.effects.remove(at: from)
            b.effects.insert(slot, at: min(max(index, 0), b.effects.count))
        }
    }

    /// Edits one bus effect slot (its id and kind are kept; parameters are clamped to 0...1).
    public func updateBusEffect(busID: UUID, slotID: UUID, actionName: String = "Edit Effect",
                                _ change: (inout EffectSlot) -> Void) {
        updateBus(id: busID, actionName: actionName) { b in
            guard let i = b.effects.firstIndex(where: { $0.id == slotID }) else { return }
            var slot = b.effects[i]
            change(&slot)
            slot.id = b.effects[i].id
            slot.kind = b.effects[i].kind
            slot.parameters = slot.parameters.compactMapValues { $0.isFinite ? min(max($0, 0), 1) : nil }
            b.effects[i] = slot
        }
    }

    // MARK: Sends and outputs

    /// Adds a send from a track to a bus. When the track already sends to that bus the existing
    /// send's id is returned unchanged.
    /// - Returns: the send id, or nil when the track or bus does not exist.
    @discardableResult
    public func addSend(trackID: UUID, busID: UUID, level: Double = 0.5, preFader: Bool = false) -> UUID? {
        guard let track = track(id: trackID), bus(id: busID) != nil else { return nil }
        if let existing = track.sends.first(where: { $0.busID == busID }) { return existing.id }
        let send = Send(busID: busID, level: Self.clampedSendLevel(level) ?? 0.5, isPreFader: preFader)
        updateTrack(id: trackID, actionName: "Add Send") { $0.sends.append(send) }
        return send.id
    }

    /// Changes a send's level (clamped to `sendLevelRange`) and/or pre/post-fader tap.
    /// nil leaves that property unchanged.
    public func setSend(trackID: UUID, sendID: UUID, level: Double? = nil, preFader: Bool? = nil) {
        let clamped = level.flatMap(Self.clampedSendLevel)
        updateTrack(id: trackID, actionName: "Edit Send") { t in
            guard let i = t.sends.firstIndex(where: { $0.id == sendID }) else { return }
            if let clamped { t.sends[i].level = clamped }
            if let preFader { t.sends[i].isPreFader = preFader }
        }
    }

    /// Points a send at another bus. Ignored when the bus is missing or the track already sends
    /// to it.
    public func setSendBus(trackID: UUID, sendID: UUID, busID: UUID) {
        guard bus(id: busID) != nil else { return }
        updateTrack(id: trackID, actionName: "Edit Send") { t in
            guard let i = t.sends.firstIndex(where: { $0.id == sendID }),
                  !t.sends.contains(where: { $0.busID == busID && $0.id != sendID }) else { return }
            t.sends[i].busID = busID
        }
    }

    /// Removes a send and the track automation lanes that target it.
    public func removeSend(trackID: UUID, sendID: UUID) {
        updateTrack(id: trackID, actionName: "Remove Send") { t in
            t.sends.removeAll { $0.id == sendID }
            t.automation.removeAll { $0.target == .sendLevel(sendID) }
        }
    }

    /// Routes a track's output to a bus (nil = master). Unknown bus ids are rejected.
    public func setTrackOutput(id: UUID, busID: UUID?) {
        if let busID, bus(id: busID) == nil { return }
        updateTrack(id: id, actionName: "Track Output") { $0.outputBusID = busID }
    }

    static func clampedSendLevel(_ level: Double) -> Double? {
        level.isFinite ? min(max(level, sendLevelRange.lowerBound), sendLevelRange.upperBound) : nil
    }
}

extension AutomationTarget {
    /// The effect slot an `.effect` target points at.
    var effectSlotID: UUID? {
        if case let .effect(id, _) = self { return id }
        return nil
    }
}
