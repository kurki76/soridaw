import AppKit
import DAWCore
import SwiftUI

/// One controller (CC, pitch bend or channel pressure) under the note grid, drawn as held steps.
/// Drag draws a line of events; ⌥-drag erases the dragged span. The edit is previewed locally
/// and committed once on release (`onCommit` receives the full controller list).
struct ControllerLaneView: View {
    let events: [MIDIControlEvent]
    let kind: MIDIControlEvent.Kind
    let layout: PianoRollLayout
    let originX: CGFloat
    let regionLength: Tick
    let color: Color
    let onCommit: ([MIDIControlEvent]) -> Void

    @State private var preview: [MIDIControlEvent]?
    @State private var lastSample: (tick: Tick, value: Double)?
    @State private var eraseStart: Tick?
    @Environment(\.colorScheme) private var scheme

    private static let padding: CGFloat = 4
    private var height: CGFloat { PianoRollLayout.velocityLaneHeight }
    private var usable: CGFloat { height - 2 * Self.padding }

    var body: some View {
        Canvas { ctx, size in
            ctx.translateBy(x: -originX, y: 0)
            draw(ctx, visible: CGRect(x: originX, y: 0, width: size.width, height: size.height))
        }
        .frame(height: height)
        .clipped()
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag($0.location) }
                .onEnded { _ in finish() }
        )
        .onChange(of: kind) { _, _ in reset() }
        .help("끌어서 그리기 · ⌥-끌어서 지우기")
        .accessibilityElement()
        .accessibilityLabel("\(ControllerLane.name(kind)) 레인")
        .accessibilityValue("이벤트 \(ControllerLane.events(events, of: kind).count)개")
        .accessibilityHint("끌어서 값을 그리고, 옵션 키를 누른 채 끌면 지웁니다")
        .accessibilityAction(named: "이 컨트롤러 모두 지우기") {
            onCommit(events.filter { $0.kind != kind })
        }
    }

    private func tick(atX x: CGFloat) -> Tick {
        min(max(layout.tick(atX: x + originX), 0), max(regionLength - 1, 0))
    }

    private func drag(_ location: CGPoint) {
        let base = preview ?? events
        let t = tick(atX: location.x)
        if NSEvent.modifierFlags.contains(.option) || eraseStart != nil {
            let start = eraseStart ?? t
            eraseStart = start
            preview = ControllerLane.erasing(base, kind: kind, in: min(start, t)...max(start, t))
            return
        }
        let value = ControllerLane.value(atY: location.y - Self.padding, height: usable, kind: kind)
        let sample = (tick: t, value: value)
        preview = ControllerLane.painting(base, kind: kind, from: lastSample ?? sample, to: sample)
        lastSample = sample
    }

    private func finish() {
        if let edited = preview, edited != events { onCommit(edited) }
        reset()
    }

    private func reset() {
        preview = nil
        lastSample = nil
        eraseStart = nil
    }

    private func draw(_ ctx: GraphicsContext, visible: CGRect) {
        let palette = ThemePalette(scheme)
        ctx.fill(Path(visible), with: .color(palette.panel))
        let endX = layout.x(regionLength)
        if endX < visible.maxX {
            ctx.fill(Path(CGRect(x: endX, y: 0, width: visible.maxX - endX, height: visible.height)),
                     with: .color(palette.well.opacity(0.5)))
        }
        let rest = kind == .pitchBend ? 0.0 : kind.valueRange.lowerBound
        let restY = Self.padding + ControllerLane.y(forValue: rest, height: usable, kind: kind)
        var guide = Path()
        guide.move(to: CGPoint(x: visible.minX, y: restY))
        guide.addLine(to: CGPoint(x: visible.maxX, y: restY))
        ctx.stroke(guide, with: .color(palette.divider), lineWidth: 1)

        let shown = ControllerLane.events(preview ?? events, of: kind)
        var line = Path()
        for (i, e) in shown.enumerated() {
            let x = layout.x(e.tick)
            let y = Self.padding + ControllerLane.y(forValue: e.value, height: usable, kind: kind)
            let nextX = i + 1 < shown.count ? layout.x(shown[i + 1].tick) : max(endX, x)
            if i == 0 { line.move(to: CGPoint(x: x, y: y)) } else { line.addLine(to: CGPoint(x: x, y: y)) }
            line.addLine(to: CGPoint(x: nextX, y: y))
            guard x >= visible.minX - 4, x <= visible.maxX + 4 else { continue }
            ctx.fill(Path(CGRect(x: x, y: min(y, restY), width: 1, height: abs(restY - y))),
                     with: .color(color.opacity(0.35)))
        }
        ctx.stroke(line, with: .color(color), lineWidth: 1.5)
        if shown.isEmpty {
            ctx.draw(Text("\(ControllerLane.name(kind)) · 끌어서 그리기").font(SoriFont.caption)
                .foregroundColor(palette.secondaryText),
                     at: CGPoint(x: visible.minX + 8, y: visible.midY), anchor: .leading)
        }
        var top = Path()
        top.move(to: CGPoint(x: visible.minX, y: 0.5))
        top.addLine(to: CGPoint(x: visible.maxX, y: 0.5))
        ctx.stroke(top, with: .color(palette.divider), lineWidth: 1)
    }
}

/// Header beside the lower lane: chooses velocity or a controller.
struct PianoRollLaneMenu: View {
    @Binding var lane: PianoRollLane
    let usedKinds: [MIDIControlEvent.Kind]

    var body: some View {
        Menu {
            item(.velocity, title: "세기 (벨로시티)")
            Divider()
            ForEach(ControllerLane.presets, id: \.self) { kind in
                item(.controller(kind), title: ControllerLane.name(kind))
            }
            let extras = usedKinds.filter { !ControllerLane.presets.contains($0) }
            if !extras.isEmpty {
                Divider()
                ForEach(extras, id: \.self) { kind in
                    item(.controller(kind), title: ControllerLane.name(kind))
                }
            }
            Menu("다른 CC") {
                ForEach(0..<4, id: \.self) { block in
                    Menu("CC \(block * 32)–\(block * 32 + 31)") {
                        ForEach(block * 32..<block * 32 + 32, id: \.self) { n in
                            item(.controller(.controlChange(UInt8(n))), title: ControllerLane.name(.controlChange(UInt8(n))))
                        }
                    }
                }
            }
        } label: {
            Text(ControllerLane.shortName(lane))
                .font(SoriFont.caption)
                .foregroundStyle(SoriColor.secondaryText)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("아래 레인: 세기 또는 컨트롤러")
        .accessibilityLabel("아래 레인 종류")
        .accessibilityValue(lane == .velocity ? "세기" : ControllerLane.shortName(lane))
    }

    private func item(_ value: PianoRollLane, title: String) -> some View {
        let used: Bool = {
            if case let .controller(k) = value { return usedKinds.contains(k) }
            return false
        }()
        return Button {
            lane = value
        } label: {
            if lane == value {
                Label(title, systemImage: "checkmark")
            } else if used {
                Label(title, systemImage: "circle.fill")
            } else {
                Text(title)
            }
        }
    }
}
