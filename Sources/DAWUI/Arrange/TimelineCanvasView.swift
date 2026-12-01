import DAWCore
import SwiftUI

/// Lanes, grid and regions in one `Canvas`, plus the pointer gesture that edits them.
struct TimelineCanvasView: View {
    let store: ProjectStore
    let engine: any AudioEngineControlling
    let ui: ArrangeViewState
    let interaction: TimelineInteraction
    var onSplit: () -> Void = {}
    var onActivate: () -> Void = {}

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Read observable state here (not inside the Canvas closure) so SwiftUI tracks it.
        let renderer = TimelineRenderer(
            project: store.project,
            geometry: TimelineGeometry(scale: ui.scale, lanes: ui.lanes(for: store.project)),
            origin: CGPoint(x: ui.scrollX, y: ui.scrollY),
            selection: store.selection,
            preview: interaction.preview,
            palette: ThemePalette(scheme),
            waveforms: ui.waveforms.peaks,
            expandedTakes: ui.expandedTakeRegionIDs,
            automationSelection: ui.automationSelection)

        Canvas(opaque: true) { ctx, size in
            var c = ctx
            renderer.draw(in: &c, size: size)
        }
        .contentShape(Rectangle())
        .gesture(dragGesture)
        .contextMenu { contextMenu }
        .task(id: WaveformCache.audioFiles(in: store.project)) {
            ui.waveforms.request(WaveformCache.audioFiles(in: store.project), from: engine)
        }
        .accessibilityElement()
        .accessibilityLabel("타임라인")
        .accessibilityValue("트랙 \(store.project.tracks.count)개, 선택한 리전 \(store.selection.regionIDs.count)개")
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                onActivate()
                interaction.changed(start: content(v.startLocation), current: content(v.location), store: store, ui: ui)
            }
            .onEnded { v in
                interaction.ended(start: content(v.startLocation), current: content(v.location), store: store, ui: ui)
            }
    }

    private func content(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x + ui.scrollX, y: p.y + ui.scrollY)
    }

    @ViewBuilder private var contextMenu: some View {
        let ids = store.selection.regionIDs
        let session = SoriSession(store: store, engine: engine, ui: ui)
        if let sel = ui.automationSelection {
            ArrangeAutomationMenuItems(session: session, selection: sel)
            Divider()
        }
        if let region = session.selectedTakeRegion {
            takeMenu(region, session: session)
            Divider()
        }
        Button("잘라내기") { session.cutSelection() }.disabled(ids.isEmpty)
        Button("복사") { session.copySelection() }.disabled(ids.isEmpty)
        Button("재생헤드에 붙여넣기") { session.paste() }.disabled(!session.canPaste)
        Button("복제") { session.duplicateSelection() }.disabled(ids.isEmpty)
        Divider()
        Button("재생헤드에서 자르기") { onSplit() }
        Button("음소거 전환") {
            // Mixed selection → mute all; all muted → unmute all.
            let allMuted = ids.allSatisfy { store.region(id: $0)?.region.isMuted == true }
            store.setRegionMuted(ids: ids, !allMuted)
        }
        .disabled(ids.isEmpty)
        Divider()
        Button("삭제", role: .destructive) { store.deleteRegions(ids: ids) }
            .disabled(ids.isEmpty)
    }

    @ViewBuilder private func takeMenu(_ region: Region, session: SoriSession) -> some View {
        Button(ui.expandedTakeRegionIDs.contains(region.id) ? "테이크 접기" : "테이크 펼치기") {
            session.toggleTakes(regionID: region.id)
        }
        Menu("활성 테이크") {
            ForEach(region.takes) { take in
                Button((region.activeTakeID == take.id ? "✓ " : "") + take.name) {
                    store.setActiveTake(regionID: region.id, takeID: take.id)
                }
            }
        }
        Menu("테이크 삭제") {
            ForEach(region.takes) { take in
                Button(take.name, role: .destructive) { store.removeTake(regionID: region.id, takeID: take.id) }
            }
        }
        Button("컴프 평탄화") { session.flattenTakes(regionID: region.id) }
    }
}

/// Context-menu items for the selected automation point or range (track, bus or master lane).
struct ArrangeAutomationMenuItems: View {
    let session: SoriSession
    let selection: AutomationSelection

    var body: some View {
        let isEmpty = selection.range == nil && selection.pointIndex == nil
        Button(selection.range != nil ? "선택 구간의 오토메이션 지우기" : "선택한 점 삭제") { session.eraseAutomationSelection() }
            .disabled(isEmpty)
        Button("곡선: 직선") { session.setAutomationCurve(.linear) }
            .disabled(isEmpty)
        Button("곡선: 유지 (계단)") { session.setAutomationCurve(.hold) }
            .disabled(isEmpty)
    }
}
