import DAWCore
import SwiftUI

/// Main window layout: transport bar / arrange / bottom dock / right inspector.
///
/// The dock and inspector are view slots filled by editors-ui:
/// ```swift
/// RootView(store: store, engine: engine) {
///     DockView(store: store, engine: engine)
/// } inspector: {
///     InspectorView(store: store, engine: engine)
/// }
/// ```
/// `ArrangeViewState` is placed in the environment (`@Environment(ArrangeViewState.self)`) so slot views can
/// read `pianoRollRegionID`; region double-clicks also post `.soriOpenPianoRoll`.
public struct RootView<DockContent: View, InspectorContent: View>: View {
    let store: ProjectStore
    let engine: any AudioEngineControlling
    let dock: DockContent
    let inspector: InspectorContent

    @State private var ui = ArrangeViewState()

    public init(store: ProjectStore, engine: any AudioEngineControlling,
                @ViewBuilder dock: () -> DockContent,
                @ViewBuilder inspector: () -> InspectorContent) {
        self.store = store
        self.engine = engine
        self.dock = dock()
        self.inspector = inspector()
    }

    private var session: SoriSession { SoriSession(store: store, engine: engine, ui: ui) }

    public var body: some View {
        let session = session
        VStack(spacing: 0) {
            TransportBar(session: session)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ArrangeView(store: store, engine: engine, ui: ui,
                                onOpenRegion: { session.openRegion($0) },
                                onSplit: { session.splitAtPlayhead() })
                    if ui.isDockVisible {
                        DockContainer(ui: ui, content: dock)
                            .transition(.move(edge: .bottom))
                    }
                }
                if ui.isInspectorVisible {
                    InspectorContainer(content: inspector)
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(.easeOut(duration: 0.18), value: ui.isDockVisible)
            .animation(.easeOut(duration: 0.18), value: ui.isInspectorVisible)
        }
        .frame(minWidth: 900, minHeight: 540)
        .background(SoriColor.background)
        .background(EventMonitorView(onKeyDown: { session.handleKey($0) }))
        .environment(ui)
        .focusedSceneValue(\.soriSession, session)
        .focusedSceneValue(\.soriArrangeFocused, ui.isArrangeFocused)
        .alert("작업을 완료할 수 없습니다", isPresented: Binding(
            get: { ui.errorMessage != nil },
            set: { if !$0 { ui.errorMessage = nil } }
        )) {
            Button("확인", role: .cancel) { ui.errorMessage = nil }
        } message: {
            Text(ui.errorMessage ?? "")
        }
        .overlay(alignment: .bottomLeading) { if ui.isBouncing { bouncingBadge } }
        .sheet(isPresented: Binding(get: { ui.isExportPresented }, set: { ui.isExportPresented = $0 })) {
            ExportSheet(session: session)
        }
        .onAppear(perform: connectEngine)
        .onChange(of: ObjectIdentifier(store)) { _, _ in
            ui.waveforms.reset()
            ui.selectedMarkerID = nil
            ui.regionClipboard = RegionClipboard()   // audio file names belong to the old bundle
            ui.automationTrackIDs = []
            ui.expandedTakeRegionIDs = []
            ui.automationSelection = nil
            ui.automationWriteOwner = nil
            ui.isLatchPassHeld = false
            connectEngine()
        }
        // Saved punch range → engine on open/switch (connectEngine) and whenever it changes (edits, undo/redo).
        .onChange(of: store.project.punch) { _, _ in session.syncEnginePunch() }
        // A latch pass held after its control was released closes when playback stops by itself.
        .task(id: ui.isLatchPassHeld) { await watchHeldLatchPass(session) }
    }

    /// Polls the transport (~30 Hz, like the transport bar) while a latch pass is held open.
    private func watchHeldLatchPass(_ session: SoriSession) async {
        while ui.isLatchPassHeld, !Task.isCancelled {
            if session.closeLatchPassIfStopped() { return }
            try? await Task.sleep(for: .milliseconds(33))
        }
    }

    /// Feeds project changes to the engine unless the host app already did.
    private func connectEngine() {
        let engine = engine
        if store.onChange == nil {
            store.onChange = { [weak store] project in
                guard let store else { return }
                engine.load(project: project, bundleURL: store.workingBundleURL)
            }
        }
        // The working bundle is the staging folder before the first save, so recordings and
        // imported audio made before saving still resolve (and move into the bundle on save).
        engine.load(project: store.project, bundleURL: store.workingBundleURL)
        session.syncEnginePunch()
    }

    private var bouncingBadge: some View {
        HStack(spacing: SoriSpacing.s) {
            ProgressView().controlSize(.small)
            Text("내보내는 중…").font(SoriFont.body)
        }
        .padding(.horizontal, SoriSpacing.l)
        .padding(.vertical, SoriSpacing.s)
        .background(RoundedRectangle(cornerRadius: SoriRadius.large).fill(SoriColor.panel))
        .overlay(RoundedRectangle(cornerRadius: SoriRadius.large).strokeBorder(SoriColor.divider))
        .padding(SoriSpacing.l)
        .accessibilityElement(children: .combine)
    }
}

public extension RootView where DockContent == DockPlaceholder, InspectorContent == InspectorPlaceholder {
    /// Layout with placeholder dock/inspector (used until editors-ui views are injected).
    init(store: ProjectStore, engine: any AudioEngineControlling) {
        self.init(store: store, engine: engine) { DockPlaceholder() } inspector: { InspectorPlaceholder(store: store) }
    }
}

// MARK: Focused session for menu commands

struct SoriSessionKey: FocusedValueKey {
    typealias Value = SoriSession
}

struct SoriArrangeFocusedKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var soriSession: SoriSession? {
        get { self[SoriSessionKey.self] }
        set { self[SoriSessionKey.self] = newValue }
    }

    /// True while the arrange area has keyboard focus (region menu items are enabled only then).
    var soriArrangeFocused: Bool? {
        get { self[SoriArrangeFocusedKey.self] }
        set { self[SoriArrangeFocusedKey.self] = newValue }
    }
}
