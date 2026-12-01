import DAWCore
import SwiftUI

/// Audio track input: channel picker (from the input device's channel count), mono/stereo
/// and input monitoring. Without device information it offers channels 1–2 and says so.
struct TrackInputSection: View {
    let store: ProjectStore
    let engine: (any AudioEngineControlling)?
    let track: Track

    @State private var device = InputDeviceInfo(name: nil, channelCount: InputChannels.fallbackChannelCount)

    /// The engine does not publish device changes, so the list is re-read while the inspector shows.
    private static let deviceRefreshInterval: Duration = .seconds(2)

    var body: some View {
        InspectorSection(title: "입력") {
            channelPicker
            Toggle("스테레오", isOn: Binding(get: { track.input.isStereo }, set: { _ in toggleStereo() }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(SoriFont.body)
                .disabled(!track.input.isStereo && !InputChannels.canUseStereo(channelCount: device.channelCount))
                .accessibilityLabel("\(track.name) 스테레오 입력")
            Toggle("입력 모니터링", isOn: Binding(get: { track.isInputMonitored },
                                             set: { _ in InputEditing.toggleMonitoring(store, trackID: track.id) }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(SoriFont.body)
                .accessibilityLabel("\(track.name) 입력 모니터링")
            Text(footnote)
                .font(SoriFont.caption)
                .foregroundStyle(SoriColor.secondaryText.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
        .task { await refreshDevices() }
    }

    private var channelPicker: some View {
        let options = InputChannels.options(for: track.input, channelCount: device.channelCount)
        return Picker("채널", selection: Binding(get: { track.input }, set: { store.setTrackInput(id: track.id, $0) })) {
            ForEach(options) { option in
                Text(option.label).tag(option.input)
            }
        }
        .controlSize(.small)
        .font(SoriFont.body)
        .accessibilityLabel("\(track.name) 입력 채널")
    }

    private var footnote: String {
        let source = device.name ?? "장치 정보 없음 — 기본 채널 1–2 표시"
        let monitoring = track.isInputMonitored ? "녹음 대기 중에 입력이 들립니다" : "모니터링 꺼짐"
        return "\(source) · \(monitoring)"
    }

    private func toggleStereo() {
        InputEditing.toggleStereo(store, trackID: track.id, channelCount: device.channelCount)
    }

    private func refreshDevices() async {
        guard let engine else { return }
        while !Task.isCancelled {
            let latest = InputChannels.device(in: engine.inputDevices, selectedID: engine.selectedInputDeviceID)
            if latest != device { device = latest }
            try? await Task.sleep(for: Self.deviceRefreshInterval)
        }
    }
}
