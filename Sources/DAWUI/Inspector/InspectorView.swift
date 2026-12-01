import DAWCore
import SwiftUI

/// Properties of the current selection: track, synth patch, effect parameters, region.
public struct InspectorView: View {
    let store: ProjectStore
    /// Source of input device information for audio tracks; nil shows the fallback channel list.
    let engine: (any AudioEngineControlling)?

    /// Inspector without device information (audio track inputs offer channels 1–2).
    public init(store: ProjectStore) {
        self.init(store: store, engine: nil)
    }

    /// Inspector that lists the engine's input device channels for audio tracks.
    public init(store: ProjectStore, engine: (any AudioEngineControlling)?) {
        self.store = store
        self.engine = engine
    }

    /// Selected regions that still exist, in timeline order.
    private var selectedRegions: [(trackID: UUID, region: Region)] {
        store.selection.regionIDs.compactMap { store.region(id: $0) }.sorted { $0.region.start < $1.region.start }
    }

    /// The selected track, or the track of the first selected region.
    private var track: Track? {
        if let id = store.selection.trackID, let t = store.track(id: id) { return t }
        return selectedRegions.first.flatMap { store.track(id: $0.trackID) }
    }

    /// Selected regions on the shown track, so track and region sections never disagree.
    private func regions(on track: Track) -> [(trackID: UUID, region: Region)] {
        selectedRegions.filter { $0.trackID == track.id }
    }

