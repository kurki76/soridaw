import DAWCore
import SwiftUI

/// "이펙트" inspector section for a track or bus chain: pick a slot, bypass it, edit parameters.
/// `update` applies a chain edit to the owner (one undo step, or live inside a slider drag).
struct EffectEditorSection: View {
    let store: ProjectStore
    /// Needed for automation writes; nil = plain live edits.
    let engine: (any AudioEngineControlling)?
    let owner: AutomationOwner
    let mode: AutomationMode
    let effects: [EffectSlot]
    let update: @MainActor (_ actionName: String, _ change: @escaping ([EffectSlot]) -> [EffectSlot]) -> Void

    var body: some View {
        let focus = EditorFocus.shared
        let focused = focus.focusedSlot(in: effects)
        InspectorSection(title: "이펙트") {
            if effects.isEmpty {
                Text("믹서에서 이펙트를 추가하세요")
                    .font(SoriFont.body)
                    .foregroundStyle(SoriColor.secondaryText)
            } else {
                Picker("편집할 이펙트", selection: Binding(get: { focused?.id }, set: { focus.effectSlotID = $0 })) {
                    Text("선택 안 함").tag(UUID?.none)
                    ForEach(Array(effects.enumerated()), id: \.element.id) { index, slot in
                        Text("\(index + 1). \(slot.kind.displayName)").tag(UUID?.some(slot.id))
                    }
                }
                .controlSize(.small)
                .accessibilityLabel("편집할 이펙트")
            }
            if let slot = focused { editor(slot) }
        }
    }

    private func editor(_ slot: EffectSlot) -> some View {
        VStack(alignment: .leading, spacing: SoriSpacing.m) {
            HStack(spacing: 6) {
                Image(systemName: slot.kind.symbolName)
                    .foregroundStyle(SoriColor.secondaryText)
                    .accessibilityHidden(true)
                Toggle("우회", isOn: Binding(get: { slot.isBypassed }, set: { _ in
                    update("Bypass Effect") { EffectChainEditing.togglingBypass(slot.id, in: $0) }
                }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(SoriFont.body)
                .accessibilityLabel("\(slot.kind.displayName) 우회")
            }

            ForEach(EffectParameterSpec.specs(for: slot.kind)) { spec in
                ParameterSlider(label: spec.label,
                                normalized: EffectParameterSpec.normalized(slot, key: spec.key),
                                format: spec.format(normalized:),
                                edit: parameterEdit(slot, key: spec.key))
            }
        }
        .opacity(slot.isBypassed ? 0.6 : 1)
    }

    /// Slider drag: a live edit, or an automation write in touch/latch while playing.
    private func parameterEdit(_ slot: EffectSlot, key: String) -> LiveEdit<Double> {
        let update = update, slotID = slot.id
        return MixerAutomationEdits.effectParameter(store: store, engine: engine, owner: owner, mode: mode,
                                                    slotID: slotID, key: key) { n in
            update("Edit Effect") { EffectChainEditing.setting(key, to: n, slot: slotID, in: $0) }
        }
    }
}
