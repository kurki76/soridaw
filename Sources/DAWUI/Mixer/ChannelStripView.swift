import DAWCore
import SwiftUI

enum MixerMetrics {
    static let stripWidth: CGFloat = 96
    static let effectAreaHeight: CGFloat = 108
}

/// One track's channel strip: name, effect slots, pan, M/S/R, fader + meter.
struct ChannelStripView: View {
    let track: Track
    let isSelected: Bool
    let store: ProjectStore
    let engine: any AudioEngineControlling

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: SoriSpacing.m) {
            header
            ScrollView(.vertical) {
                EffectSlotsView(track: track,
                                onChange: { name, chain in update(name) { $0.effects = chain } },
                                onFocus: focusEffect)
            }
            .frame(height: MixerMetrics.effectAreaHeight)
            .scrollIndicators(.never)

            PanControl(pan: track.pan, label: "\(track.name) 팬", edit: liveEdit("Pan") { $0.pan = $1 })
            StripToggles(track: track) { name, change in update(name, change) }
            StripInputRow(track: track) { InputEditing.toggleMonitoring(store, trackID: track.id) }

            HStack(alignment: .bottom, spacing: 4) {
                FaderView(gain: track.volume, label: "\(track.name) 볼륨",
                          edit: liveEdit("Volume") { $0.volume = min(max($1, 0), MixerMath.maxGain) })
                PolledMeter(engine: engine, trackID: track.id, label: track.name)
            }
            .frame(maxHeight: .infinity)

            Text(MixerMath.formatGain(track.volume))
                .font(SoriFont.captionNumber)
                .foregroundStyle(SoriColor.text)
                .accessibilityHidden(true)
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

    /// Live track edit: every drag step updates the track, the whole drag is one undo step.
    private func liveEdit(_ actionName: String,
                          _ assign: @escaping (inout Track, Double) -> Void) -> LiveEdit<Double> {
        let store = store, id = track.id
        return .store(store, actionName) { value in
            store.updateTrack(id: id, actionName: actionName) { assign(&$0, value) }
        }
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

/// Master bus strip: master volume and master meter (no effects in contract v1).
struct MasterStripView: View {
    let store: ProjectStore
    let engine: any AudioEngineControlling

    var body: some View {
        VStack(spacing: SoriSpacing.m) {
            Text("마스터")
                .font(SoriFont.body.weight(.semibold))
                .foregroundStyle(SoriColor.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Spacer().frame(height: MixerMetrics.effectAreaHeight)
            HStack(alignment: .bottom, spacing: 4) {
                FaderView(gain: store.project.masterVolume, label: "마스터 볼륨",
                          edit: .store(store, "Master Volume") { store.setMasterVolume($0) })
                PolledMeter(engine: engine, trackID: nil, label: "마스터")
            }
            .frame(maxHeight: .infinity)
            Text(MixerMath.formatGain(store.project.masterVolume))
                .font(SoriFont.captionNumber)
                .foregroundStyle(SoriColor.text)
                .accessibilityHidden(true)
        }
        .padding(SoriSpacing.s)
        .frame(width: MixerMetrics.stripWidth)
        .background(SoriColor.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("마스터 채널")
    }
}
