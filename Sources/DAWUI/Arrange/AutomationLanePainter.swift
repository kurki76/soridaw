import DAWCore
import SwiftUI

/// Draws one automation lane (curve, fill, points, range selection) into a canvas. Shared by track
/// sub-rows and the bus & master section. `top` is in canvas coordinates; x is content-space minus `originX`.
struct AutomationLanePainter {
    let scale: TimelineScale
    let originX: CGFloat
    let palette: ThemePalette

    func draw(_ ctx: inout GraphicsContext, lane: AutomationLane, points: [AutomationPoint], top: CGFloat, height: CGFloat,
              selection: AutomationSelection?, from: Tick, to: Tick, format: (Double) -> String) {
        let geo = AutomationGeometry(scale: scale, top: top, height: height)
        let selection = selection?.laneID == lane.id ? selection : nil
        let ink = lane.isEnabled ? palette.color(.automation) : palette.secondaryText

        if let range = selection?.range {
            let x0 = scale.x(range.lowerBound) - originX, x1 = scale.x(range.upperBound) - originX
            ctx.fill(Path(CGRect(x: x0, y: top, width: max(1, x1 - x0), height: height - 1)),
                     with: .color(palette.color(.selectionFill, opacity: 0.18)))
        }

        let vertices = AutomationGeometry.vertices(points, from: from, to: to)
        guard let firstVertex = vertices.first, let lastVertex = vertices.last else {
            ctx.draw(Text("클릭해서 점 추가").font(SoriFont.caption).foregroundColor(palette.secondaryText),
                     at: CGPoint(x: 8, y: top + height / 2), anchor: .leading)
            return
        }
        var line = Path()
        for (i, v) in vertices.enumerated() {
            let p = CGPoint(x: scale.x(v.tick) - originX, y: geo.y(v.value))
            if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
        }
        var area = line
        let bottom = top + height - 1
        area.addLine(to: CGPoint(x: scale.x(lastVertex.tick) - originX, y: bottom))
        area.addLine(to: CGPoint(x: scale.x(firstVertex.tick) - originX, y: bottom))
        area.closeSubpath()
        ctx.fill(area, with: .color(ink.opacity(0.12)))
        ctx.stroke(line, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, dash: lane.isEnabled ? [] : [4, 3]))

        let s = AutomationGeometry.pointSize
        let margin = scale.tick(s)
        for (i, p) in points.enumerated() where p.tick >= from - margin && p.tick <= to + margin {
            let c = CGPoint(x: scale.x(p.tick) - originX, y: geo.y(p.value))
            let rect = CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s)
            // Hold points are squares, linear points circles — the shape carries the curve, not only colour.
            let shape = p.curve == .hold ? Path(rect) : Path(ellipseIn: rect)
            let isSelected = selection?.pointIndex == i
            ctx.fill(shape, with: .color(isSelected ? palette.accent : palette.panel))
            ctx.stroke(shape, with: .color(isSelected ? palette.accent : ink), lineWidth: 1.2)
            if isSelected {
                ctx.draw(Text(format(p.value)).font(SoriFont.captionNumber).foregroundColor(palette.text),
                         at: CGPoint(x: c.x + 6, y: max(top + 7, c.y - 8)), anchor: .leading)
            }
        }
    }
}
