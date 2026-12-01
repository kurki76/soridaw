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
/// The piano roll shows the selected MIDI region (or the last one shown). It switches to a region on
/// `.soriOpenPianoRoll` (posted by the arrange view on double-click; only for this dock's store) and on
/// `DockView.openPianoRoll` with the region's `UUID` as `object`.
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
                .soriHairline(.bottom)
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
        .background(SoriColor.background)
        .onReceive(NotificationCenter.default.publisher(for: Self.openPianoRoll)) { note in
            if let id = note.object as? UUID { open(id) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .soriOpenPianoRoll)) { note in
            if let id = Self.regionID(fromOpenRequest: note, for: store) { open(id) }
        }
    }

    /// Region of a `.soriOpenPianoRoll` notification, or nil when it was posted for another store
    /// (another window) or carries no region id.
    static func regionID(fromOpenRequest note: Notification, for store: ProjectStore) -> UUID? {
        guard let sender = note.object as? ProjectStore, sender === store else { return nil }
        return note.userInfo?[SoriNotificationKey.regionID] as? UUID
    }

    private func open(_ id: UUID) {
        guard store.region(id: id) != nil else { return }
        pinnedRegionID = id
        if store.selection.regionIDs != [id] { store.selection.regionIDs = [id] }
        tab.wrappedValue = .pianoRoll
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(DockTab.allCases) { item in
                let isActive = tab.wrappedValue == item
                Button {
                    tab.wrappedValue = item
                } label: {
                    Label(item.title, systemImage: item.symbolName)
                        .font(SoriFont.body.weight(isActive ? .semibold : .regular))
                        .foregroundStyle(isActive ? SoriColor.text : SoriColor.secondaryText)
                        .padding(.horizontal, 10)
                        .frame(height: SoriLayout.dockTabBarHeight)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(isActive ? SoriColor.accent : .clear).frame(height: 2)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(isActive ? [.isSelected, .isButton] : .isButton)
            }
            Spacer()
        }
        .padding(.horizontal, SoriSpacing.m)
        .background(SoriColor.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("도크 탭")
    }
}

#Preview("도크") {
    DockView(store: EditorPreviewData.store(), engine: SilentEngine())
        .frame(width: 900, height: 420)
}
