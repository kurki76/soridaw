import Foundation

// Bar/beat layout of a project with time-signature changes (contract v3 `Project.meterChanges`).
// Bars are counted from 0 internally (`MeterChange.bar`); `BarBeatTick` stays 1-based.

/// Where bars start when the time signature changes along the song.
public struct MeterMap: Hashable, Sendable {
    /// A run of bars sharing one signature, starting at bar `firstBar` (0-based) and tick `startTick`.
    public struct Segment: Hashable, Sendable {
        public var firstBar: Int
        public var startTick: Tick
        public var signature: TimeSignature
    }

    /// One bar line: 0-based index, start tick and the signature of that bar.
    public struct Bar: Hashable, Sendable {
        public var index: Int
        public var startTick: Tick
        public var signature: TimeSignature
        public var endTick: Tick { startTick.saturatingAdding(signature.ticksPerBar) }
    }

    /// Never empty; the first segment starts at bar 0, tick 0.
    public let segments: [Segment]

    /// Builds the map from the initial signature and changes. Changes at bar ≤ 0 replace the initial
    /// signature, invalid signatures are ignored and the last change at a bar wins.
    public init(initial: TimeSignature, changes: [MeterChange] = []) {
        var byBar: [Int: TimeSignature] = [:]
        var first = initial
        for c in changes where c.timeSignature.isValid {
            if c.bar <= 0 { first = c.timeSignature } else { byBar[c.bar] = c.timeSignature }
        }
        var segs = [Segment(firstBar: 0, startTick: 0, signature: first)]
        for bar in byBar.keys.sorted() {
            let prev = segs[segs.count - 1]
            let bars = Tick(bar - prev.firstBar)
            let start = prev.startTick.saturatingAdding(bars.saturatingMultiplied(by: prev.signature.ticksPerBar))
            segs.append(Segment(firstBar: bar, startTick: min(start, maxTimelineTick), signature: byBar[bar]!))
        }
        segments = segs
    }

    /// Segment containing `tick` (ticks before 0 use the first segment).
    func segment(containing tick: Tick) -> Segment {
        segments.last { $0.startTick <= tick } ?? segments[0]
    }

    func segment(forBar index: Int) -> Segment {
        segments.last { $0.firstBar <= index } ?? segments[0]
    }

    /// Signature in effect at `tick`.
    public func signature(at tick: Tick) -> TimeSignature { segment(containing: tick).signature }

    /// Signature of bar `index` (0-based).
    public func signature(ofBar index: Int) -> TimeSignature { segment(forBar: index).signature }

    /// 0-based index of the bar containing `tick` (negative ticks give negative indices).
    public func barIndex(at tick: Tick) -> Int {
        let s = segment(containing: tick)
        return s.firstBar + Int(clamping: floorDiv(tick - s.startTick, s.signature.ticksPerBar))
    }

    /// Start tick of bar `index` (0-based). Saturates instead of overflowing.
    public func startTick(ofBar index: Int) -> Tick {
        let s = segment(forBar: index)
        return s.startTick.saturatingAdding(Tick(index - s.firstBar).saturatingMultiplied(by: s.signature.ticksPerBar))
    }

    /// The bar containing `tick`.
    public func bar(at tick: Tick) -> Bar {
        let i = barIndex(at: tick)
        return Bar(index: i, startTick: startTick(ofBar: i), signature: signature(ofBar: i))
    }

    /// Bars that intersect `range` (for rulers and grids), in order.
    public func bars(in range: Range<Tick>) -> [Bar] {
        guard !range.isEmpty else { return [] }
        var out: [Bar] = []
        var b = bar(at: range.lowerBound)
        while b.startTick < range.upperBound {
            out.append(b)
            let next = b.endTick
            guard next > b.startTick else { break }
            b = Bar(index: b.index + 1, startTick: next, signature: signature(ofBar: b.index + 1))
        }
        return out
    }

    /// Absolute tick → 1-based bar.beat.tick. Input is clamped to ±maxTimelineTick.
    public func position(at rawTick: Tick) -> BarBeatTick {
        let tick = min(max(rawTick, -maxTimelineTick), maxTimelineTick)
        let b = bar(at: tick)
        let inBar = tick - b.startTick
        let beat = inBar / b.signature.ticksPerBeat
        return BarBeatTick(bar: b.index + 1, beat: Int(beat) + 1, tick: inBar - beat * b.signature.ticksPerBeat)
    }

    /// 1-based bar.beat.tick → absolute tick. Beats/ticks beyond the bar carry over arithmetically
    /// using that bar's beat length. Saturates instead of overflowing.
    public func tick(at position: BarBeatTick) -> Tick {
        let index = position.bar.subtractingReportingOverflow(1)
        let barIndex = index.overflow ? Int.min : index.partialValue
        let start = startTick(ofBar: barIndex)
        let beats = Tick(position.beat).saturatingAdding(-1).saturatingMultiplied(by: signature(ofBar: barIndex).ticksPerBeat)
        return start.saturatingAdding(beats).saturatingAdding(position.tick)
    }

    /// Snaps to the nearest / previous / next bar line.
    public func snapToBar(_ tick: Tick, mode: SnapMode = .nearest) -> Tick {
        let b = bar(at: tick)
        return Self.pick(tick, lower: b.startTick, upper: b.endTick, mode: mode)
    }

    /// Snaps to beats of the bar containing `tick` (beat lines restart at every bar line).
    public func snapToBeat(_ tick: Tick, mode: SnapMode = .nearest) -> Tick {
        snap(tick, step: bar(at: tick).signature.ticksPerBeat, mode: mode)
    }

    /// Snaps to `grid` measured from the start of the bar containing `tick`, so grid lines always
    /// fall on bar lines (e.g. a 1/4 grid in 7/8). The next bar line is always a candidate.
    public func snap(_ tick: Tick, grid: Grid, mode: SnapMode = .nearest) -> Tick {
        snap(tick, step: grid.ticks, mode: mode)
    }

    func snap(_ tick: Tick, step: Tick, mode: SnapMode) -> Tick {
        let b = bar(at: tick)
        guard step > 0 else { return tick }
        let lower = b.startTick.saturatingAdding(floorDiv(tick - b.startTick, step).saturatingMultiplied(by: step))
        let upper = min(lower.saturatingAdding(step), b.endTick)
        return Self.pick(tick, lower: lower, upper: upper, mode: mode)
    }

    /// `nearest` rounds halves up (towards the later line), like the global `snap`.
    private static func pick(_ tick: Tick, lower: Tick, upper: Tick, mode: SnapMode) -> Tick {
        switch mode {
        case .floor: return lower
        case .ceiling: return tick == lower ? lower : upper
        case .nearest: return tick - lower >= upper - tick ? upper : lower
        }
    }
}

public extension Project {
    /// Bar layout following `timeSignature` and `meterChanges`.
    var meterMap: MeterMap { MeterMap(initial: timeSignature, changes: meterChanges) }

    /// Time signature in effect at `tick`.
    func timeSignature(at tick: Tick) -> TimeSignature { meterMap.signature(at: tick) }

    /// Seconds between two ticks on the tempo map (negative when `to < from`).
    func seconds(from: Tick, to: Tick) -> Double { seconds(at: to) - seconds(at: from) }

    /// Snaps to the bar-relative `grid` (see `MeterMap.snap(_:grid:mode:)`).
    func snap(_ tick: Tick, grid: Grid, mode: SnapMode = .nearest) -> Tick { meterMap.snap(tick, grid: grid, mode: mode) }
}
