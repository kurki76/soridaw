import AppKit
import DAWCore
import SwiftUI

/// Collapsible "버스·마스터" section under the tracks: automation lanes of the master and every bus,
/// edited exactly like track lanes (click adds a point, drag moves it, double-click deletes, drag on
/// empty lane selects a range, Delete/right-click erase, right-click sets the curve).
/// Lanes share the timeline's horizontal scroll and zoom; the section scrolls on its own past three lanes.
struct ArrangeBusAutomationSection: View {
    let store: ProjectStore
    let engine: any AudioEngineControlling
    let ui: ArrangeViewState
    var onActivate: () -> Void = {}

    @State private var interaction = ArrangeBusLaneInteraction()

    private var session: SoriSession { SoriSession(store: store, engine: engine, ui: ui) }

    var body: some View {
        let rows = ArrangeBusLanes.rows(in: store.project)
        VStack(spacing: 0) {
            titleBar(count: rows.count)
            if ui.isBusAutomationExpanded {
                if rows.isEmpty {
                    emptyHint
                } else {
                    ScrollView(.vertical) {
                        VStack(spacing: 0) {
                            ForEach(rows) { row in laneRow(row) }
                        }
                    }
                    .frame(height: ArrangeBusLanes.lanesHeight(rowCount: rows.count, isExpanded: true))
                }
            }
        }
        .background(SoriColor.panel)
        .soriHairline(.top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("버스·마스터 오토메이션")
    }

    // MARK: Title bar

    private func titleBar(count: Int) -> some View {
        HStack(spacing: SoriSpacing.xs) {
            Button {
                ui.isBusAutomationExpanded.toggle()
                if !ui.isBusAutomationExpanded, ui.automationSelection?.trackID == nil { ui.automationSelection = nil }
            } label: {
                HStack(spacing: SoriSpacing.xs) {
                    Image(systemName: ui.isBusAutomationExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                    Image(systemName: "chart.xyaxis.line").font(.system(size: 9))
                    Text("버스·마스터").font(SoriFont.caption)
                    if count > 0 { Text("\(count)").font(SoriFont.captionNumber) }
                }
                .foregroundStyle(ui.isBusAutomationExpanded ? SoriColor.token(.automation) : SoriColor.secondaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("버스·마스터 오토메이션 레인 보기/숨기기")
            .accessibilityLabel("버스·마스터 오토메이션")
            .accessibilityValue(ui.isBusAutomationExpanded ? "펼침" : "접힘")
            Spacer(minLength: 0)
            addMenu
        }
        .padding(.horizontal, SoriSpacing.m)
        .frame(width: SoriLayout.trackHeaderWidth, height: SoriLayout.busSectionHeaderHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var addMenu: some View {
        let project = store.project
        return Menu {
            ownerMenu(.master, project: project)
            if !project.buses.isEmpty { Divider() }
            ForEach(project.buses) { bus in ownerMenu(.bus(bus.id), project: project) }
        } label: {
            Image(systemName: "plus").font(.system(size: 9, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(SoriColor.secondaryText)
        .help("버스·마스터 오토메이션 레인 추가")
        .accessibilityLabel("버스·마스터 오토메이션 레인 추가")
    }

    private func ownerMenu(_ owner: AutomationOwner, project: Project) -> some View {
        let options = AutomationTargets.options(for: owner, project: project)
        let groups = options.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        return Menu(AutomationTargets.ownerName(owner, project: project)) {
            ForEach(groups, id: \.self) { group in
                Section(group) {
                    ForEach(options.filter { $0.group == group }, id: \.self) { option in
                        Button(option.name) { session.showAutomationLane(owner: owner, target: option.target) }
                    }
                }
            }
        }
    }

    private var emptyHint: some View {
        HStack(spacing: 0) {
            Text("＋ 메뉴에서 마스터나 버스의 오토메이션 레인을 추가하세요")
                .font(SoriFont.caption)
                .foregroundStyle(SoriColor.secondaryText)
                .padding(.horizontal, SoriSpacing.m)
            Spacer(minLength: 0)
        }
        .frame(height: ArrangeBusLanes.lanesHeight(rowCount: 0, isExpanded: true))
        .background(SoriColor.token(.subRowFill))
    }

    // MARK: Lanes

    private func laneRow(_ row: ArrangeBusLaneRow) -> some View {
        HStack(spacing: 0) {
            ArrangeBusLaneHeader(session: session, row: row)
                .frame(width: SoriLayout.trackHeaderWidth)
                .soriHairline(.trailing)
            ArrangeBusLaneCanvas(session: session, row: row, interaction: interaction, onActivate: onActivate)
            Color.clear.frame(width: SoriLayout.scrollerThickness)
        }
        .frame(height: SoriLayout.automationLaneHeight)
        .soriHairline(.bottom)
    }
}

/// Header of one bus/master lane: owner · target, on/off and delete.
struct ArrangeBusLaneHeader: View {
    let session: SoriSession
    let row: ArrangeBusLaneRow

    var body: some View {
        let project = session.store.project
        HStack(spacing: SoriSpacing.xs) {
            Rectangle()
                .fill(ArrangeBusLanes.colorIndex(row.owner, in: project).map { TrackPalette.color($0) } ?? SoriColor.accent)
                .opacity(0.6)
                .frame(width: 5)
            if let lane = ArrangeBusLanes.lane(row, in: project) {
                let name = "\(AutomationTargets.ownerName(row.owner, project: project)) · "
                    + AutomationTargets.name(lane.target, owner: row.owner, project: project)
                VStack(alignment: .leading, spacing: SoriSpacing.xxs) {
                    HStack(spacing: SoriSpacing.xs) {
                        Text(name).font(SoriFont.caption).foregroundStyle(SoriColor.text).lineLimit(1)
                        Spacer(minLength: 0)
                        TrackToggle(letter: "A", label: "레인 사용", isOn: lane.isEnabled, onColor: SoriColor.token(.automation)) {
                            session.store.setAutomationLaneEnabled(owner: row.owner, laneID: row.laneID, !lane.isEnabled)
                        }
                        .help("레인 켜기/끄기 (꺼진 레인은 재생에 쓰이지 않음)")
                        Button { session.removeAutomationLane(owner: row.owner, laneID: row.laneID) } label: {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(SoriColor.secondaryText)
                        .help("레인 삭제")
                        .accessibilityLabel("\(name) 레인 삭제")
                    }
                    Text("\(lane.points.count)개 점 · \(lane.isEnabled ? "켬" : "끔")")
                        .font(SoriFont.captionNumber)
                        .foregroundStyle(SoriColor.secondaryText)
                }
                .padding(.leading, SoriSpacing.m)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("오토메이션 레인: \(name)")
            }
        }
        .padding(.trailing, SoriSpacing.m)
        .frame(maxHeight: .infinity)
        .background(SoriColor.token(.subRowFill))
    }
}

/// Curve of one bus/master lane over the timeline's horizontal scroll, with the shared lane gestures.
struct ArrangeBusLaneCanvas: View {
    let session: SoriSession
    let row: ArrangeBusLaneRow
    let interaction: ArrangeBusLaneInteraction
    var onActivate: () -> Void = {}

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let store = session.store, ui = session.ui
        let project = store.project
        let lane = ArrangeBusLanes.lane(row, in: project)
        var points = lane?.points ?? []
        if case let .automation(id, preview) = interaction.preview, id == row.laneID { points = preview }
        let painter = AutomationLanePainter(scale: ui.scale, originX: ui.scrollX, palette: ThemePalette(scheme))
        let selection = ui.automationSelection
        let effects = AutomationTargets.effects(of: row.owner, in: project)
        let map = project.meterMap

        return GeometryReader { geo in
            Canvas(opaque: true) { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(painter.palette.color(.subRowFill)))
                let from = max(0, ui.scale.tick(painter.originX)), to = ui.scale.tick(painter.originX + size.width)
                var bars = Path()
                for line in GridLines.lines(map, scale: painter.scale, from: from, to: to, minSpacing: 12) where line.kind == .bar {
                    bars.addRect(CGRect(x: (painter.scale.x(line.tick) - painter.originX).rounded(), y: 0, width: 1, height: size.height))
                }
                ctx.fill(bars, with: .color(painter.palette.color(.gridBar)))
                guard let lane else { return }
                painter.draw(&ctx, lane: lane, points: points, top: 0, height: size.height,
                             selection: selection, from: from, to: to) {
                    AutomationTargets.format($0, target: lane.target, effects: effects)
                }
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(height: geo.size.height))
        }
        .contextMenu {
            if let sel = ui.automationSelection, sel.laneID == row.laneID {
                ArrangeAutomationMenuItems(session: session, selection: sel)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("오토메이션 레인")
        .accessibilityValue("점 \(points.count)개")
    }

    private func dragGesture(height: CGFloat) -> some Gesture {
        let store = session.store, ui = session.ui
        return DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                onActivate()
                interaction.changed(row, start: content(v.startLocation), current: content(v.location), height: height,
                                    store: store, ui: ui, bypassSnap: NSEvent.modifierFlags.contains(.command))
            }
            .onEnded { v in
                interaction.ended(row, start: content(v.startLocation), height: height, store: store, ui: ui,
                                  bypassSnap: NSEvent.modifierFlags.contains(.command),
                                  now: ProcessInfo.processInfo.systemUptime, doubleClickInterval: NSEvent.doubleClickInterval)
            }
    }

    private func content(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + session.ui.scrollX, y: p.y) }
}
