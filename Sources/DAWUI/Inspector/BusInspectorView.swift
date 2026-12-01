import DAWCore
import SwiftUI

/// Inspector content for the bus selected in the mixer: name, level summary, incoming signals,
/// automation mode and its effect chain.
struct BusInspectorView: View {
    let store: ProjectStore
    let engine: (any AudioEngineControlling)?
    let bus: Bus

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                busSection
                inputsSection
                EffectEditorSection(store: store, engine: engine, owner: .bus(bus.id), mode: bus.automationMode,
                                    effects: bus.effects) { name, change in
                    store.updateBus(id: bus.id, actionName: name) { $0.effects = change($0.effects) }
                }
            }
        }
    }

    private var busSection: some View {
        InspectorSection(title: "버스") {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(TrackPalette.color(bus.colorIndex))
                    .frame(width: 4, height: 16)
                    .accessibilityHidden(true)
                Text("보조 버스 · 마스터로 출력")
                    .font(SoriFont.caption)
                    .foregroundStyle(SoriColor.secondaryText)
            }
            CommitTextField(label: "이름", value: bus.name) { text in
                let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return nil }
                store.renameBus(id: bus.id, to: name)
                return store.bus(id: bus.id)?.name
            }
            .id(bus.id)
            Text("볼륨 \(MixerMath.formatGain(bus.volume)) dB · 팬 \(MixerMath.formatPan(bus.pan))\(bus.isMuted ? " · 뮤트" : "")")
                .font(SoriFont.captionNumber)
                .foregroundStyle(SoriColor.secondaryText)
            HStack {
                Text("오토메이션")
                    .font(SoriFont.body)
                    .foregroundStyle(SoriColor.secondaryText)
                Spacer()
                AutomationModeMenu(mode: bus.automationMode, ownerName: bus.name) {
                    store.setAutomationMode(busID: bus.id, $0)
                }
            }
        }
    }

    private var inputsSection: some View {
        let senders = BusRouting.senders(to: bus.id, in: store.project)
        return InspectorSection(title: "입력") {
            if senders.isEmpty {
                Text("트랙 스트립의 센드나 출력으로 이 버스에 보내세요")
                    .font(SoriFont.body)
                    .foregroundStyle(SoriColor.secondaryText)
            } else {
                ForEach(senders, id: \.self) { name in
                    Text(name).font(SoriFont.body).foregroundStyle(SoriColor.text)
                }
            }
        }
    }
}
