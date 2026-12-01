import DAWCore
import SwiftUI

/// Canvas drawing for the note grid. All coordinates are content coordinates; callers
/// translate the context so only the visible rect is drawn (canvases are viewport-sized).
enum PianoRollDrawing {
    static func drawBackground(_ ctx: GraphicsContext, palette: ThemePalette, layout: PianoRollLayout, visible: CGRect) {
        ctx.fill(Path(visible), with: .color(palette.background))
        let rows = layout.pitches(inY: visible.minY, visible.maxY)
        for pitch in rows where PianoRollLayout.isBlackKey(pitch) {
            let r = CGRect(x: visible.minX, y: layout.y(pitch: pitch), width: visible.width, height: layout.keyHeight)
            ctx.fill(Path(r), with: .color(palette.blackKeyRow))
        }
        for pitch in rows where pitch % 12 == 0 || pitch % 12 == 5 {
            // Line under C and F rows marks octave / half-octave boundaries.
            let y = layout.y(pitch: pitch) + layout.keyHeight
            var line = Path()
            line.move(to: CGPoint(x: visible.minX, y: y))
            line.addLine(to: CGPoint(x: visible.maxX, y: y))
            ctx.stroke(line, with: .color(palette.divider.opacity(pitch % 12 == 0 ? 1 : 0.5)), lineWidth: 1)
        }
    }

    static func drawTimeGrid(_ ctx: GraphicsContext, palette: ThemePalette, layout: PianoRollLayout, visible: CGRect,
                             signature: TimeSignature, grid: Tick?) {
        let perBeat = BarBeatTick.ticksPerBeat(signature)
        let perBar = BarBeatTick.ticksPerBar(signature)
        // Pick the finest step that is still ≥ 6 px apart.
        var step = grid ?? perBeat
        while layout.x(step) < 6 { step *= 2 }
        let first = NoteEditing.snapDown(max(0, layout.tick(atX: visible.minX)), grid: step)
        let last = layout.tick(atX: visible.maxX)
        var t = first
        while t <= last {
            let x = layout.x(t).rounded() + 0.5
            let color: Color
            if t % perBar == 0 { color = palette.secondaryText.opacity(0.45) }
            else if t % perBeat == 0 { color = palette.divider }
            else { color = palette.divider.opacity(0.45) }
            var line = Path()
            line.move(to: CGPoint(x: x, y: visible.minY))
            line.addLine(to: CGPoint(x: x, y: visible.maxY))
            ctx.stroke(line, with: .color(color), lineWidth: 1)
            t += step
        }
    }

    /// Dims everything after the region end (notes there are still editable but not played).
    static func drawRegionEnd(_ ctx: GraphicsContext, palette: ThemePalette, layout: PianoRollLayout, visible: CGRect, regionLength: Tick) {
        let endX = layout.x(regionLength)
        guard endX < visible.maxX else { return }
        let r = CGRect(x: max(endX, visible.minX), y: visible.minY, width: visible.maxX - max(endX, visible.minX),
                       height: visible.height)
        ctx.fill(Path(r), with: .color(palette.outsideRegion))
        var edge = Path()
        edge.move(to: CGPoint(x: endX, y: visible.minY))
        edge.addLine(to: CGPoint(x: endX, y: visible.maxY))
        ctx.stroke(edge, with: .color(palette.secondaryText), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
    }

    static func drawNotes(_ ctx: GraphicsContext, palette: ThemePalette, notes: [MIDINote], selection: Set<UUID>,
                          layout: PianoRollLayout, visible: CGRect, color: Color) {
        for note in notes {
            let rect = layout.rect(for: note).insetBy(dx: 0, dy: 1)
            guard rect.intersects(visible) else { continue }
            let isSelected = selection.contains(note.id)
            let path = Path(roundedRect: rect, cornerRadius: 2)
            // Velocity shows as fill strength; selection as amber outline (not colour alone: also thicker).
            let strength = 0.35 + 0.55 * Double(note.velocity) / 127
            ctx.fill(path, with: .color(color.opacity(strength)))
            ctx.stroke(path, with: .color(isSelected ? palette.accent : color),
                       lineWidth: isSelected ? 2 : 1)
            if rect.width > 34, layout.keyHeight >= 12 {
                let label = Text(PianoRollLayout.noteName(Int(note.pitch)))
                    .font(.system(size: 9)).foregroundColor(palette.text.opacity(0.85))
                ctx.draw(label, at: CGPoint(x: rect.minX + 3, y: rect.midY), anchor: .leading)
            }
        }
    }

    static func drawMarquee(_ ctx: GraphicsContext, palette: ThemePalette, from a: CGPoint, to b: CGPoint) {
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        ctx.fill(Path(r), with: .color(palette.accent.opacity(0.12)))
        ctx.stroke(Path(r), with: .color(palette.accent.opacity(0.8)), lineWidth: 1)
    }
}
