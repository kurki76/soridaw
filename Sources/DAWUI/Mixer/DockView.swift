import DAWCore
import SwiftUI

public enum DockTab: String, CaseIterable, Identifiable, Sendable {
    case pianoRoll, mixer
    public var id: String { rawValue }
    var title: String { self == .pianoRoll ? "피아노롤" : "믹서" }
    var symbolName: String { self == .pianoRoll ? "pianokeys" : "slider.vertical.3" }
}

/// Bottom dock content for `RootView`: Piano Roll / Mixer tabs.
///
/// The piano roll shows the selected MIDI region (or the last one shown). Post
/// `DockView.openPianoRoll` with the region's `UUID` as `object` to switch to it
/// (arrange-ui uses this on region double-click).
public struct DockView: View {
    public static let openPianoRoll = Notification.Name("SoriDAW.DockView.openPianoRoll")

    let store: ProjectStore
    let engine: any AudioEngineControlling
    private let externalTab: Binding<DockTab>?

    @State private var localTab: DockTab = .pianoRoll
    @State private var pinnedRegionID: UUID?

    /// - Parameter tab: optional binding so the host can drive / observe the active tab.
    public init(store: ProjectStore, engine: any AudioEngineControlling, tab: Binding<DockTab>? = nil) {
        self.store = store
        self.engine = engine
        self.externalTab = tab
    }

    private var tab: Binding<DockTab> { externalTab ?? $localTab }

    /// First selected MIDI region, else the last region shown if it still exists.
    private var pianoRollRegionID: UUID? {
        let selectedMIDI = store.selection.regionIDs
            .compactMap { store.region(id: $0) }
            .filter { if case .midi = $0.region.content { return true } else { return false } }
            .min { $0.region.start < $1.region.start }
        if let selectedMIDI { return selectedMIDI.region.id }
        if let pinnedRegionID, store.region(id: pinnedRegionID) != nil { return pinnedRegionID }
        return nil
    }

    public var body: some View {
        VStack(spacing: 0) {
            tabBar
            Rectangle().fill(EditorStyle.divider).frame(height: 1)
            switch tab.wrappedValue {
            case .pianoRoll:
                if let id = pianoRollRegionID {
                    PianoRollView(store: store, engine: engine, regionID: id)
                        .onAppear { pinnedRegionID = id }
                        .onChange(of: id) { _, newID in pinnedRegionID = newID }
                } else {
                    EditorPlaceholder(symbol: "pianokeys", message: "MIDI 리전을 더블클릭하거나 선택하세요")
                }
            case .mixer:
                MixerView(store: store, engine: engine)
            }
        }
        .background(EditorStyle.background)
        .onReceive(NotificationCenter.default.publisher(for: Self.openPianoRoll)) { note in
            guard let id = note.object as? UUID, store.region(id: id) != nil else { return }
            pinnedRegionID = id
            store.selection.regionIDs = [id]
            tab.wrappedValue = .pianoRoll
        }
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(DockTab.allCases) { item in
                let isActive = tab.wrappedValue == item
                Button {
                    tab.wrappedValue = item
                } label: {
                    Label(item.title, systemImage: item.symbolName)
                        .font(EditorStyle.smallFont.weight(isActive ? .semibold : .regular))
                        .foregroundStyle(isActive ? EditorStyle.text : EditorStyle.secondaryText)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(isActive ? EditorStyle.accent : .clear).frame(height: 2)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(isActive ? [.isSelected, .isButton] : .isButton)
            }
            Spacer()
        }
        .padding(.horizontal, EditorStyle.spacing)
        .background(EditorStyle.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("도크 탭")
    }
}

#Preview("도크") {
    DockView(store: EditorPreviewData.store(), engine: SilentEngine())
        .frame(width: 900, height: 420)
}
