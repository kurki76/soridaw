import DAWCore
import SwiftUI

/// In-flight edit shown by the canvas before it is committed to the store.
enum DragPreview: Equatable {
    case none
    case move(placements: [UUID: RegionEdits.Placement], copy: Bool)
    case resize(id: UUID, start: Tick, length: Tick)
    case fade(id: UUID, fadeIn: Double, fadeOut: Double)
    case rubberBand(CGRect)
    /// Automation points while a point is dragged.
    case automation(laneID: UUID, points: [AutomationPoint])
    /// Comp span being painted on a take row (absolute ticks).
    case comp(regionID: UUID, takeID: UUID, start: Tick, end: Tick)
}

/// Draws lanes, grid and regions for the visible window only. Cost scales with what is on screen,
/// not with project size, so 64 tracks × 2,000 regions scroll smoothly.
struct TimelineRenderer {
    /// Level-of-detail thresholds (px): below these, labels / content miniatures are skipped.
    static let minLabelWidth: CGFloat = 36
    static let minContentWidth: CGFloat = 10
    let project: Project
    let geometry: TimelineGeometry
    /// Content-space origin of the viewport (scroll offsets).
    let origin: CGPoint
    let selection: Selection
    let preview: DragPreview
    let palette: ThemePalette
    /// Waveform envelopes by audio file name; files missing here draw a placeholder.
    var waveforms: [String: WaveformPeaks] = [:]
    /// Regions whose takes are expanded into rows.
    var expandedTakes: Set<UUID> = []
    var automationSelection: AutomationSelection?

    func draw(in ctx: inout GraphicsContext, size: CGSize) {
        let visibleRows = geometry.lanes.visibleTracks(top: origin.y, height: size.height)
        let firstTick = max(0, geometry.scale.tick(origin.x))
        let lastTick = geometry.scale.tick(origin.x + size.width)

        drawLanes(&ctx, size: size, rows: visibleRows)
        drawGrid(&ctx, size: size, from: firstTick, to: lastTick)
        drawSubRows(&ctx, size: size, rows: visibleRows, from: firstTick, to: lastTick)
        drawRegions(&ctx, size: size, rows: visibleRows, from: firstTick, to: lastTick)
        if case let .rubberBand(rect) = preview {
            let r = rect.offsetBy(dx: -origin.x, dy: -origin.y)
            ctx.fill(Path(r), with: .color(palette.color(.selectionFill, opacity: 0.1)))
            ctx.stroke(Path(r), with: .color(palette.accent.opacity(0.8)), lineWidth: 1)
        }
    }

    // MARK: Lanes & grid

