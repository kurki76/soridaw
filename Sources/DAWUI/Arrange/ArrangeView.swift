import AppKit
import DAWCore
import SwiftUI

/// Arrange area: toolbar + ruler on top, track headers on the left, the region timeline on the right.
/// Scrolling is virtual (offsets in `ArrangeViewState`) so only on-screen tracks and regions are built or drawn.
public struct ArrangeView: View {
    let store: ProjectStore
    let engine: any AudioEngineControlling
    let ui: ArrangeViewState
    let onOpenRegion: (UUID) -> Void
    let onSplit: () -> Void

    @State private var interaction = TimelineInteraction()
    /// Keyboard focus of the arrange area; mirrored to `ui.isArrangeFocused` for the key handler and menus.
    @FocusState private var isFocused: Bool
    @State private var isDropTargeted = false

    public init(store: ProjectStore, engine: any AudioEngineControlling, ui: ArrangeViewState,
                onOpenRegion: @escaping (UUID) -> Void = { _ in }, onSplit: @escaping () -> Void = {}) {
        self.store = store; self.engine = engine; self.ui = ui
        self.onOpenRegion = onOpenRegion; self.onSplit = onSplit
    }

    private var headerWidth: CGFloat { SoriLayout.trackHeaderWidth }

    public var body: some View {
        let contentWidth = ui.contentWidth(for: store.project)
        let contentHeight = ui.contentHeight(for: store.project)

        VStack(spacing: 0) {
            HStack(spacing: 0) {
                tempoHeader
                    .frame(width: headerWidth)
                    .soriHairline(.trailing)
                TempoLaneView(store: store, ui: ui, onActivate: activate)
            }
            .frame(height: SoriLayout.tempoLaneHeight)
            .background(SoriColor.panel)
            .soriHairline(.bottom)

            HStack(spacing: 0) {
                ArrangeToolbar(store: store, ui: ui)
                    .frame(width: headerWidth)
                    .soriHairline(.trailing)
                RulerView(store: store, engine: engine, ui: ui, onActivate: activate)
            }
            .frame(height: SoriLayout.rulerHeight)
            .background(SoriColor.panel)
            .soriHairline(.bottom)

            HStack(spacing: 0) {
                markerHeader
                    .frame(width: headerWidth)
                    .soriHairline(.trailing)
                MarkerLaneView(store: store, engine: engine, ui: ui, onActivate: activate)
            }
            .frame(height: SoriLayout.markerLaneHeight)
            .background(SoriColor.panel)

            HStack(spacing: 0) {
                TrackHeaderColumn(store: store, engine: engine, ui: ui)
                    .frame(width: headerWidth)
                    .soriHairline(.trailing)
                timeline
                ScrollerBar(axis: .vertical, contentLength: contentHeight, viewportLength: ui.viewportSize.height,
                            offset: ui.scrollY) { ui.scrollY = $0 }
            }

            ArrangeBusAutomationSection(store: store, engine: engine, ui: ui, onActivate: activate)

            HStack(spacing: 0) {
                Color.clear.frame(width: headerWidth)
                ScrollerBar(axis: .horizontal, contentLength: contentWidth, viewportLength: ui.viewportSize.width,
                            offset: ui.scrollX) { ui.scrollX = $0 }
                Color.clear.frame(width: SoriLayout.scrollerThickness)
            }
            .frame(height: SoriLayout.scrollerThickness)
            .background(SoriColor.panel)
        }
        .background(EventMonitorView(onScroll: handleScroll, onMagnify: handleMagnify))
        .onChange(of: contentWidth) { _, _ in clamp() }
        .onChange(of: contentHeight) { _, _ in clamp() }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onChange(of: isFocused) { _, focused in ui.isArrangeFocused = focused }
        .modifier(EditMenuCommands(session: SoriSession(store: store, engine: engine, ui: ui)))
        .onAppear {
            interaction.onOpenRegion = onOpenRegion
            isFocused = true
        }
    }

    /// Clicking the timeline, ruler or marker lane gives the arrange area keyboard focus.
    private func activate() {
        if !isFocused { isFocused = true }
    }

