import AppKit
import DAWCore
import SwiftUI

/// Bar ruler. Click to move the playhead; drag to set (and enable) the cycle range.
struct RulerView: View {
    let store: ProjectStore
    let engine: any AudioEngineControlling
    let ui: ArrangeViewState
    var onActivate: () -> Void = {}

    @State private var draft: ClosedRange<Tick>?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            canvas(transport: engine.transport)
        }
        .contentShape(Rectangle())
        .gesture(gesture)
        .accessibilityElement()
        .accessibilityLabel("눈금자")
        .accessibilityHint("클릭하면 재생헤드를 옮기고, 드래그하면 사이클 구간을 정합니다.")
        .accessibilityValue(MusicalPosition(tick: engine.transport.position, timeSignature: store.project.timeSignature).formatted)
    }

    private func canvas(transport: TransportState) -> some View {
        let palette = ThemePalette(scheme)
        let ts = store.project.timeSignature
        let scale = ui.scale
        let scrollX = ui.scrollX
        let cycle: (ClosedRange<Tick>, Bool)? = draft.map { ($0, true) }
            ?? (transport.cycleEnd > transport.cycleStart ? (transport.cycleStart...transport.cycleEnd, transport.isCycleEnabled) : nil)

        return Canvas(opaque: true) { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(palette.panel))
            let bar = MusicalGrid.barTicks(ts)
            let step = scale.gridStep(ts, minSpacing: 8)
            var labelBars: Tick = 1
            while scale.width(bar * labelBars) < 40 { labelBars *= 2 }

            let first = max(0, scale.tick(scrollX))
            let last = scale.tick(scrollX + size.width)
            var t = (first / step) * step
            var ticks = Path()
            while t <= last {
                let x = (scale.x(t) - scrollX).rounded() + 0.5
                let isBar = t % bar == 0
                let h: CGFloat = isBar ? size.height * 0.5 : size.height * 0.2
                ticks.addRect(CGRect(x: x - 0.5, y: size.height - h, width: 1, height: h))
                if isBar, (t / bar) % labelBars == 0 {
                    ctx.draw(Text("\(t / bar + 1)").font(SoriFont.captionNumber).foregroundColor(palette.secondaryText),
                             at: CGPoint(x: x + 3, y: size.height * 0.55), anchor: .leading)
                }
                t += step
            }
            ctx.fill(ticks, with: .color(palette.color(.gridBar)))

            if let (range, enabled) = cycle {
                let x0 = scale.x(range.lowerBound) - scrollX
                let x1 = scale.x(range.upperBound) - scrollX
                let r = CGRect(x: x0, y: 2, width: max(1, x1 - x0), height: 7)
                ctx.fill(Path(roundedRect: r, cornerRadius: 2),
                         with: .color(enabled ? palette.accent.opacity(0.85) : palette.secondaryText.opacity(0.35)))
            }

            let px = (scale.x(transport.position) - scrollX).rounded()
            if px >= -6, px <= size.width + 6 {
                var head = Path()
                head.move(to: CGPoint(x: px - 5, y: size.height - 8))
                head.addLine(to: CGPoint(x: px + 5, y: size.height - 8))
                head.addLine(to: CGPoint(x: px, y: size.height))
                head.closeSubpath()
                ctx.fill(head, with: .color(transport.isRecording ? palette.record : palette.accent))
            }
            ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(palette.divider))
        }
    }

    private var gesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                onActivate()
                guard abs(v.translation.width) >= 3 else { return }
                draft = cycleRange(v.startLocation.x, v.location.x)
            }
            .onEnded { v in
                let ts = store.project.timeSignature
                if let range = draft {
                    engine.setCycle(enabled: true, start: range.lowerBound, end: range.upperBound)
                } else {
                    let bypass = NSEvent.modifierFlags.contains(.command)
                    engine.seek(to: max(0, ui.snap.snap(ui.scale.tick(v.location.x + ui.scrollX), ts, bypass: bypass)))
                }
                draft = nil
            }
    }

    private func cycleRange(_ a: CGFloat, _ b: CGFloat) -> ClosedRange<Tick>? {
        let ts = store.project.timeSignature
        let bypass = NSEvent.modifierFlags.contains(.command)
        let grid = ui.snap == .off ? SnapGrid.beat : ui.snap
        let t0 = grid.snap(max(0, ui.scale.tick(min(a, b) + ui.scrollX)), ts, bypass: bypass)
        let t1 = grid.snap(max(0, ui.scale.tick(max(a, b) + ui.scrollX)), ts, bypass: bypass)
        return t1 > t0 ? t0...t1 : nil
    }
}
