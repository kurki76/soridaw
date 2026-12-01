import DAWCore
import SwiftUI

enum MixerMetrics {
    static let stripWidth: CGFloat = 104
    static let effectAreaHeight: CGFloat = 76
    static let sendAreaHeight: CGFloat = 62
    /// Strips never get shorter than this; the mixer scrolls vertically instead.
    static let minStripHeight: CGFloat = 470
    /// Rows above the fader on track strips (effects, sends, routing, pan, toggles, input), so
    /// strips without them keep their faders level with track faders.
    static let rowsAboveFader: CGFloat = effectAreaHeight + sendAreaHeight + 18 + 27 + 18 + StripInputRow.height
    static let masterFaderInset: CGFloat = rowsAboveFader + 5 * SoriSpacing.s
}

/// One track's channel strip: name, effect slots, sends, output / automation mode, pan,
/// M/S/R, fader + meter.
struct ChannelStripView: View {
    let track: Track
    let isSelected: Bool
    let store: ProjectStore
    let engine: any AudioEngineControlling

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: SoriSpacing.s) {
            header
            ScrollView(.vertical) {
                EffectSlotsView(effects: track.effects, ownerName: track.name,
                                onChange: { name, chain in update(name) { $0.effects = chain } },
                                onRemove: { store.removeTrackEffect(trackID: track.id, slotID: $0) },
                                onFocus: focusEffect)
            }
            .frame(height: MixerMetrics.effectAreaHeight)
            .scrollIndicators(.never)

            ScrollView(.vertical) {
                SendsView(track: track, buses: store.project.buses, store: store, engine: engine)
            }
            .frame(height: MixerMetrics.sendAreaHeight)
            .scrollIndicators(.never)

            HStack(spacing: 2) {
                OutputMenu(track: track, buses: store.project.buses) {
                    store.setTrackOutput(id: track.id, busID: $0)
                }
                AutomationModeMenu(mode: track.automationMode, ownerName: track.name) {
                    store.setAutomationMode(trackID: track.id, $0)
                }
            }
            .frame(height: 18)

            MixerAutomatedValue(engine: engine, lanes: track.automation, target: .pan, mode: track.automationMode,
                                staticValue: track.pan, denormalize: AutomationValue.pan(fromNormalized:)) { pan, automated in
                PanControl(pan: pan, label: "\(track.name) 팬", edit: panEdit, isAutomated: automated)
            }
            StripToggles(track: track) { name, change in update(name, change) }
            StripInputRow(track: track) { InputEditing.toggleMonitoring(store, trackID: track.id) }

            MixerAutomatedValue(engine: engine, lanes: track.automation, target: .volume, mode: track.automationMode,
                                staticValue: track.volume, denormalize: AutomationValue.gain(fromNormalized:)) { gain, automated in
                MixerFaderBlock(gain: gain, isAutomated: automated, label: "\(track.name) 볼륨", edit: volumeEdit) {
                    PolledMeter(engine: engine, trackID: track.id, label: track.name)
                }
            }
        }
        .padding(SoriSpacing.s)
        .frame(width: MixerMetrics.stripWidth)
        .background(isSelected ? ThemePalette(scheme).selectedStrip : SoriColor.panel)
        .overlay(alignment: .top) {
            Rectangle().fill(isSelected ? SoriColor.accent : .clear).frame(height: 2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(track.name) 채널")
    }

    private var header: some View {
        Button {
            store.selection.trackID = track.id
        } label: {
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(TrackPalette.color(track.colorIndex))
                    .frame(width: 4, height: 14)
                Image(systemName: track.kind == .instrument ? "pianokeys" : "waveform")
                    .font(.system(size: 10))
                    .foregroundStyle(SoriColor.secondaryText)
                Text(track.name)
                    .font(SoriFont.body.weight(.medium))
                    .foregroundStyle(SoriColor.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(track.name) 트랙 선택")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func update(_ actionName: String, _ change: (inout Track) -> Void) {
        store.updateTrack(id: track.id, actionName: actionName, change)
    }

    /// Volume drag: a live edit, or an automation write in touch/latch while playing.
    private var volumeEdit: LiveEdit<Double> {
        MixerAutomationEdits.trackVolume(store: store, engine: engine, track: track)
    }

    private var panEdit: LiveEdit<Double> {
        MixerAutomationEdits.trackPan(store: store, engine: engine, track: track)
    }

    private func focusEffect(_ id: UUID) {
        store.selection.trackID = track.id
        EditorFocus.shared.effectSlotID = id
    }
}

/// Mute / Solo / Record-arm buttons. Letters are always shown so state is not colour-only.
struct StripToggles: View {
    let track: Track
    let onChange: (_ actionName: String, _ change: (inout Track) -> Void) -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 3) {
            toggle("M", isOn: track.isMuted, on: SoriColor.accent, label: "뮤트") {
                onChange("Mute") { $0.isMuted.toggle() }
            }
            toggle("S", isOn: track.isSoloed, on: SoriColor.positive, label: "솔로") {
                onChange("Solo") { $0.isSoloed.toggle() }
            }
            toggle("R", isOn: track.isRecordArmed, on: SoriColor.record, label: "녹음 대기") {
                onChange("Record Arm") { $0.isRecordArmed.toggle() }
            }
        }
    }

    private func toggle(_ letter: String, isOn: Bool, on color: Color, label: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(letter)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isOn ? SoriColor.background : SoriColor.secondaryText)
                .frame(width: 22, height: 18)
                .background(isOn ? color : ThemePalette(scheme).well, in: RoundedRectangle(cornerRadius: SoriRadius.small))
                .overlay(RoundedRectangle(cornerRadius: SoriRadius.small).stroke(isOn ? color : SoriColor.divider))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(track.name) \(label)")
        .accessibilityValue(isOn ? "켜짐" : "꺼짐")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Fader + meter + gain readout. The readout turns accent while it shows an automated value.
struct MixerFaderBlock<Meter: View>: View {
    let gain: Double
    let isAutomated: Bool
    let label: String
    let edit: LiveEdit<Double>
    @ViewBuilder let meter: () -> Meter

    var body: some View {
        VStack(spacing: SoriSpacing.s) {
            HStack(alignment: .bottom, spacing: 4) {
                FaderView(gain: gain, label: label, edit: edit)
                meter()
            }
            .frame(maxHeight: .infinity)
            Text(MixerMath.formatGain(gain))
                .font(SoriFont.captionNumber)
                .foregroundStyle(isAutomated ? SoriColor.accent : SoriColor.text)
                .help(isAutomated ? "오토메이션 값" : "")
                .accessibilityHidden(true)
        }
    }
}

/// Master bus strip: master volume (with its automation lane) and master meter.
/// The master has no automation mode in the contract: its lane always plays like read, and the
/// "기록" toggle makes fader drags during playback write it like touch.
struct MasterStripView: View {
    let store: ProjectStore
    let engine: any AudioEngineControlling

    private var focus: EditorFocus { EditorFocus.shared }

    var body: some View {
        let isWriteEnabled = focus.isMasterAutomationWriteEnabled
        VStack(spacing: SoriSpacing.s) {
            HStack(spacing: 2) {
                Text("마스터")
                    .font(SoriFont.body.weight(.semibold))
                    .foregroundStyle(SoriColor.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                MasterWriteToggle(isOn: isWriteEnabled) { focus.isMasterAutomationWriteEnabled.toggle() }
            }
            Spacer().frame(height: MixerMetrics.masterFaderInset)
            MixerAutomatedValue(engine: engine, lanes: store.project.masterAutomation, target: .volume,
                                mode: MixerAutomationFollow.masterMode(isWriteEnabled: isWriteEnabled),
                                staticValue: store.project.masterVolume,
                                denormalize: AutomationValue.gain(fromNormalized:)) { gain, automated in
                MixerFaderBlock(gain: gain, isAutomated: automated, label: "마스터 볼륨",
                                edit: MixerAutomationEdits.masterVolume(store: store, engine: engine,
                                                                        isWriteEnabled: isWriteEnabled)) {
                    PolledMeter(engine: engine, trackID: nil, label: "마스터")
                }
            }
        }
        .padding(SoriSpacing.s)
        .frame(width: MixerMetrics.stripWidth)
        .background(SoriColor.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("마스터 채널")
    }
}

/// Small "기록" toggle on the master strip (session UI state): when on, master fader drags during
/// playback write the master volume lane (touch).
struct MasterWriteToggle: View {
    let isOn: Bool
    let onToggle: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: onToggle) {
            Text("기록")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(isOn ? SoriColor.background : SoriColor.secondaryText)
                .padding(.horizontal, 4)
                .frame(height: 16)
                .background(isOn ? SoriColor.record : ThemePalette(scheme).well,
                            in: RoundedRectangle(cornerRadius: SoriRadius.small))
                .overlay(RoundedRectangle(cornerRadius: SoriRadius.small).stroke(isOn ? SoriColor.record : SoriColor.divider))
        }
        .buttonStyle(.plain)
        .help("켜면 재생 중 마스터 페이더 움직임을 오토메이션으로 기록(터치)")
        .accessibilityLabel("마스터 오토메이션 기록")
        .accessibilityValue(isOn ? "켜짐" : "꺼짐")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
