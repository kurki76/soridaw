import DAWCore
import SwiftUI

/// Bar ruler above the grid. Bar numbers are absolute (timeline) bars; clicking seeks.
struct PianoRollRuler: View {
    let layout: PianoRollLayout
    let originX: CGFloat
    let regionStart: Tick
    let signature: TimeSignature
    let onSeek: (Tick) -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            ctx.translateBy(x: -originX, y: 0)
            let visible = CGRect(x: originX, y: 0, width: size.width, height: size.height)
            draw(ctx, visible: visible)
        }
        .frame(height: PianoRollLayout.rulerHeight)
        .clipped()
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0).onChanged { value in
                onSeek(regionStart + max(0, layout.tick(atX: value.location.x + originX)))
            }
        )
        .accessibilityElement()
        .accessibilityLabel("눈금자")
        .accessibilityHint("클릭하면 재생 위치를 옮깁니다")
    }

    private func draw(_ ctx: GraphicsContext, visible: CGRect) {
        let palette = ThemePalette(scheme)
        ctx.fill(Path(visible), with: .color(palette.panel))
        let perBar = BarBeatTick.ticksPerBar(signature)
        let perBeat = BarBeatTick.ticksPerBeat(signature)
        // Ruler ticks are in timeline time so bar lines line up with the arrange view.
        let firstAbs = NoteEditing.snapDown(regionStart + max(0, layout.tick(atX: visible.minX)), grid: perBeat)
        let lastAbs = regionStart + layout.tick(atX: visible.maxX)
        let barLabelEvery = max(1, Int((60 / max(1, layout.x(perBar))).rounded(.up)))
        var t = firstAbs
        while t <= lastAbs {
            let x = layout.x(t - regionStart).rounded() + 0.5
            let isBar = t % perBar == 0
            var line = Path()
            line.move(to: CGPoint(x: x, y: isBar ? 4 : visible.height - 6))
            line.addLine(to: CGPoint(x: x, y: visible.height))
            ctx.stroke(line, with: .color(isBar ? palette.secondaryText : palette.divider), lineWidth: 1)
            let bar = Int(t / perBar) + 1
            if isBar, (bar - 1) % barLabelEvery == 0 {
                ctx.draw(Text("\(bar)").font(SoriFont.captionNumber).foregroundColor(palette.secondaryText),
                         at: CGPoint(x: x + 3, y: 9), anchor: .leading)
            }
            t += perBeat
        }
        var bottom = Path()
        bottom.move(to: CGPoint(x: visible.minX, y: visible.height - 0.5))
        bottom.addLine(to: CGPoint(x: visible.maxX, y: visible.height - 0.5))
        ctx.stroke(bottom, with: .color(palette.divider), lineWidth: 1)
    }
}