    private var timeline: some View {
        GeometryReader { geo in
            ZStack {
                TimelineCanvasView(store: store, engine: engine, ui: ui, interaction: interaction,
                                   onSplit: onSplit, onActivate: activate)
                PlayheadOverlay(engine: engine, ui: ui)
                if store.project.tracks.isEmpty { emptyState }
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: SoriRadius.medium)
                        .strokeBorder(SoriColor.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .allowsHitTesting(false)
                }
            }
            .dropDestination(for: URL.self) { urls, location in
                dropAudio(urls, at: location)
            } isTargeted: { isDropTargeted = $0 }
            .onAppear { ui.viewportSize = geo.size; clamp() }
            .onChange(of: geo.size) { _, size in ui.viewportSize = size; clamp() }
        }
        .clipped()
    }

    private var emptyState: some View {
        VStack(spacing: SoriSpacing.m) {
            Text("트랙이 없습니다").font(SoriFont.title).foregroundStyle(SoriColor.text)
            HStack(spacing: SoriSpacing.m) {
                Button("오디오 트랙 추가") { store.addTrack(kind: .audio) }
                Button("악기 트랙 추가") { store.addTrack(kind: .instrument) }
            }
        }
    }

    private var tempoHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("박자").frame(height: SoriLayout.tempoLaneHeight / 2)
            Text("템포").frame(height: SoriLayout.tempoLaneHeight / 2)
        }
        .font(SoriFont.caption)
        .foregroundStyle(SoriColor.secondaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SoriSpacing.m)
        .help("템포·박자 레인: 빈 곳을 더블클릭해 추가, 깃발을 드래그해 이동, 더블클릭해 편집")
    }

    private var markerHeader: some View {
        let session = SoriSession(store: store, engine: engine, ui: ui)
        return HStack(spacing: SoriSpacing.xs) {
            Text("마커").font(SoriFont.caption).foregroundStyle(SoriColor.secondaryText)
            Spacer(minLength: 0)
            markerButton("chevron.left", label: "이전 마커로 (⌥⌘[)") { session.goToPreviousMarker() }
            markerButton("chevron.right", label: "다음 마커로 (⌥⌘])") { session.goToNextMarker() }
            markerButton("plus", label: "재생헤드에 마커 추가 (⌥⌘M)") { session.addMarkerAtPlayhead() }
        }
        .padding(.horizontal, SoriSpacing.m)
    }

    private func markerButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 9, weight: .semibold)) }
            .buttonStyle(.borderless)
            .foregroundStyle(SoriColor.secondaryText)
            .help(label)
            .accessibilityLabel(label)
    }

    // MARK: Drag & drop

    /// Finder files dropped on the timeline (`location` is in viewport coordinates).
    private func dropAudio(_ urls: [URL], at location: CGPoint) -> Bool {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return false }
        let target = AudioDrop.target(
            at: CGPoint(x: location.x + ui.scrollX, y: location.y + ui.scrollY), in: store.project,
            scale: ui.scale, lanes: ui.lanes(for: store.project),
            snap: ui.snap, bypassSnap: NSEvent.modifierFlags.contains(.command))
        let failures = AudioDrop.perform(files, at: target, store: store, engine: engine)
        if !failures.isEmpty { ui.errorMessage = AudioDrop.failureSummary(failures) }
        activate()
        return failures.count < files.count
    }

    // MARK: Scroll & zoom

    private func clamp() {
        ui.clampScroll(contentWidth: ui.contentWidth(for: store.project),
                       contentHeight: ui.contentHeight(for: store.project))
    }

    /// Point → timeline-viewport coordinates.
    private func timelinePoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - headerWidth,
                y: p.y - SoriLayout.tempoLaneHeight - SoriLayout.rulerHeight - SoriLayout.markerLaneHeight)
    }

    private func handleScroll(_ event: NSEvent, _ p: CGPoint) -> Bool {
        let precise = event.hasPreciseScrollingDeltas
        let dx = event.scrollingDeltaX * (precise ? 1 : 10)
        let dy = event.scrollingDeltaY * (precise ? 1 : 10)
        let local = timelinePoint(p)
        let flags = event.modifierFlags
        if flags.contains(.command) {
            ui.zoomHorizontally(by: exp(Double(dy) * 0.01), anchorX: max(0, local.x))
        } else if flags.contains(.option) {
            ui.zoomVertically(by: exp(Double(dy) * 0.01), anchorY: max(0, local.y))
        } else if flags.contains(.shift), dx == 0 {
            ui.scrollX -= dy
        } else {
            ui.scrollX -= dx
            ui.scrollY -= dy
        }
        clamp()
        return true
    }

    private func handleMagnify(_ event: NSEvent, _ p: CGPoint) -> Bool {
        ui.zoomHorizontally(by: 1 + Double(event.magnification), anchorX: max(0, timelinePoint(p).x))
        clamp()
        return true
    }
}

/// Track headers for the visible rows only, offset to match the timeline's vertical scroll.
struct TrackHeaderColumn: View {
    let store: ProjectStore
    let engine: any AudioEngineControlling
    let ui: ArrangeViewState

    var body: some View {
        let tracks = store.project.tracks
        let lanes = ui.lanes(for: store.project)
        let rows = lanes.visibleTracks(top: ui.scrollY, height: max(ui.viewportSize.height, 1) + ui.trackHeight)

        ZStack(alignment: .topLeading) {
            SoriColor.background
            ForEach(rows.map { (index: $0, track: tracks[$0]) }, id: \.track.id) { row in
                VStack(spacing: 0) {
                    TrackHeaderRow(store: store, engine: engine, ui: ui, track: row.track, index: row.index, height: ui.trackHeight)
                    ForEach(lanes.rows(ofTrack: row.index), id: \.self) { sub in
                        LaneRowHeader(store: store, engine: engine, ui: ui, track: row.track, row: sub)
                    }
                }
                .offset(y: lanes.y(ofTrack: row.index) - ui.scrollY)
            }
        }
        .clipped()
    }
}

/// Standard Edit-menu items (Cut/Copy/Paste/Delete/Select All) act on regions while the arrange area
/// is focused. Keys are also handled earlier by `SoriSession.handleKey`; these cover menu clicks.
private struct EditMenuCommands: ViewModifier {
    let session: SoriSession

    func body(content: Content) -> some View {
        content
            .onCommand(#selector(NSText.cut(_:))) { session.cutSelection() }
            .onCommand(#selector(NSText.copy(_:))) { session.copySelection() }
            .onCommand(#selector(NSText.paste(_:))) { session.paste() }
            .onCommand(#selector(NSText.delete(_:))) { session.deleteSelectionOrMarker() }
            .onCommand(#selector(NSText.selectAll(_:))) { session.selectAllRegions() }
    }
}
