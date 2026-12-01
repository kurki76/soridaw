import CoreGraphics
import DAWCore
import Foundation

// Pure time/geometry helpers for the arrange view. No SwiftUI state here so it stays testable.

public enum MusicalGrid {
    /// Ticks in one beat of the given time signature (a beat is 1/denominator of a whole note).
    public static func beatTicks(_ ts: TimeSignature) -> Tick {
        ticksPerQuarter * 4 / Tick(max(1, ts.denominator))
    }

    /// Ticks in one bar.
    public static func barTicks(_ ts: TimeSignature) -> Tick {
        beatTicks(ts) * Tick(max(1, ts.numerator))
    }
}

/// Bar.beat.tick position (all 1-based except ticks).
public struct MusicalPosition: Equatable, Sendable {
    public var bar: Int
    public var beat: Int
    public var tick: Int

    public init(tick: Tick, timeSignature ts: TimeSignature) {
        let t = max(0, tick)
        let bar = MusicalGrid.barTicks(ts)
        let beat = MusicalGrid.beatTicks(ts)
        self.bar = Int(t / bar) + 1
        self.beat = Int((t % bar) / beat) + 1
        self.tick = Int(t % beat)
    }

    /// Position following the project's time-signature changes (`Project.meterMap`).
    public init(tick: Tick, project: Project) {
        let p = project.position(at: max(0, tick))
        bar = p.bar; beat = p.beat; self.tick = Int(p.tick)
    }

    /// "12.3.480"
    public var formatted: String {
        String(format: "%d.%d.%03d", bar, beat, tick)
    }
}

public enum TimeFormat {
    /// "m:ss.mmm" (hours roll into minutes).
    public static func clock(seconds: Double) -> String {
        let s = max(0, seconds)
        let totalMillis = Int((s * 1000).rounded(.down))
        let minutes = totalMillis / 60_000
        let secs = (totalMillis / 1000) % 60
        let millis = totalMillis % 1000
        return String(format: "%d:%02d.%03d", minutes, secs, millis)
    }

    /// Linear gain → "-6.0 dB" / "-∞ dB".
    public static func decibels(gain: Double) -> String {
        guard gain > 0.000_01 else { return "-∞ dB" }
        return String(format: "%+.1f dB", 20 * log10(gain))
    }
}

/// Snap resolutions offered in the arrange toolbar.
public enum SnapGrid: String, CaseIterable, Identifiable, Sendable {
    case off, bar, beat, eighth, sixteenth, thirtySecond

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .off: "끔"
        case .bar: "마디"
        case .beat: "박"
        case .eighth: "1/8"
        case .sixteenth: "1/16"
        case .thirtySecond: "1/32"
        }
    }

    /// Grid step in ticks, or nil when snapping is off.
    public func step(_ ts: TimeSignature) -> Tick? {
        switch self {
        case .off: nil
        case .bar: MusicalGrid.barTicks(ts)
        case .beat: MusicalGrid.beatTicks(ts)
        case .eighth: ticksPerQuarter / 2
        case .sixteenth: ticksPerQuarter / 4
        case .thirtySecond: ticksPerQuarter / 8
        }
    }

    /// Rounds to the nearest grid line. `bypass` (⌘ held) disables snapping.
    public func snap(_ tick: Tick, _ ts: TimeSignature, bypass: Bool = false) -> Tick {
        guard !bypass, let step = step(ts), step > 0 else { return tick }
        let q = (Double(tick) / Double(step)).rounded()
        return Tick(q) * step
    }

    /// Rounds down to the grid line at or before `tick`.
    public func floor(_ tick: Tick, _ ts: TimeSignature) -> Tick {
        guard let step = step(ts), step > 0 else { return tick }
        let q = (Double(tick) / Double(step)).rounded(.down)
        return Tick(q) * step
    }

    /// Bar-relative snapping that follows time-signature changes: grid lines restart at every bar line
    /// (`MeterMap`), so a 1/4 grid in 7/8 still lands on the next bar. `bypass` (⌘ held) disables it.
    public func snap(_ tick: Tick, _ map: MeterMap, bypass: Bool = false, mode: SnapMode = .nearest) -> Tick {
        guard !bypass else { return tick }
        switch self {
        case .off: return tick
        case .bar: return map.snapToBar(tick, mode: mode)
        case .beat: return map.snapToBeat(tick, mode: mode)
        case .eighth: return map.snap(tick, grid: .eighth, mode: mode)
        case .sixteenth: return map.snap(tick, grid: .sixteenth, mode: mode)
        case .thirtySecond: return map.snap(tick, grid: .thirtySecond, mode: mode)
        }
    }

    /// Snaps a non-negative timeline position for `project` (meter-aware); never returns a negative tick.
    public func snap(_ tick: Tick, in project: Project, bypass: Bool = false, mode: SnapMode = .nearest) -> Tick {
        max(0, snap(max(0, tick), project.meterMap, bypass: bypass, mode: mode))
    }
}

/// Grid lines across a tick range, following `Project.meterMap`. Shared by the ruler and the timeline grid.
public enum GridLines {
    public enum Kind: Equatable, Sendable { case bar, beat, sub }

