import DAWCore
import SwiftUI

/// Count-in choice for recording (off / 1 / 2 bars), stored in the project.
struct CountInMenu: View {
    let store: ProjectStore

    static let choices = [0, 1, 2]

    static func label(_ bars: Int) -> String { bars == 0 ? "끔" : "\(bars)마디" }

    var body: some View {
        let bars = store.project.countInBars
        Menu {
            Picker("카운트인", selection: Binding(get: { bars }, set: { store.setCountIn(bars: $0) })) {
                ForEach(Self.choices, id: \.self) { Text(Self.label($0)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: SoriSpacing.xxs) {
                Image(systemName: "timer")
                Text(bars == 0 ? "카운트인" : Self.label(bars)).font(SoriFont.captionNumber)
            }
            .foregroundStyle(bars == 0 ? SoriColor.secondaryText : SoriColor.accent)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("녹음 전 카운트인")
        .accessibilityLabel("카운트인")
        .accessibilityValue(Self.label(bars))
    }
}

/// Input device picker in a popover. Hidden while the engine reports no devices.
struct InputDeviceButton: View {
    let session: SoriSession
    @State private var isPresented = false

    var body: some View {
        // Devices come and go; re-read them every couple of seconds instead of at 30 Hz.
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            let devices = session.engine.inputDevices
            if !devices.isEmpty { button(devices) }
        }
    }

    private func button(_ devices: [AudioInputDevice]) -> some View {
        let selected = session.engine.selectedInputDeviceID
        let name = devices.first { $0.id == selected }?.name ?? "시스템 기본"
        return TransportButton(symbol: "mic", label: "입력 장치: \(name)", isOn: isPresented) { isPresented.toggle() }
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                InputDeviceList(devices: devices, selectedID: selected) { id in
                    do { try session.engine.selectInputDevice(id: id) } catch { session.ui.present(error) }
                    isPresented = false
                }
            }
    }
}

private struct InputDeviceList: View {
    let devices: [AudioInputDevice]
    let selectedID: String?
    let onSelect: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SoriSpacing.xxs) {
            Text("입력 장치").font(SoriFont.caption).foregroundStyle(SoriColor.secondaryText)
                .padding(.bottom, SoriSpacing.xs)
            row("시스템 기본 입력", detail: nil, isSelected: selectedID == nil) { onSelect(nil) }
            Divider()
            ForEach(devices) { d in
                row(d.name, detail: "\(d.channelCount)채널", isSelected: d.id == selectedID) { onSelect(d.id) }
            }
        }
        .padding(SoriSpacing.l)
        .frame(minWidth: 240)
    }

    private func row(_ title: String, detail: String?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: SoriSpacing.s) {
                Image(systemName: "checkmark").opacity(isSelected ? 1 : 0).foregroundStyle(SoriColor.accent)
                Text(title).font(SoriFont.body).foregroundStyle(SoriColor.text)
                Spacer(minLength: SoriSpacing.l)
                if let detail { Text(detail).font(SoriFont.captionNumber).foregroundStyle(SoriColor.secondaryText) }
            }
            .contentShape(Rectangle())
            .padding(.vertical, SoriSpacing.xxs)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