    private func drawLanes(_ ctx: inout GraphicsContext, size: CGSize, rows: Range<Int>) {
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(palette.background))
        let h = geometry.lanes.trackHeight
        for ti in rows {
            let y = geometry.lanes.y(ofTrack: ti) - origin.y
            let lane = CGRect(x: 0, y: y, width: size.width, height: h)
            if ti % 2 == 1 { ctx.fill(Path(lane), with: .color(palette.color(.laneAlternate))) }
            if project.tracks[ti].id == selection.trackID {
                ctx.fill(Path(lane), with: .color(palette.accent.opacity(0.05)))
            }
            ctx.fill(Path(CGRect(x: 0, y: y + h - 1, width: size.width, height: 1)), with: .color(palette.divider))
            var rowTop = y + h
            for row in geometry.lanes.rows(ofTrack: ti) {
                let rect = CGRect(x: 0, y: rowTop, width: size.width, height: row.height)
                ctx.fill(Path(rect), with: .color(palette.color(.subRowFill)))
                ctx.fill(Path(CGRect(x: 0, y: rect.maxY - 1, width: size.width, height: 1)), with: .color(palette.divider))
                rowTop += row.height
            }
        }
    }

    private func drawGrid(_ ctx: inout GraphicsContext, size: CGSize, from: Tick, to: Tick) {
        let laneBottom = min(size.height, geometry.lanes.contentHeight - origin.y)
        guard laneBottom > 0 else { return }

        var bars = Path(), beats = Path(), subs = Path()
        for line in GridLines.lines(project.meterMap, scale: geometry.scale, from: from, to: to, minSpacing: 12) {
            let x = (geometry.scale.x(line.tick) - origin.x).rounded() + 0.5
            let rect = CGRect(x: x - 0.5, y: 0, width: 1, height: laneBottom)
            switch line.kind {
            case .bar: bars.addRect(rect)
            case .beat: beats.addRect(rect)
            case .sub: subs.addRect(rect)
            }
        }
        ctx.fill(subs, with: .color(palette.color(.gridSub)))
        ctx.fill(beats, with: .color(palette.color(.gridBeat)))
        ctx.fill(bars, with: .color(palette.color(.gridBar)))
    }

    // MARK: Regions

    private func drawRegions(_ ctx: inout GraphicsContext, size: CGSize, rows: Range<Int>, from: Tick, to: Tick) {
        var movingPlacements: [UUID: RegionEdits.Placement] = [:]
        var isCopy = false
        if case let .move(p, copy) = preview { movingPlacements = p; isCopy = copy }

        var moving: [(Region, Int, Int)] = []   // region, colour index, destination track
        for ti in project.tracks.indices {
            let track = project.tracks[ti]
            let rowVisible = rows.contains(ti)
            for var r in track.regions {
                if let p = movingPlacements[r.id] {
                    moving.append((r, track.colorIndex, p.trackIndex))
                    if rowVisible { drawRegion(&ctx, r, trackIndex: ti, colorIndex: track.colorIndex, size: size, style: isCopy ? .normal : .ghost) }
                    continue
                }
                guard rowVisible else { continue }
                if case let .resize(id, s, l) = preview, id == r.id { r.start = s; r.length = l }
                if case let .fade(id, fi, fo) = preview, id == r.id { r.fadeInSeconds = fi; r.fadeOutSeconds = fo }
                guard r.start <= to, r.start + r.length >= from else { continue }
                drawRegion(&ctx, r, trackIndex: ti, colorIndex: track.colorIndex, size: size, style: .normal)
            }
        }
        for (var r, color, dest) in moving where rows.contains(dest) {
            if let p = movingPlacements[r.id] { r.start = p.start }
            drawRegion(&ctx, r, trackIndex: dest, colorIndex: color, size: size, style: .dragging)
        }
    }

    private enum RegionStyle { case normal, ghost, dragging }

    private func drawRegion(_ ctx: inout GraphicsContext, _ r: Region, trackIndex: Int, colorIndex: Int,
                            size: CGSize, style: RegionStyle) {
        let rect = geometry.rect(of: r, trackIndex: trackIndex).offsetBy(dx: -origin.x, dy: -origin.y)
        guard rect.maxX >= 0, rect.minX <= size.width, rect.maxY >= 0, rect.minY <= size.height else { return }
        let color = TrackPalette.color(colorIndex, scheme: palette.scheme)
        let selected = selection.regionIDs.contains(r.id) && style != .ghost
        let shape = Path(roundedRect: rect, cornerRadius: SoriRadius.small)

        if style == .ghost {
            ctx.stroke(shape, with: .color(color.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            return
        }

        let baseOpacity = r.isMuted ? 0.08 : TrackPalette.regionFillOpacity
        ctx.fill(shape, with: .color(color.opacity(selected ? baseOpacity + 0.14 : baseOpacity)))

        var inner = ctx
        inner.clip(to: shape)
        let showsHeader = rect.height >= 30
        let headerH = showsHeader ? SoriLayout.regionHeaderHeight : 0
        if showsHeader {
            inner.fill(Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: headerH)),
                       with: .color(color.opacity(r.isMuted ? 0.15 : 0.4)))
        }
        let body = CGRect(x: rect.minX, y: rect.minY + headerH, width: rect.width, height: rect.height - headerH)
        // Only draw content across the on-screen slice of the region.
        let visibleSlice = body.intersection(CGRect(x: 0, y: 0, width: size.width, height: size.height))
        if !visibleSlice.isNull, visibleSlice.width > 0, rect.width >= Self.minContentWidth {
            let ink = color.opacity(r.isMuted ? 0.35 : 0.9)
            switch r.content {
            case let .midi(notes):
                drawNotes(&inner, notes: notes, regionLength: r.length, body: body, visible: visibleSlice, ink: ink)
            case let .audio(file, offset):
                let fades = FadeGeometry(region: r, project: project, scale: geometry.scale)
                if let peaks = waveforms[file] {
                    drawWaveform(&inner, sampler: WaveformSampler(peaks: peaks), offset: offset, fades: fades,
                                 body: body, visible: visibleSlice, ink: ink.opacity(0.8))
                } else {
                    drawWaveformPlaceholder(&inner, seed: r.id, body: body, visible: visibleSlice, ink: ink.opacity(0.7))
                }
                drawFadeCurves(&inner, fades: fades, body: body, ink: ink)
            }
        }
        if showsHeader, rect.width >= Self.minLabelWidth * 3, let badge = TakeRows.badge(r) {
            let marker = expandedTakes.contains(r.id) ? "▾ " : "▸ "
            inner.draw(Text(marker + badge).font(SoriFont.caption).foregroundColor(palette.secondaryText),
                       at: CGPoint(x: min(rect.maxX, size.width) - 4, y: rect.minY + headerH / 2), anchor: .trailing)
        }
        if showsHeader, rect.width >= Self.minLabelWidth {
            let label = r.isMuted ? "\(r.name) (음소거)" : r.name
            let textX = max(rect.minX, 0) + 4
            inner.draw(Text(label).font(SoriFont.caption).foregroundColor(palette.text),
                       at: CGPoint(x: textX, y: rect.minY + headerH / 2), anchor: .leading)
        }

        let border: Color = selected ? palette.accent : color
        let stroke = StrokeStyle(lineWidth: selected ? 1.5 : 1, dash: r.isMuted ? [4, 2] : [])
        ctx.stroke(shape, with: .color(style == .dragging ? border.opacity(0.85) : border), style: stroke)

        if case .audio = r.content, style == .normal, rect.width >= FadeGeometry.minRegionWidthForHandles {
            drawFadeHandles(&ctx, fades: FadeGeometry(region: r, project: project, scale: geometry.scale),
                            rect: rect, emphasized: selected, color: border)
        }
    }

    // MARK: Audio

    /// Min/max columns from the engine's envelope, shaped by the region's fades.
    func drawWaveform(_ ctx: inout GraphicsContext, sampler: WaveformSampler, offset: Double,
                              fades: FadeGeometry, body: CGRect, visible: CGRect, ink: Color) {
        guard body.height > 6 else { return }
        let mid = body.midY
        let amp = body.height / 2 - 2
        let secondsPerPixel = fades.secondsPerPixel
        let column: CGFloat = 1
        var path = Path()
        var x = max(body.minX, (visible.minX).rounded(.down))
        while x < visible.maxX {
            let local = Double(x - body.minX)
            let t0 = local * secondsPerPixel
            if let (mn, mx) = sampler.range(from: offset + t0, to: offset + t0 + secondsPerPixel * Double(column)) {
                let gain = CGFloat(fades.gain(atSeconds: t0))
                let top = mid - CGFloat(min(1, max(-1, mx))) * amp * gain
                let bottom = mid - CGFloat(min(1, max(-1, mn))) * amp * gain
                path.addRect(CGRect(x: x, y: min(top, bottom), width: column, height: max(1, abs(bottom - top))))
            }
            x += column
        }
        ctx.fill(path, with: .color(ink))
    }

    /// Linear fade lines; the faded-away area above each line is shaded.
    private func drawFadeCurves(_ ctx: inout GraphicsContext, fades: FadeGeometry, body: CGRect, ink: Color) {
        let shade = palette.background.opacity(0.45)
        if fades.fadeInWidth > 0.5 {
            let x = body.minX + fades.fadeInWidth
            var area = Path()
            area.move(to: CGPoint(x: body.minX, y: body.minY))
            area.addLine(to: CGPoint(x: x, y: body.minY))
            area.addLine(to: CGPoint(x: body.minX, y: body.maxY))
            area.closeSubpath()
            ctx.fill(area, with: .color(shade))
            var line = Path()
            line.move(to: CGPoint(x: body.minX, y: body.maxY))
            line.addLine(to: CGPoint(x: x, y: body.minY))
            ctx.stroke(line, with: .color(ink), lineWidth: 1)
        }
        if fades.fadeOutWidth > 0.5 {
            let x = body.maxX - fades.fadeOutWidth
            var area = Path()
            area.move(to: CGPoint(x: body.maxX, y: body.minY))
            area.addLine(to: CGPoint(x: x, y: body.minY))
            area.addLine(to: CGPoint(x: body.maxX, y: body.maxY))
            area.closeSubpath()
            ctx.fill(area, with: .color(shade))
            var line = Path()
            line.move(to: CGPoint(x: x, y: body.minY))
            line.addLine(to: CGPoint(x: body.maxX, y: body.maxY))
            ctx.stroke(line, with: .color(ink), lineWidth: 1)
        }
    }

    /// Small squares on the top edge marking where each fade ends; drag them to change the fade.
    private func drawFadeHandles(_ ctx: inout GraphicsContext, fades: FadeGeometry, rect: CGRect,
                                 emphasized: Bool, color: Color) {
        let size = FadeGeometry.handleSize
        for x in [fades.fadeInHandleX(in: rect), fades.fadeOutHandleX(in: rect)] {
            let r = CGRect(x: x - size / 2, y: rect.minY, width: size, height: size)
            let handle = Path(roundedRect: r, cornerRadius: 1.5)
            ctx.fill(handle, with: .color(emphasized ? color : palette.panel))
            ctx.stroke(handle, with: .color(color), lineWidth: 1)
        }
    }

    func drawNotes(_ ctx: inout GraphicsContext, notes: [MIDINote], regionLength: Tick,
                           body: CGRect, visible: CGRect, ink: Color) {
        guard !notes.isEmpty, body.height > 4 else { return }
        var lo = UInt8.max, hi = UInt8.min
        for n in notes { lo = min(lo, n.pitch); hi = max(hi, n.pitch) }
        let span = CGFloat(Int(hi) - Int(lo) + 1)
        let pad: CGFloat = 3
        let usable = body.height - pad * 2
        let noteH = max(1.5, min(5, usable / span))
        var path = Path()
        for n in notes where n.start < regionLength {
            let x = body.minX + geometry.scale.x(n.start)
            let w = max(1.5, geometry.scale.width(min(n.length, regionLength - n.start)))
            guard x + w >= visible.minX, x <= visible.maxX else { continue }
            let rel = span <= 1 ? 0.5 : CGFloat(Int(hi) - Int(n.pitch)) / (span - 1)
            let y = body.minY + pad + rel * (usable - noteH)
            path.addRect(CGRect(x: x, y: y, width: w, height: noteH))
        }
        ctx.fill(path, with: .color(ink))
    }

    /// Placeholder waveform (real peaks need the audio file, which DAWUI must not read).
    /// Deterministic per region so it does not shimmer while scrolling.
    func drawWaveformPlaceholder(_ ctx: inout GraphicsContext, seed: UUID, body: CGRect,
                                         visible: CGRect, ink: Color) {
        guard body.height > 6 else { return }
        let mid = body.midY
        let amp = body.height / 2 - 3
        let step: CGFloat = 3
        let seedBits = seed.lowBits
        var path = Path()
        var i = Int(((visible.minX - body.minX) / step).rounded(.down))
        var x = body.minX + CGFloat(i) * step
        while x <= visible.maxX {
            let a = WaveNoise.amplitude(seed: seedBits, index: i)
            let h = max(1, a * amp)
            path.addRect(CGRect(x: x, y: mid - h, width: 1.5, height: h * 2))
            i += 1
            x += step
        }
        ctx.fill(path, with: .color(ink))
    }
}

enum WaveNoise {
    /// Smooth-ish 0.1...1 envelope: hashed noise shaped by a slow phrase contour.
    static func amplitude(seed: UInt64, index: Int) -> CGFloat {
        let n = Double(hash(seed &+ UInt64(bitPattern: Int64(index))) % 1000) / 1000
        let contour = 0.55 + 0.45 * sin(Double(index) / 23.0 + Double(seed % 97))
        return CGFloat(0.1 + 0.9 * n * contour)
    }

    static func hash(_ x: UInt64) -> UInt64 {   // splitmix64
        var z = x &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension UUID {
    var lowBits: UInt64 {
        let u = uuid
        return [u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15].reduce(0) { $0 << 8 | UInt64($1) }
    }
}
