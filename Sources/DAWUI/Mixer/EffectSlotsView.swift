import DAWCore
import SwiftUI

/// Effect chain of one track or bus: add / bypass / delete / reorder (menu or drag-and-drop).
/// Clicking a slot focuses it for parameter editing in the inspector. Deleting goes through
/// `onRemove` so the store can also drop the slot's automation lanes.
struct EffectSlotsView: View {
    let effects: [EffectSlot]
    /// Owner name for accessibility labels.
    let ownerName: String
    let onChange: (_ actionName: String, _ chain: [EffectSlot]) -> Void
    let onRemove: (_ slotID: UUID) -> Void
    let onFocus: (UUID) -> Void

    private var focus: EditorFocus { EditorFocus.shared }
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(effects.enumerated()), id: \.element.id) { index, slot in
                row(slot, index: index)
            }
            if effects.count < EffectChainEditing.maxSlots { addMenu }
        }
    }

    private func row(_ slot: EffectSlot, index: Int) -> some View {
        let isFocused = focus.effectSlotID == slot.id
        return HStack(spacing: 3) {
            Button {
                onChange(slot.isBypassed ? "Enable Effect" : "Bypass Effect",
                         EffectChainEditing.togglingBypass(slot.id, in: effects))
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(slot.isBypassed ? SoriColor.secondaryText : SoriColor.positive)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(slot.kind.displayName) \(slot.isBypassed ? "켜기" : "우회")")

            Text(slot.kind.displayName)
                .font(SoriFont.caption)
                .strikethrough(slot.isBypassed)
                .foregroundStyle(slot.isBypassed ? SoriColor.secondaryText : SoriColor.text)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 4)
        .frame(height: 18)
        .background(isFocused ? SoriColor.accent.opacity(0.18) : ThemePalette(scheme).well,
                    in: RoundedRectangle(cornerRadius: SoriRadius.small))
        .overlay(RoundedRectangle(cornerRadius: SoriRadius.small).stroke(isFocused ? SoriColor.accent : .clear))
        .contentShape(Rectangle())
        .onTapGesture { onFocus(slot.id) }
        .contextMenu { slotMenu(slot, index: index) }
        .draggable(slot.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let raw = items.first, let id = UUID(uuidString: raw),
                  effects.contains(where: { $0.id == id }) else { return false }
            onChange("Reorder Effect", EffectChainEditing.moving(id, toIndex: index, in: effects))
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("이펙트 슬롯 \(index + 1): \(slot.kind.displayName)\(slot.isBypassed ? ", 우회됨" : "")")
        .accessibilityAction(named: "파라미터 편집") { onFocus(slot.id) }
        .accessibilityAction(named: "위로 이동") {
            onChange("Reorder Effect", EffectChainEditing.moving(slot.id, by: -1, in: effects))
        }
        .accessibilityAction(named: "아래로 이동") {
            onChange("Reorder Effect", EffectChainEditing.moving(slot.id, by: 1, in: effects))
        }
        .accessibilityAction(named: "삭제") {
            onRemove(slot.id)
        }
    }

    @ViewBuilder
    private func slotMenu(_ slot: EffectSlot, index: Int) -> some View {
        Button("파라미터 편집") { onFocus(slot.id) }
        Button(slot.isBypassed ? "우회 해제" : "우회") {
            onChange("Bypass Effect", EffectChainEditing.togglingBypass(slot.id, in: effects))
        }
        Divider()
        Button("위로 이동") {
            onChange("Reorder Effect", EffectChainEditing.moving(slot.id, by: -1, in: effects))
        }
        .disabled(index == 0)
        Button("아래로 이동") {
            onChange("Reorder Effect", EffectChainEditing.moving(slot.id, by: 1, in: effects))
        }
        .disabled(index == effects.count - 1)
        Divider()
        Button("삭제", role: .destructive) {
            onRemove(slot.id)
        }
    }

    private var addMenu: some View {
        Menu {
            ForEach(EffectKind.allCases, id: \.self) { kind in
                Button(kind.displayName, systemImage: kind.symbolName) {
                    let chain = EffectChainEditing.adding(kind, to: effects)
                    onChange("Add Effect", chain)
                    if let added = chain.last { onFocus(added.id) }
                }
            }
        } label: {
            Label("이펙트", systemImage: "plus")
                .font(SoriFont.caption)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(height: 18)
        .accessibilityLabel("\(ownerName)에 이펙트 추가")
    }
}
