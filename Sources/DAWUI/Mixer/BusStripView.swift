import DAWCore
import SwiftUI

/// One bus's strip: name (double-click to rename), effects, incoming sends, automation mode,
/// pan, mute, fader + meter. Clicking the name shows the bus in the inspector.
struct BusStripView: View {
    let bus: Bus
    let store: ProjectStore
    let engine: any AudioEngineControlling

    @State private var draftName: String?
    @FocusState private var isNameFocused: Bool
    @Environment(\.colorScheme) private var scheme

    private var focus: EditorFocus { EditorFocus.shared }
    private var isSelected: Bool { focus.inspectedBus(in: store)?.id == bus.id }
    private var mode: AutomationMode { bus.automationMode }

    var body: some View {
        VStack(spacing: SoriSpacing.s) {
            header
            ScrollView(.vertical) {
                EffectSlotsView(effects: bus.effects, ownerName: bus.name,
                                onChange: { name, chain in store.updateBus(id: bus.id, actionName: name) { $0.effects = chain } },
                                onRemove: { store.removeBusEffect(busID: bus.id, slotID: $0) },
                                onFocus: focusEffect)
            }
            .frame(height: MixerMetrics.effectAreaHeight)
            .scrollIndicators(.never)

            incoming
                .frame(height: MixerMetrics.sendAreaHeight, alignment: .top)

            HStack(spacing: 2) {
                Label(RoutingText.masterName, systemImage: "arrow.turn.down.right")
                    .font(SoriFont.caption)
                    .foregroundStyle(SoriColor.secondaryText)
                    .lineLimit(1)
                    .help("버스는 항상 마스터로 출력")
                    .frame(maxWidth: .infinity, alignment: .leading)
                AutomationModeMenu(mode: mode, ownerName: bus.name) { store.setAutomationMode(busID: bus.id, $0) }
            }
            .frame(height: 18)

            MixerAutomatedValue(engine: engine, lanes: bus.automation, target: .pan, mode: mode,
                                staticValue: bus.pan, denormalize: AutomationValue.pan(fromNormalized:)) { pan, automated in
                PanControl(pan: pan, label: "\(bus.name) 팬", edit: panEdit, isAutomated: automated)
            }
            muteToggle
            Color.clear.frame(height: StripInputRow.height)

            MixerAutomatedValue(engine: engine, lanes: bus.automation, target: .volume, mode: mode,
                                staticValue: bus.volume, denormalize: AutomationValue.gain(fromNormalized:)) { gain, automated in
                MixerFaderBlock(gain: gain, isAutomated: automated, label: "\(bus.name) 볼륨", edit: volumeEdit) {
                    PolledMeter(engine: engine, trackID: bus.id, label: bus.name)
                }
            }
        }
        .padding(SoriSpacing.s)
        .frame(width: MixerMetrics.stripWidth)
        .background(isSelected ? ThemePalette(scheme).selectedStrip : ThemePalette(scheme).well.opacity(0.5))
        .overlay(alignment: .top) {
            Rectangle().fill(isSelected ? SoriColor.accent : TrackPalette.color(bus.colorIndex).opacity(0.6))
                .frame(height: 2)
        }
        .contextMenu {
            Button("이름 변경") { startRename() }
            Divider()
            Button("버스 삭제", role: .destructive) { store.removeBus(id: bus.id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(bus.name) 버스 채널")
        .accessibilityAction(named: "이름 변경") { startRename() }
        .accessibilityAction(named: "버스 삭제") { store.removeBus(id: bus.id) }
    }

    @ViewBuilder
    private var header: some View {
        if let draft = draftName {
            TextField("버스 이름", text: Binding(get: { draft }, set: { draftName = $0 }))
                .textFieldStyle(.plain)
                .font(SoriFont.body.weight(.medium))
                .focused($isNameFocused)
                .onSubmit(commitRename)
                .onExitCommand { draftName = nil }
                .onChange(of: isNameFocused) { _, focused in if !focused { commitRename() } }
                .frame(height: 18)
                .accessibilityLabel("버스 이름")
        } else {
            HStack(spacing: 4) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 10))
                    .foregroundStyle(TrackPalette.color(bus.colorIndex))
                Text(bus.name)
                    .font(SoriFont.body.weight(.medium))
                    .foregroundStyle(SoriColor.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 18)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { startRename() }
            .onTapGesture { focus.selectBus(bus.id, in: store) }
            .help("클릭: 인스펙터에 표시 · 더블클릭: 이름 변경")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(bus.name) 버스 선택")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { focus.selectBus(bus.id, in: store) }
        }
    }

    /// Tracks sending to this bus (and routed to it), so the strip shows where its signal comes from.
    private var incoming: some View {
        let senders = BusRouting.senders(to: bus.id, in: store.project)
        return VStack(alignment: .leading, spacing: 1) {
            Text(senders.isEmpty ? "들어오는 신호 없음" : "입력 \(senders.count)")
                .font(SoriFont.caption)
                .foregroundStyle(SoriColor.secondaryText)
            ForEach(senders.prefix(3), id: \.self) { name in
                Text(name)
                    .font(SoriFont.caption)
                    .foregroundStyle(SoriColor.text)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var muteToggle: some View {
        let isOn = bus.isMuted
        return Button {
            store.updateBus(id: bus.id, actionName: "Mute") { $0.isMuted.toggle() }
        } label: {
            Text("M")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isOn ? SoriColor.background : SoriColor.secondaryText)
                .frame(width: 22, height: 18)
                .background(isOn ? SoriColor.accent : ThemePalette(scheme).well,
                            in: RoundedRectangle(cornerRadius: SoriRadius.small))
                .overlay(RoundedRectangle(cornerRadius: SoriRadius.small).stroke(isOn ? SoriColor.accent : SoriColor.divider))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("\(bus.name) 뮤트")
        .accessibilityValue(isOn ? "켜짐" : "꺼짐")
    }

    private var volumeEdit: LiveEdit<Double> {
        MixerAutomationEdits.busVolume(store: store, engine: engine, bus: bus)
    }

    private var panEdit: LiveEdit<Double> {
        MixerAutomationEdits.busPan(store: store, engine: engine, bus: bus)
    }

    private func focusEffect(_ id: UUID) {
        focus.selectBus(bus.id, in: store)
        focus.effectSlotID = id
    }

    private func startRename() {
        draftName = bus.name
        isNameFocused = true
    }

    private func commitRename() {
        guard let draft = draftName else { return }
        draftName = nil
        store.renameBus(id: bus.id, to: draft.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Pure routing queries for the mixer and bus inspector.
enum BusRouting {
    /// Names of tracks that send to or output into `busID`, in track order.
    static func senders(to busID: UUID, in project: Project) -> [String] {
        project.tracks
            .filter { $0.outputBusID == busID || $0.sends.contains { $0.busID == busID } }
            .map(\.name)
    }
}
