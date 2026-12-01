import AppKit
import DAWCore
import SwiftUI

/// One track header: colour/reorder handle, editable name, M/S/R, volume and meter.
struct TrackHeaderRow: View {
    let store: ProjectStore
    let engine: any AudioEngineControlling
    let track: Track
    let index: Int
    let height: CGFloat

    @State private var nameDraft = ""
    @State private var volumeDraft: Double?
    @State private var reorderOffset: CGFloat = 0
    @FocusState private var isNameFocused: Bool

    private var isSelected: Bool { store.selection.trackID == track.id }

    var body: some View {
        HStack(spacing: 0) {
            reorderHandle
            VStack(alignment: .leading, spacing: SoriSpacing.xs) {
                HStack(spacing: SoriSpacing.xs) {
                    Image(systemName: track.kind == .audio ? "waveform" : "pianokeys")
                        .font(SoriFont.caption)
                        .foregroundStyle(SoriColor.secondaryText)
                        .accessibilityLabel(track.kind == .audio ? "오디오 트랙" : "악기 트랙")
                    nameField
                    TrackToggle(letter: "M", label: "음소거", isOn: track.isMuted, onColor: SoriColor.accent) {
                        store.updateTrack(id: track.id, actionName: "Mute Track") { $0.isMuted.toggle() }
                    }
                    TrackToggle(letter: "S", label: "솔로", isOn: track.isSoloed, onColor: SoriColor.positive) {
                        store.updateTrack(id: track.id, actionName: "Solo Track") { $0.isSoloed.toggle() }
                    }
                    TrackToggle(letter: "R", label: "녹음 대기", isOn: track.isRecordArmed, onColor: SoriColor.record) {
                        store.updateTrack(id: track.id, actionName: "Arm Track") { $0.isRecordArmed.toggle() }
                    }
                    if track.kind == .audio {
                        TrackToggle(letter: "I", label: "입력 모니터링", isOn: track.isInputMonitored, onColor: SoriColor.positive) {
                            store.setInputMonitoring(id: track.id, !track.isInputMonitored)
                        }
                        .help("입력 모니터링 (녹음 대기 중 입력을 이 트랙으로 들려줌)")
                    }
                }
                if height >= 54 { volumeRow }
                meterRow
            }
            .padding(.horizontal, SoriSpacing.m)
            .padding(.vertical, SoriSpacing.s)
        }
        .frame(height: height)
        .background(isSelected ? SoriColor.accent.opacity(0.08) : SoriColor.panel)
        .soriHairline(.bottom)
        .contentShape(Rectangle())
        .onTapGesture { store.selection.trackID = track.id }
        .offset(y: reorderOffset)
        .zIndex(reorderOffset == 0 ? 0 : 1)
        .contextMenu { menu }
        .onAppear { nameDraft = track.name }
        .onChange(of: track.name) { _, new in if !isNameFocused { nameDraft = new } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("트랙 \(index + 1): \(track.name)")
    }

    // MARK: Parts

    private var reorderHandle: some View {
        Rectangle()
            .fill(TrackPalette.color(track.colorIndex))
            .frame(width: 5)
            .overlay(Rectangle().fill(.clear).frame(width: 12).contentShape(Rectangle()))
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { reorderOffset = $0.translation.height }
                .onEnded { v in
                    let delta = Int((v.translation.height / max(height, 1)).rounded())
                    reorderOffset = 0
                    moveTrack(by: delta)
                })
            .onHover { inside in if inside { NSCursor.openHand.push() } else { NSCursor.pop() } }
            .accessibilityLabel("순서 바꾸기 손잡이, 색 \(TrackPalette.name(track.colorIndex))")
    }

    private var nameField: some View {
        TextField("트랙 이름", text: $nameDraft)
            .textFieldStyle(.plain)
            .font(SoriFont.label)
            .foregroundStyle(SoriColor.text)
            .focused($isNameFocused)
            .onSubmit(commitName)
            .onChange(of: isNameFocused) { _, focused in if !focused { commitName() } }
            .accessibilityLabel("트랙 이름")
    }

    /// While an audio track is armed the engine meters its input; the "입력" tag says so.
    private var meterRow: some View {
        let showsInput = track.kind == .audio && track.isRecordArmed
        return HStack(spacing: SoriSpacing.xs) {
            if showsInput {
                Text("입력")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(SoriColor.record)
                    .accessibilityLabel("미터가 입력 레벨을 표시 중")
            }
            MeterBar(engine: engine, trackID: track.id).frame(height: 5)
        }
    }

    private var volumeRow: some View {
        let volume = volumeDraft ?? track.volume
        return HStack(spacing: SoriSpacing.xs) {
            Slider(value: Binding(get: { volume }, set: { volumeDraft = $0 }), in: 0...2) { editing in
                guard !editing, let v = volumeDraft else { return }
                store.updateTrack(id: track.id, actionName: "Track Volume") { $0.volume = v }
                volumeDraft = nil
            }
            .controlSize(.mini)
            .accessibilityLabel("볼륨")
            .accessibilityValue(TimeFormat.decibels(gain: volume))
            Text(TimeFormat.decibels(gain: volume))
                .font(SoriFont.captionNumber)
                .foregroundStyle(SoriColor.secondaryText)
                .frame(width: 52, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .onTapGesture(count: 2) {
            store.updateTrack(id: track.id, actionName: "Track Volume") { $0.volume = 1 }
        }
    }

    @ViewBuilder private var menu: some View {
        Menu("색") {
            ForEach(0..<TrackPalette.count, id: \.self) { i in
                Button(TrackPalette.name(i)) {
                    store.setTrackColor(id: track.id, colorIndex: i)
                }
            }
        }
        Button("위로 이동") { moveTrack(by: -1) }.disabled(index == 0)
        Button("아래로 이동") { moveTrack(by: 1) }.disabled(index >= store.project.tracks.count - 1)
        Divider()
        Button("트랙 삭제", role: .destructive) { store.removeTrack(id: track.id) }
    }

    // MARK: Actions

    private func commitName() {
        let name = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { nameDraft = track.name; return }
        guard name != track.name else { return }
        store.renameTrack(id: track.id, to: name)
    }

    private func moveTrack(by delta: Int) {
        guard delta != 0, let from = store.project.tracks.firstIndex(where: { $0.id == track.id }) else { return }
        store.moveTrack(id: track.id, to: from + delta)
    }
}

/// Lettered toggle (M/S/R). The letter is always shown so state never relies on colour alone.
struct TrackToggle: View {
    let letter: String
    let label: String
    let isOn: Bool
    let onColor: Color
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(letter)
                .font(.system(size: 10, weight: .bold).monospaced())
                .frame(width: 18, height: 16)
                .foregroundStyle(isOn ? SoriColor.background : SoriColor.secondaryText)
                .background(
                    RoundedRectangle(cornerRadius: SoriRadius.small)
                        .fill(isOn ? onColor : (isHovering ? SoriColor.divider : .clear))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: SoriRadius.small)
                        .strokeBorder(isOn ? onColor : SoriColor.divider, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "켬" : "끔")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
