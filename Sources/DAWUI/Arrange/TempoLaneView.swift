import AppKit
import DAWCore
import SwiftUI

/// Pure geometry and edits for the tempo & meter lane (top row: time signatures, bottom row: tempo).
enum TempoLane {
    struct TempoFlag: Equatable {
        var tick: Tick
        var bpm: Double
        var isInitial: Bool { tick == 0 }
    }

    struct MeterFlag: Equatable {
        /// 0-based bar.
        var bar: Int
        var tick: Tick
        var signature: TimeSignature
        var isInitial: Bool { bar == 0 }
    }

    enum Target: Equatable {
        case tempo(tick: Tick)
        case meter(bar: Int)
    }

    static let leadingReach: CGFloat = 4

    static func tempoFlags(_ p: Project) -> [TempoFlag] {
        [TempoFlag(tick: 0, bpm: p.tempoBPM)] + p.tempoChanges.filter { $0.tick > 0 }.map { TempoFlag(tick: $0.tick, bpm: $0.bpm) }
    }

    static func meterFlags(_ p: Project) -> [MeterFlag] {
        p.meterMap.segments.map { MeterFlag(bar: $0.firstBar, tick: $0.startTick, signature: $0.signature) }
    }

    static func tempoLabel(_ bpm: Double) -> String {
        bpm.rounded() == bpm ? "♩ \(Int(bpm))" : String(format: "♩ %.2f", bpm)
    }

    static func meterLabel(_ s: TimeSignature) -> String { "\(s.numerator)/\(s.denominator)" }

    static func flagWidth(_ label: String) -> CGFloat { CGFloat(label.count) * 6.5 + 10 }

    /// Tempo flag under content-space `x` (later flags win).
    static func hitTempo(x: CGFloat, in p: Project, scale: TimelineScale) -> Tick? {
        tempoFlags(p).last { f in
            let fx = scale.x(f.tick)
            return x >= fx - leadingReach && x <= fx + flagWidth(tempoLabel(f.bpm))
        }?.tick
    }

    static func hitMeter(x: CGFloat, in p: Project, scale: TimelineScale) -> Int? {
        meterFlags(p).last { f in
            let fx = scale.x(f.tick)
            return x >= fx - leadingReach && x <= fx + flagWidth(meterLabel(f.signature))
        }?.bar
    }

    /// Nearest bar line (0-based index) to `tick`.
    static func nearestBar(_ tick: Tick, in p: Project) -> Int {
        let map = p.meterMap
        return map.barIndex(at: map.snapToBar(max(0, tick)))
    }

    /// Meter changes after moving the change at `from` to bar `to` (the initial signature never moves).
    static func movingMeter(in p: Project, from: Int, to: Int) -> [MeterChange]? {
        guard from > 0, to > 0, from != to, let c = p.meterChanges.first(where: { $0.bar == from }) else { return nil }
        return p.meterChanges.filter { $0.bar != from && $0.bar != to } + [MeterChange(bar: to, timeSignature: c.timeSignature)]
    }
}

/// Tempo & meter lane above the ruler. Drag a flag to move it, double-click to edit (on empty space: add one).
struct TempoLaneView: View {
    let store: ProjectStore
    let ui: ArrangeViewState
    var onActivate: () -> Void = {}

    @State private var drag: (target: TempoLane.Target, tick: Tick)?
    @State private var pressed: (target: TempoLane.Target?, isMeterRow: Bool, startX: CGFloat)?
    @State private var lastClick: (target: TempoLane.Target?, time: TimeInterval)?
    @State private var editing: TempoLane.Target?
    @State private var bpmDraft: Double = 120
    @State private var signatureDraft = TimeSignature()
    @State private var hoverX: CGFloat = 0
    @Environment(\.colorScheme) private var scheme

    private static let dragThreshold: CGFloat = 3