    public var body: some View {
        Group {
            if let track {
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        trackSection(track)
                        if track.kind == .audio {
                            TrackInputSection(store: store, engine: engine, track: track)
                        }
                        regionSection(regions(on: track))
                        if let patch = track.synth { synthSection(track, patch: patch) }
                        effectsSection(track)
                    }
                }
            } else {
                EditorPlaceholder(symbol: "sidebar.right", message: "트랙이나 리전을 선택하세요")
            }
        }
        .frame(minWidth: 220)
        .soriPanel()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("인스펙터")
    }

    // MARK: Track

    private func trackSection(_ track: Track) -> some View {
        InspectorSection(title: "트랙") {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(TrackPalette.color(track.colorIndex))
                    .frame(width: 4, height: 16)
                    .accessibilityHidden(true)
                Text(track.kind == .instrument ? "악기 트랙" : "오디오 트랙")
                    .font(SoriFont.caption)
                    .foregroundStyle(SoriColor.secondaryText)
            }
            CommitTextField(label: "이름", value: track.name) { text in
                let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return nil }
                store.updateTrack(id: track.id, actionName: "Rename Track") { $0.name = name }
                return store.track(id: track.id)?.name
            }
            .id(track.id) // a half-typed name must never be committed to another track
        }
    }

    // MARK: Region

    @ViewBuilder
    private func regionSection(_ regions: [(trackID: UUID, region: Region)]) -> some View {
        if regions.count == 1, let selected = regions.first {
            regionEditor(selected.region, trackID: selected.trackID)
                .id(selected.region.id) // half-typed fields never commit to another region
        } else if regions.count > 1 {
            InspectorSection(title: "리전") {
                Text("리전 \(regions.count)개 선택됨")
                    .font(SoriFont.body)
                    .foregroundStyle(SoriColor.secondaryText)
            }
        }
    }

    private func regionEditor(_ region: Region, trackID: UUID) -> some View {
        let signature = store.project.timeSignature
        return InspectorSection(title: "리전") {
            CommitTextField(label: "이름", value: region.name) { text in
                let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return nil }
                store.mutateRegion(id: region.id, actionName: "Rename Region") { $0.name = name }
                return store.region(id: region.id)?.region.name
            }
            CommitTextField(label: "시작",
                            value: BarBeatText.position(region.start, signature: signature)) { text in
                guard let start = BarBeatText.parsePosition(text, signature: signature) else { return nil }
                store.moveRegion(id: region.id, toTrack: trackID, start: start)
                return store.region(id: region.id).map { BarBeatText.position($0.region.start, signature: signature) }
            }
            CommitTextField(label: "길이",
                            value: BarBeatText.duration(region.length, signature: signature)) { text in
                guard let length = BarBeatText.parseDuration(text, signature: signature) else { return nil }
                store.resizeRegion(id: region.id, start: region.start, length: length)
                return store.region(id: region.id).map { BarBeatText.duration($0.region.length, signature: signature) }
            }
            Text(regionTimeSummary(region))
                .font(SoriFont.captionNumber)
                .foregroundStyle(SoriColor.secondaryText)
            Text("마디.박.틱 형식 (길이는 마디.박.틱 수)")
                .font(SoriFont.caption)
                .foregroundStyle(SoriColor.secondaryText.opacity(0.8))
            if region.hasAudioContent { RegionFadeFields(store: store, region: region) }
        }
    }

    private func regionTimeSummary(_ region: Region) -> String {
        let start = store.project.seconds(at: region.start)
        let length = store.project.seconds(at: region.length)
        var kind = ""
        if case let .midi(notes) = region.content { kind = " · 노트 \(notes.count)개" }
        return String(format: "시작 %.2f s · 길이 %.2f s", start, length) + kind
    }

    // MARK: Synth

    private func synthSection(_ track: Track, patch: SynthPatch) -> some View {
        InspectorSection(title: "신스") {
            Picker("파형", selection: Binding(get: { patch.waveform }, set: { waveform in
                store.updateTrack(id: track.id, actionName: "Change Waveform") { $0.synth?.waveform = waveform }
            })) {
                ForEach(SynthPatch.Waveform.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .accessibilityLabel("파형")

            ForEach(SynthParameter.allCases, id: \.self) { parameter in
                let spec = parameter.spec
                ParameterSlider(label: spec.label,
                                normalized: spec.normalized(forValue: parameter.unitValue(in: patch)),
                                format: spec.format(normalized:),
                                edit: .store(store, "Edit Synth") { n in
                    store.updateTrack(id: track.id, actionName: "Edit Synth") { t in
                        guard let current = t.synth else { return }
                        t.synth = parameter.applying(unitValue: spec.value(forNormalized: n), to: current)
                    }
                })
            }
        }
    }

    // MARK: Effects

    private func effectsSection(_ track: Track) -> some View {
        let focus = EditorFocus.shared
        let focused = focus.focusedSlot(in: track)
        return InspectorSection(title: "이펙트") {
            if track.effects.isEmpty {
                Text("믹서에서 이펙트를 추가하세요")
                    .font(SoriFont.body)
                    .foregroundStyle(SoriColor.secondaryText)
            } else {
                Picker("편집할 이펙트", selection: Binding(get: { focused?.id }, set: { focus.effectSlotID = $0 })) {
                    Text("선택 안 함").tag(UUID?.none)
                    ForEach(Array(track.effects.enumerated()), id: \.element.id) { index, slot in
                        Text("\(index + 1). \(slot.kind.displayName)").tag(UUID?.some(slot.id))
                    }
                }
                .controlSize(.small)
                .accessibilityLabel("편집할 이펙트")
            }
            if let slot = focused { effectEditor(slot, track: track) }
        }
    }

    private func effectEditor(_ slot: EffectSlot, track: Track) -> some View {
        VStack(alignment: .leading, spacing: SoriSpacing.m) {
            Toggle("우회", isOn: Binding(get: { slot.isBypassed }, set: { _ in
                store.updateTrack(id: track.id, actionName: "Bypass Effect") {
                    $0.effects = EffectChainEditing.togglingBypass(slot.id, in: $0.effects)
                }
            }))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(SoriFont.body)
            .accessibilityLabel("\(slot.kind.displayName) 우회")

            ForEach(EffectParameterSpec.specs(for: slot.kind)) { spec in
                ParameterSlider(label: spec.label,
                                normalized: EffectParameterSpec.normalized(slot, key: spec.key),
                                format: spec.format(normalized:),
                                edit: .store(store, "Edit Effect") { n in
                    store.updateTrack(id: track.id, actionName: "Edit Effect") {
                        $0.effects = EffectChainEditing.setting(spec.key, to: n, slot: slot.id, in: $0.effects)
                    }
                })
            }
        }
        .opacity(slot.isBypassed ? 0.6 : 1)
    }
}

#Preview("인스펙터") {
    let store = EditorPreviewData.store()
    EditorFocus.shared.effectSlotID = store.project.tracks.first?.effects.first?.id
    return InspectorView(store: store, engine: SilentEngine())
        .frame(width: 260, height: 760)
}
