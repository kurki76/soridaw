import DAWCore
import Foundation
import Observation

/// UI-only focus shared between the dock (mixer) and the inspector: which effect slot is being
/// edited and which bus is selected. Not part of the document, so it lives outside `ProjectStore`.
@MainActor
@Observable
final class EditorFocus {
    static let shared = EditorFocus()

    var effectSlotID: UUID?
    /// The bus shown in the inspector. A track selection in the store takes precedence.
    var busID: UUID?
    /// Bus automation modes. Contract v3 has no `Bus.automationMode`, so these are per session
    /// (see docs/status/editors-ui.md); a missing entry means `.read`.
    var busAutomationModes: [UUID: AutomationMode] = [:]

    /// The focused slot on `track`, or nil if focus belongs to another track.
    func focusedSlot(in track: Track) -> EffectSlot? {
        focusedSlot(in: track.effects)
    }

    /// The focused slot in `effects`, or nil if focus belongs to another chain.
    func focusedSlot(in effects: [EffectSlot]) -> EffectSlot? {
        guard let id = effectSlotID else { return nil }
        return effects.first { $0.id == id }
    }

    func automationMode(ofBus id: UUID) -> AutomationMode {
        busAutomationModes[id] ?? .read
    }

    func setAutomationMode(_ mode: AutomationMode, ofBus id: UUID) {
        busAutomationModes = busAutomationModes.merging([id: mode]) { _, new in new }
    }

    /// Selects a bus for the inspector, clearing the store's track/region selection so the bus
    /// is what the inspector shows.
    func selectBus(_ id: UUID, in store: ProjectStore) {
        busID = id
        if store.selection.trackID != nil { store.selection.trackID = nil }
        if !store.selection.regionIDs.isEmpty { store.selection.regionIDs = [] }
    }

    /// The bus to inspect: the focused bus when it still exists and no track is selected.
    func inspectedBus(in store: ProjectStore) -> Bus? {
        guard store.selection.trackID == nil, store.selection.regionIDs.isEmpty, let id = busID else { return nil }
        return store.bus(id: id)
    }
}
