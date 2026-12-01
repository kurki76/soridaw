import DAWCore
import SwiftUI

// Take rows and automation lanes under tracks (see `LaneLayout`).
extension TimelineRenderer {
    func drawSubRows(_ ctx: inout GraphicsContext, size: CGSize, rows: Range<Int>, from: Tick, to: Tick) {
        let lanes = geometry.lanes
        for ti in rows {
            let track = project.tracks[ti]
            for row in lanes.rows(ofTrack: ti) {
                guard let frame = lanes.frame(of: row, track: ti) else { continue }
                let top = frame.y - origin.y
                guard top + frame.height >= 0, top <= size.height else { continue }
                switch row {
                case let .automation(laneID):
                    guard let lane = track.automation.first(where: { $0.id == laneID }) else { continue }
                    drawAutomation(&ctx, lane: lane, track: track, frame: frame, size: size, from: from, to: to)
                case let .take(index):
                    for r in track.regions where expandedTakes.contains(r.id) && r.takes.count > index {
                        guard r.start <= to, r.start + r.length >= from else { continue }
                        drawTake(&ctx, region: r, index: index, colorIndex: track.colorIndex, frame: frame, size: size)
                    }
                }
            }
        }
    }

    // MARK: Automation

    private func drawAutomation(_ ctx: inout GraphicsContext, lane: AutomationLane, track: Track,
                                frame: (y: CGFloat, height: CGFloat), size: CGSize, from: Tick, to: Tick) {
        var points = lane.points
        if case let .automation(id, previewPoints) = preview, id == lane.id { points = previewPoints }
        let painter = AutomationLanePainter(scale: geometry.scale, originX: origin.x, palette: palette)
        painter.draw(&ctx, lane: lane, points: points, top: frame.y - origin.y, height: frame.height,
                     selection: automationSelection, from: from, to: to) {
            AutomationTargets.format($0, target: lane.target, track: track)
        }
    }

    // MARK: Takes

    private func drawTake(_ ctx: inout GraphicsContext, region r: Region, index: Int, colorIndex: Int,
                          frame: (y: CGFloat, height: CGFloat), size: CGSize) {
        let take = r.takes[index]
        let rect = CGRect(x: geometry.scale.x(r.start) - origin.x, y: frame.y - origin.y + 1,
                          width: max(2, geometry.scale.width(r.length)), height: frame.height - 2)
        guard rect.maxX >= 0, rect.minX <= size.width else { return }
        let color = TrackPalette.color(colorIndex, scheme: palette.scheme)
        let shape = Path(roundedRect: rect, cornerRadius: SoriRadius.small)
        ctx.fill(shape, with: .color(color.opacity(0.07)))

        // Spans of this take that play in the comp.
        for seg in TakeRows.segments(of: take.id, in: r) {
            let x = rect.minX + geometry.scale.x(seg.start)
            let span = CGRect(x: x, y: rect.minY, width: max(1, geometry.scale.width(seg.length)), height: rect.height)
            ctx.fill(Path(span), with: .color(color.opacity(0.32)))
            ctx.fill(Path(CGRect(x: span.minX, y: span.minY, width: span.width, height: 2)), with: .color(color))
        }
        if case let .comp(id, takeID, start, end) = preview, id == r.id, takeID == take.id {
            let x0 = geometry.scale.x(start) - origin.x, x1 = geometry.scale.x(end) - origin.x
            let span = CGRect(x: x0, y: rect.minY, width: max(1, x1 - x0), height: rect.height)
            ctx.fill(Path(span), with: .color(palette.accent.opacity(0.3)))
            ctx.stroke(Path(span), with: .color(palette.accent), lineWidth: 1)
        }

        var inner = ctx
        inner.clip(to: shape)
        let visible = rect.intersection(CGRect(origin: .zero, size: size))
        if !visible.isNull, visible.width > 0, rect.width >= Self.minContentWidth {
            let ink = color.opacity(0.75)
            switch take.content {
            case let .midi(notes):
                drawNotes(&inner, notes: notes, regionLength: r.length, body: rect, visible: visible, ink: ink)
            case let .audio(file, offset):
                var shown = r
                shown.content = take.content
                shown.fadeInSeconds = 0; shown.fadeOutSeconds = 0
                let fades = FadeGeometry(region: shown, project: project, scale: geometry.scale)
                if let peaks = waveforms[file] {
                    drawWaveform(&inner, sampler: WaveformSampler(peaks: peaks), offset: offset, fades: fades,
                                 body: rect, visible: visible, ink: ink)
                } else {
                    drawWaveformPlaceholder(&inner, seed: take.id, body: rect, visible: visible, ink: ink)
                }
            }
        }
        if rect.width >= Self.minLabelWidth {
            let active = r.activeTakeID == take.id
            inner.draw(Text(active ? "● \(take.name)" : take.name).font(SoriFont.caption).foregroundColor(palette.text),
                       at: CGPoint(x: max(rect.minX, 0) + 4, y: rect.minY + 8), anchor: .leading)
        }
        ctx.stroke(shape, with: .color(color.opacity(0.6)), lineWidth: 1)
    }
}
