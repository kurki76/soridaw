import DAWCore
import Foundation

/// Pure edits on a track's effect chain. Each returns a new array.
enum EffectChainEditing {
    static let maxSlots = 8

    static func adding(_ kind: EffectKind, to chain: [EffectSlot]) -> [EffectSlot] {
        guard chain.count < maxSlots else { return chain }
        return chain + [EffectParameterSpec.defaultSlot(kind: kind)]
    }

    static func removing(_ id: UUID, from chain: [EffectSlot]) -> [EffectSlot] {
        chain.filter { $0.id != id }
    }

    static func togglingBypass(_ id: UUID, in chain: [EffectSlot]) -> [EffectSlot] {
        chain.map { slot in
            guard slot.id == id else { return slot }
            var toggled = slot
            toggled.isBypassed.toggle()
            return toggled
        }
    }

    /// Moves a slot by `offset` positions (clamped to the chain bounds).
    static func moving(_ id: UUID, by offset: Int, in chain: [EffectSlot]) -> [EffectSlot] {
        guard let from = chain.firstIndex(where: { $0.id == id }) else { return chain }
        let to = min(max(from + offset, 0), chain.count - 1)
        guard to != from else { return chain }
        var reordered = chain
        let slot = reordered.remove(at: from)
        reordered.insert(slot, at: to)
        return reordered
    }

    /// Moves a slot so it lands at `index` in the resulting chain (drag-and-drop).
    static func moving(_ id: UUID, toIndex index: Int, in chain: [EffectSlot]) -> [EffectSlot] {
        guard let from = chain.firstIndex(where: { $0.id == id }) else { return chain }
        return moving(id, by: index - from, in: chain)
    }

    static func setting(_ key: String, to value: Double, slot id: UUID, in chain: [EffectSlot]) -> [EffectSlot] {
        chain.map { slot in
            guard slot.id == id else { return slot }
            var changed = slot
            changed.parameters[key] = min(max(value, 0), 1)
            return changed
        }
    }
}
