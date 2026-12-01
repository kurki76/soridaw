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

    var body: some View {
        VStack(spacing: EditorStyle.spacing) {
            header
            ScrollView(.vertical) {
                EffectSlotsView(track: track,
                                onChange: { name, chain in update(name) { $0.effects = chain } },
                                onFocus: focusEffect)
            }
            .frame(height: MixerMetrics.effectAreaHeight)
            .scrollIndicators(.never)

            PanControl(pan: track.pan, label: "\(track.name) 팬") { value in
                update("Pan") { $0.pan = value }
            }
            StripToggles(track: track) { name, change in update(name, change) }

            HStack(alignment: .bottom, spacing: 4) {
                FaderView(gain: track.volume, label: "\(track.name) 볼륨") { gain in
                    update("Volume") { $0.volume = min(max(gain, 0), MixerMath.maxGain) }
                }
                PolledMeter(engine: engine, trackID: track.id, label: track.name)
            }
            .frame(maxHeight: .infinity)

            Text(MixerMath.formatGain(track.volume))
                .font(EditorStyle.numberFont)
                .foregroundStyle(EditorStyle.text)
                .accessibilityHidden(true)
        }
        .padding(EditorStyle.tightSpacing + 2)
        .frame(width: MixerMetrics.stripWidth)
        .background(isSelected ? Color(hex: 0x232730) : EditorStyle.panel)
        .overlay(alignment: .top) {
            Rectangle().fill(isSelected ? EditorStyle.accent : .clear).frame(height: 2)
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
                    .fill(EditorStyle.trackColor(track.colorIndex))
                    .frame(width: 4, height: 14)
                Image(systemName: track.kind == .instrument ? "pianokeys" : "waveform")
                    .font(.system(size: 10))
                    .foregroundStyle(EditorStyle.secondaryText)
                Text(track.name)
                    .font(EditorStyle.smallFont.weight(.medium))
                    .foregroundStyle(EditorStyle.text)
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

    private func focusEffect(_ id: UUID) {
        store.selection.trackID = track.id
        EditorFocus.shared.effectSlotID = id
    }
}

/// Mute / Solo / Record-arm buttons. Letters are always shown so state is not colour-only.
struct StripToggles: View {
    let track: Track
    let onChange: (_ actionName: String, _ change: (inout Track) -> Void) -> Void

    var body: some View {
        HStack(spacing: 3) {
            toggle("M", isOn: track.isMuted, on: EditorStyle.accent, label: "뮤트") {
                onChange("Mute") { $0.isMuted.toggle() }
            }
            toggle("S", isOn: track.isSoloed, on: EditorStyle.positive, label: "솔로") {
                onChange("Solo") { $0.isSoloed.toggle() }
            }
            toggle("R", isOn: track.isRecordArmed, on: EditorStyle.record, label: "녹음 대기") {
                onChange("Record Arm") { $0.isRecordArmed.toggle() }
            }
        }
    }

    private func toggle(_ letter: String, isOn: Bool, on color: Color, label: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(letter)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isOn ? EditorStyle.background : EditorStyle.secondaryText)
                .frame(width: 22, height: 18)
                .background(isOn ? color : Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(isOn ? color : EditorStyle.divider))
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
        VStack(spacing: EditorStyle.spacing) {
            Text("마스터")
                .font(EditorStyle.smallFont.weight(.semibold))
                .foregroundStyle(EditorStyle.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Spacer().frame(height: MixerMetrics.effectAreaHeight)
            HStack(alignment: .bottom, spacing: 4) {
                FaderView(gain: store.project.masterVolume, label: "마스터 볼륨") { store.setMasterVolume($0) }
                PolledMeter(engine: engine, trackID: nil, label: "마스터")
            }
            .frame(maxHeight: .infinity)
            Text(MixerMath.formatGain(store.project.masterVolume))
                .font(EditorStyle.numberFont)
                .foregroundStyle(EditorStyle.text)
                .accessibilityHidden(true)
        }
        .padding(EditorStyle.tightSpacing + 2)
        .frame(width: MixerMetrics.stripWidth)
        .background(EditorStyle.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("마스터 채널")
    }
}
