import AppKit
import DAWCore
import SwiftUI

/// Pure geometry and gesture math for the marker lane.
enum MarkerLane {
    static let maxLabelWidth: CGFloat = 140
    /// Grab distance left of a marker line.
    static let leadingReach: CGFloat = 4

    /// Approximate flag width for a name (caption font); also the hit width.
    static func flagWidth(_ name: String) -> CGFloat {
        min(maxLabelWidth, CGFloat(name.count) * 6.5 + 12)
    }

    /// Marker under content-space `x` (the later marker wins where flags overlap).
    static func hit(x: CGFloat, markers: [Marker], scale: TimelineScale) -> UUID? {
        markers.last { m in
            let mx = scale.x(m.tick)
            return x >= mx - leadingReach && x <= mx + flagWidth(m.name)
        }?.id
    }

    /// Position after dragging a marker that started at `original` by `dx` pixels.
    static func draggedTick(from original: Tick, dx: CGFloat, scale: TimelineScale, snap: SnapGrid,
                            timeSignature: TimeSignature, bypassSnap: Bool = false) -> Tick {
        max(0, snap.snap(max(0, original + scale.tick(dx)), timeSignature, bypass: bypassSnap))
    }

    /// Meter-aware variant (follows `Project.meterMap`).
    static func draggedTick(from original: Tick, dx: CGFloat, scale: TimelineScale, snap: SnapGrid,
                            project: Project, bypassSnap: Bool = false) -> Tick {
        snap.snap(original + scale.tick(dx), in: project, bypass: bypassSnap)
    }
}

/// Marker lane under the ruler: click selects and moves the playhead, drag moves, double-click renames
/// (double-click on empty space adds a marker there). Right-click for add/rename/delete.
struct MarkerLaneView: View {
    let store: ProjectStore
    let engine: any AudioEngineControlling
    let ui: ArrangeViewState
    var onActivate: () -> Void = {}

    @State private var drag: (id: UUID, tick: Tick)?
    @State private var pressed: (id: UUID?, origin: Tick, startX: CGFloat)?
    @State private var lastClick: (id: UUID?, time: TimeInterval)?
    @State private var renaming: UUID?
    @State private var nameDraft = ""
    @Environment(\.colorScheme) private var scheme

    private static let dragThreshold: CGFloat = 3