    public struct Line: Equatable, Sendable {
        public var tick: Tick
        public var kind: Kind
        /// 0-based bar index the line belongs to.
        public var barIndex: Int
    }

    /// Lines between `from` and `to` (inclusive) at least `minSpacing` px apart for `scale`.
    /// Each bar uses its own signature; far out, only every 2ⁿ-th bar line is kept.
    public static func lines(_ map: MeterMap, scale: TimelineScale, from: Tick, to: Tick,
                             minSpacing: CGFloat) -> [Line] {
        guard to >= from else { return [] }
        var out: [Line] = []
        for bar in map.bars(in: max(0, from)..<(to + 1)) {
            let sig = bar.signature
            let barLength = sig.ticksPerBar
            let step = scale.gridStep(sig, minSpacing: minSpacing)
            if step >= barLength {
                let every = max(1, Int(step / max(barLength, 1)))
                if bar.index % every == 0, bar.startTick >= from { out.append(Line(tick: bar.startTick, kind: .bar, barIndex: bar.index)) }
                continue
            }
            let beat = sig.ticksPerBeat
            var t = bar.startTick
            while t < bar.endTick {
                if t >= from, t <= to {
                    let offset = t - bar.startTick
                    let kind: Kind = offset == 0 ? .bar : (offset % beat == 0 ? .beat : .sub)
                    out.append(Line(tick: t, kind: kind, barIndex: bar.index))
                }
                t += step
            }
        }
        return out
    }

    /// Label every n-th bar so numbers are at least `minWidth` px apart (n is a power of two),
    /// measured on the shortest bar of the map.
    public static func labelEvery(_ map: MeterMap, scale: TimelineScale, minWidth: CGFloat = 40) -> Int {
        let shortest = map.segments.map(\.signature.ticksPerBar).min() ?? ticksPerQuarter * 4
        var n = 1
        while scale.width(shortest * Tick(n)) < minWidth, n < 1 << 20 { n *= 2 }
        return n
    }
}

/// Maps ticks ↔ content x-coordinates for a horizontal zoom level.
public struct TimelineScale: Equatable, Sendable {
    public static let minPixelsPerQuarter: Double = 2
    public static let maxPixelsPerQuarter: Double = 480

    public var pixelsPerQuarter: Double

    public init(pixelsPerQuarter: Double) {
        self.pixelsPerQuarter = min(max(pixelsPerQuarter, Self.minPixelsPerQuarter), Self.maxPixelsPerQuarter)
    }

    public var pixelsPerTick: Double { pixelsPerQuarter / Double(ticksPerQuarter) }

    public func x(_ tick: Tick) -> CGFloat { CGFloat(Double(tick) * pixelsPerTick) }

    public func width(_ ticks: Tick) -> CGFloat { CGFloat(Double(ticks) * pixelsPerTick) }

    public func tick(_ x: CGFloat) -> Tick { Tick((Double(x) / pixelsPerTick).rounded()) }

    /// Finest grid step (ticks) whose lines are at least `minSpacing` px apart, among bar/beat/subdivisions,
    /// or multiples of bars when zoomed far out.
    public func gridStep(_ ts: TimeSignature, minSpacing: CGFloat = 10) -> Tick {
        let bar = MusicalGrid.barTicks(ts)
        let candidates: [Tick] = [ticksPerQuarter / 8, ticksPerQuarter / 4, ticksPerQuarter / 2, MusicalGrid.beatTicks(ts), bar]
        for c in candidates where width(c) >= minSpacing { return c }
        var multiple: Tick = 2
        while width(bar * multiple) < minSpacing { multiple *= 2 }
        return bar * multiple
    }
}

/// Vertical layout of track lanes.
public struct LaneLayout: Equatable, Sendable {
    public var trackHeight: CGFloat
    public var trackCount: Int

    public init(trackHeight: CGFloat, trackCount: Int) {
        self.trackHeight = trackHeight; self.trackCount = trackCount
    }

    public var contentHeight: CGFloat { CGFloat(trackCount) * trackHeight }

    /// Track index under a content-space y, or nil outside all lanes.
    public func trackIndex(atY y: CGFloat) -> Int? {
        guard y >= 0, trackHeight > 0 else { return nil }
        let i = Int(y / trackHeight)
        return i < trackCount ? i : nil
    }

    public func y(ofTrack index: Int) -> CGFloat { CGFloat(index) * trackHeight }

    /// Range of track indices intersecting the vertical window [top, top+height).
    public func visibleTracks(top: CGFloat, height: CGFloat) -> Range<Int> {
        guard trackCount > 0, trackHeight > 0 else { return 0..<0 }
        let first = max(0, Int(top / trackHeight))
        let last = min(trackCount, Int(((top + height) / trackHeight).rounded(.up)))
        return first < last ? first..<last : 0..<0
    }
}

public extension Project {
    /// Last tick covered by any region (0 for an empty project).
    var endTick: Tick {
        tracks.lazy.flatMap(\.regions).map { $0.start + $0.length }.max() ?? 0
    }
}