    var body: some View {
        canvas
            .contentShape(Rectangle())
            .gesture(gesture)
            .onContinuousHover { phase in if case let .active(p) = phase { hoverX = p.x } }
            .contextMenu { menu }
            .popover(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }),
                     attachmentAnchor: .rect(.rect(editAnchor)), arrowEdge: .bottom) { editor }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("템포·박자 레인")
            .accessibilityValue(accessibilitySummary)
            .accessibilityAction(named: "재생헤드에 템포 변경 추가") { beginAdd(.tempo(tick: 0), atX: hoverX) }
    }

    private var rowHeight: CGFloat { SoriLayout.tempoLaneHeight / 2 }

    private var accessibilitySummary: String {
        let p = store.project
        let tempos = TempoLane.tempoFlags(p).map { "\(TempoLane.tempoLabel($0.bpm)) @\($0.tick)" }
        let meters = TempoLane.meterFlags(p).map { "\(TempoLane.meterLabel($0.signature)) 마디 \($0.bar + 1)" }
        return (tempos + meters).joined(separator: ", ")
    }

    private var canvas: some View {
        let palette = ThemePalette(scheme)
        let p = store.project
        let scale = ui.scale, scrollX = ui.scrollX, drag = drag, rowH = rowHeight
        return Canvas(opaque: true) { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(palette.panel))
            ctx.fill(Path(CGRect(x: 0, y: rowH, width: size.width, height: 1)), with: .color(palette.divider.opacity(0.6)))
            func flag(_ label: String, tick: Tick, row: Int, emphasized: Bool, color: Color) {
                let x = (scale.x(tick) - scrollX).rounded() + 0.5
                let w = TempoLane.flagWidth(label)
                guard x + w >= 0, x - 2 <= size.width else { return }
                let y = CGFloat(row) * rowH
                let rect = CGRect(x: x, y: y + 2, width: w, height: rowH - 4)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color.opacity(emphasized ? 0.4 : 0.16)))
                ctx.fill(Path(CGRect(x: x - 0.5, y: y, width: 1.5, height: rowH)), with: .color(color))
                ctx.draw(Text(label).font(SoriFont.captionNumber).foregroundColor(palette.text),
                         at: CGPoint(x: x + 4, y: y + rowH / 2), anchor: .leading)
            }
            for f in TempoLane.meterFlags(p) {
                let moving = drag?.target == .meter(bar: f.bar)
                let tick = moving ? drag!.tick : f.tick
                flag(TempoLane.meterLabel(f.signature), tick: tick, row: 0, emphasized: moving, color: palette.secondaryText)
            }
            for f in TempoLane.tempoFlags(p) {
                let moving = drag?.target == .tempo(tick: f.tick)
                let tick = moving ? drag!.tick : f.tick
                flag(TempoLane.tempoLabel(f.bpm), tick: tick, row: 1, emphasized: moving, color: palette.positive)
            }
            ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(palette.divider))
        }
    }

    // MARK: Gesture

    private var gesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                onActivate()
                if pressed == nil {
                    let isMeterRow = v.startLocation.y < rowHeight
                    pressed = (hit(x: v.startLocation.x, meterRow: isMeterRow), isMeterRow, v.startLocation.x)
                }
                guard let p = pressed, let target = p.target, abs(v.translation.width) >= Self.dragThreshold || drag != nil else { return }
                let project = store.project
                let raw = ui.scale.tick(v.location.x + ui.scrollX)
                switch target {
                case .tempo(let tick) where tick > 0:
                    let snapped = ui.snap.snap(raw, in: project, bypass: NSEvent.modifierFlags.contains(.command))
                    drag = (target, max(1, snapped))
                case .meter(let bar) where bar > 0:
                    let to = max(1, TempoLane.nearestBar(raw, in: project))
                    drag = (target, project.meterMap.startTick(ofBar: to))
                default:
                    break
                }
            }
            .onEnded { v in
                defer { pressed = nil; drag = nil }
                if let d = drag {
                    commitDrag(d.target, to: d.tick)
                    lastClick = nil
                    return
                }
                click(pressed?.target, atX: v.location.x, meterRow: pressed?.isMeterRow ?? false)
            }
    }

    private func hit(x: CGFloat, meterRow: Bool) -> TempoLane.Target? {
        let cx = x + ui.scrollX
        if meterRow { return TempoLane.hitMeter(x: cx, in: store.project, scale: ui.scale).map { .meter(bar: $0) } }
        return TempoLane.hitTempo(x: cx, in: store.project, scale: ui.scale).map { .tempo(tick: $0) }
    }

    private func commitDrag(_ target: TempoLane.Target, to tick: Tick) {
        switch target {
        case let .tempo(from):
            if tick != from { store.moveTempoChange(at: from, to: tick) }
        case let .meter(from):
            let to = store.project.meterMap.barIndex(at: tick)
            if let changes = TempoLane.movingMeter(in: store.project, from: from, to: to) { store.setMeterChanges(changes) }
        }
    }

    private func click(_ target: TempoLane.Target?, atX x: CGFloat, meterRow: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let isDouble = lastClick.map { $0.target == target && now - $0.time <= NSEvent.doubleClickInterval } ?? false
        lastClick = isDouble ? nil : (target, now)
        guard isDouble else { return }
        if let target { beginEdit(target) } else { beginAdd(meterRow ? .meter(bar: 0) : .tempo(tick: 0), atX: x) }
    }

    // MARK: Add / edit

    /// Adds a tempo change (snapped) or a meter change (nearest bar) under viewport `x`, then edits it.
    private func beginAdd(_ kind: TempoLane.Target, atX x: CGFloat) {
        let p = store.project
        let raw = ui.scale.tick(x + ui.scrollX)
        switch kind {
        case .tempo:
            let tick = ui.snap.snap(raw, in: p)
            store.addTempoChange(at: tick, bpm: p.tempo(at: tick))
            beginEdit(.tempo(tick: tick))
        case .meter:
            let bar = TempoLane.nearestBar(raw, in: p)
            if bar > 0 { store.addMeterChange(atBar: bar, p.meterMap.signature(ofBar: bar)) }
            beginEdit(.meter(bar: bar))
        }
    }

    private func beginEdit(_ target: TempoLane.Target) {
        let p = store.project
        switch target {
        case let .tempo(tick): bpmDraft = p.tempo(at: tick)
        case let .meter(bar): signatureDraft = p.meterMap.signature(ofBar: bar)
        }
        editing = target
    }

    @ViewBuilder private var menu: some View {
        Button("여기에 템포 변경 추가") { beginAdd(.tempo(tick: 0), atX: hoverX) }
        Button("여기에 박자 변경 추가") { beginAdd(.meter(bar: 0), atX: hoverX) }
    }

    @ViewBuilder private var editor: some View {
        switch editing {
        case let .tempo(tick)?: tempoEditor(tick)
        case let .meter(bar)?: meterEditor(bar)
        case nil: EmptyView()
        }
    }

    private func tempoEditor(_ tick: Tick) -> some View {
        VStack(alignment: .leading, spacing: SoriSpacing.m) {
            Text(tick == 0 ? "시작 템포" : "템포 변경 · \(MusicalPosition(tick: tick, project: store.project).formatted)")
                .font(SoriFont.caption).foregroundStyle(SoriColor.secondaryText)
            HStack(spacing: SoriSpacing.s) {
                TextField("BPM", value: $bpmDraft, format: .number.precision(.fractionLength(0...2)))
                    .textFieldStyle(.roundedBorder).frame(width: 80)
                    .onSubmit { applyTempo(tick) }
                    .accessibilityLabel("BPM")
                Stepper("BPM", value: $bpmDraft, in: ProjectStore.tempoRange, step: 1).labelsHidden()
                Text("BPM").font(SoriFont.caption)
            }
            HStack {
                if tick > 0 {
                    Button("삭제", role: .destructive) { store.removeTempoChange(at: tick); editing = nil }
                }
                Spacer()
                Button("적용") { applyTempo(tick) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(SoriSpacing.l)
        .frame(width: 220)
    }

    private func applyTempo(_ tick: Tick) {
        if tick == 0 { store.setTempo(bpmDraft) } else { store.addTempoChange(at: tick, bpm: bpmDraft) }
        editing = nil
    }

    private func meterEditor(_ bar: Int) -> some View {
        VStack(alignment: .leading, spacing: SoriSpacing.m) {
            Text(bar == 0 ? "시작 박자" : "박자 변경 · \(bar + 1)마디").font(SoriFont.caption).foregroundStyle(SoriColor.secondaryText)
            HStack(spacing: SoriSpacing.s) {
                Picker("분자", selection: $signatureDraft.numerator) {
                    ForEach(1...16, id: \.self) { Text("\($0)").tag($0) }
                }
                .labelsHidden().frame(width: 60)
                Text("/")
                Picker("분모", selection: $signatureDraft.denominator) {
                    ForEach([2, 4, 8, 16], id: \.self) { Text("\($0)").tag($0) }
                }
                .labelsHidden().frame(width: 60)
            }
            HStack {
                if bar > 0 {
                    Button("삭제", role: .destructive) { store.removeMeterChange(atBar: bar); editing = nil }
                }
                Spacer()
                Button("적용") {
                    if bar == 0 { store.setTimeSignature(signatureDraft) } else { store.addMeterChange(atBar: bar, signatureDraft) }
                    editing = nil
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(SoriSpacing.l)
        .frame(width: 220)
    }

    private var editAnchor: CGRect {
        let p = store.project
        let tick: Tick
        switch editing {
        case let .tempo(t)?: tick = t
        case let .meter(bar)?: tick = p.meterMap.startTick(ofBar: bar)
        case nil: return .zero
        }
        return CGRect(x: ui.scale.x(tick) - ui.scrollX, y: 0, width: 40, height: SoriLayout.tempoLaneHeight)
    }
}