    var body: some View {
        let markers = store.sortedMarkers
        canvas(markers)
            .contentShape(Rectangle())
            .gesture(gesture(markers))
            .contextMenu { menu }
            .popover(isPresented: Binding(get: { renaming != nil }, set: { if !$0 { commitRename() } }),
                     attachmentAnchor: .rect(.rect(renameAnchor(markers))), arrowEdge: .bottom) {
                renameField
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("마커")
            .accessibilityValue(markers.isEmpty ? "없음" : markers.map(\.name).joined(separator: ", "))
            .accessibilityAction(named: "재생헤드에 마커 추가") { session.addMarkerAtPlayhead() }
            .accessibilityAction(named: "이전 마커로") { session.goToPreviousMarker() }
            .accessibilityAction(named: "다음 마커로") { session.goToNextMarker() }
    }

    private var session: SoriSession { SoriSession(store: store, engine: engine, ui: ui) }

    private func canvas(_ markers: [Marker]) -> some View {
        let palette = ThemePalette(scheme)
        let scale = ui.scale, scrollX = ui.scrollX, selected = ui.selectedMarkerID, drag = drag
        return Canvas(opaque: true) { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(palette.panel))
            for m in markers {
                let tick = drag?.id == m.id ? drag!.tick : m.tick
                let x = (scale.x(tick) - scrollX).rounded() + 0.5
                let w = MarkerLane.flagWidth(m.name)
                guard x + w >= 0, x - 2 <= size.width else { continue }
                let isSelected = m.id == selected
                let flag = CGRect(x: x, y: 2, width: w, height: size.height - 4)
                ctx.fill(Path(roundedRect: flag, cornerRadius: 2),
                         with: .color(palette.accent.opacity(isSelected ? 0.38 : 0.16)))
                ctx.fill(Path(CGRect(x: x - 0.5, y: 0, width: isSelected ? 2 : 1.5, height: size.height)),
                         with: .color(palette.accent))
                var label = ctx
                label.clip(to: Path(flag))
                label.draw(Text(m.name).font(SoriFont.caption).foregroundColor(palette.text),
                           at: CGPoint(x: x + 5, y: size.height / 2), anchor: .leading)
            }
            ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(palette.divider))
        }
    }

    private func gesture(_ markers: [Marker]) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                onActivate()
                if pressed == nil {
                    let id = MarkerLane.hit(x: v.startLocation.x + ui.scrollX, markers: markers, scale: ui.scale)
                    pressed = (id, id.flatMap { store.marker(id: $0)?.tick } ?? 0, v.startLocation.x)
                    if let id { ui.selectedMarkerID = id }
                }
                guard let p = pressed, let id = p.id, abs(v.translation.width) >= Self.dragThreshold || drag != nil else { return }
                drag = (id, MarkerLane.draggedTick(from: p.origin, dx: v.translation.width, scale: ui.scale, snap: ui.snap,
                                                   project: store.project,
                                                   bypassSnap: NSEvent.modifierFlags.contains(.command)))
            }
            .onEnded { v in
                defer { pressed = nil; drag = nil }
                if let d = drag {
                    if d.tick != store.marker(id: d.id)?.tick { store.moveMarker(id: d.id, to: d.tick) }
                    lastClick = nil
                    return
                }
                click(on: pressed?.id, atX: v.location.x)
            }
    }

    private func click(on id: UUID?, atX x: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        let isDouble = lastClick.map { $0.id == id && now - $0.time <= NSEvent.doubleClickInterval } ?? false
        lastClick = isDouble ? nil : (id, now)
        if let id, let m = store.marker(id: id) {
            if isDouble { beginRename(id) } else { engine.seek(to: m.tick) }
        } else {
            ui.selectedMarkerID = nil
            if isDouble {
                let tick = ui.snap.snap(ui.scale.tick(x + ui.scrollX), in: store.project)
                ui.selectedMarkerID = store.addMarker(name: "", at: tick)
            }
        }
    }

    @ViewBuilder private var menu: some View {
        Button("재생헤드에 마커 추가") { session.addMarkerAtPlayhead() }
        Button("선택한 마커 이름 변경…") { if let id = ui.selectedMarkerID { beginRename(id) } }
            .disabled(ui.selectedMarkerID == nil)
        Button("선택한 마커 삭제", role: .destructive) { session.removeSelectedMarker() }
            .disabled(ui.selectedMarkerID == nil)
    }

    // MARK: Rename

    private func beginRename(_ id: UUID) {
        ui.selectedMarkerID = id
        nameDraft = store.marker(id: id)?.name ?? ""
        renaming = id
    }

    private func commitRename() {
        guard let id = renaming else { return }
        renaming = nil
        store.renameMarker(id: id, to: nameDraft)
    }

    private var renameField: some View {
        TextField("마커 이름", text: $nameDraft)
            .textFieldStyle(.roundedBorder)
            .font(SoriFont.body)
            .frame(width: 180)
            .padding(SoriSpacing.m)
            .onSubmit(commitRename)
            .accessibilityLabel("마커 이름")
    }

    private func renameAnchor(_ markers: [Marker]) -> CGRect {
        guard let id = renaming, let m = markers.first(where: { $0.id == id }) else { return .zero }
        return CGRect(x: ui.scale.x(m.tick) - ui.scrollX, y: 0, width: MarkerLane.flagWidth(m.name),
                      height: SoriLayout.markerLaneHeight)
    }
}
