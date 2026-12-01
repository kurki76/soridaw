import DAWCore
import Foundation
import Observation

/// UI-only focus shared between the dock (mixer) and the inspector:
/// which effect slot is being edited. Not part of the document, so it lives outside `ProjectStore`.
@MainActor
@Observable
final class EditorFocus {
    static let shared = EditorFocus()

    var effectSlotID: UUID?

    /// The focused slot on `track`, or nil if focus belongs to another track.
    func focusedSlot(in track: Track) -> EffectSlot? {
        guard let id = effectSlotID else { return nil }
        return track.effects.first { $0.id == id }
    }
}
