import DAWCore
import SwiftUI

/// Corner above the track headers: add track, snap and zoom.
struct ArrangeToolbar: View {
    let store: ProjectStore
    let ui: ArrangeViewState

    var body: some View {
        HStack(spacing: SoriSpacing.s) {
            Menu {
                Button("오디오 트랙") { store.addTrack(kind: .audio) }
                Button("악기 트랙") { store.addTrack(kind: .instrument) }
            } label: {
                Image(systemName: "plus")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("트랙 추가")
            .accessibilityLabel("트랙 추가")

            Menu {
                Picker("스냅", selection: Binding(get: { ui.snap }, set: { ui.snap = $0 })) {
                    ForEach(SnapGrid.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label(ui.snap.label, systemImage: "square.grid.3x1.below.line.grid.1x2")
                    .labelStyle(.titleAndIcon)
                    .font(SoriFont.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("스냅 (⌘ 누르고 드래그하면 일시 해제)")
            .accessibilityLabel("스냅")
            .accessibilityValue(ui.snap.label)

            Spacer(minLength: 0)

            zoomButton("minus.magnifyingglass", label: "가로 축소") { ui.zoomHorizontally(by: 1 / 1.4, anchorX: ui.viewportSize.width / 2) }
            zoomButton("plus.magnifyingglass", label: "가로 확대") { ui.zoomHorizontally(by: 1.4, anchorX: ui.viewportSize.width / 2) }
            zoomButton("arrow.up.and.down.text.horizontal", label: "트랙 높이 전환") {
                ui.zoomVertically(by: ui.trackHeight < 80 ? 1.6 : 1 / 1.6, anchorY: 0)
            }
        }
        .padding(.horizontal, SoriSpacing.m)
        .foregroundStyle(SoriColor.secondaryText)
    }

    private func zoomButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(SoriFont.body) }
            .buttonStyle(.borderless)
            .help(label)
            .accessibilityLabel(label)
    }
}
