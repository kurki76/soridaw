import Foundation

// Musical-time helpers: grid values, snapping and bar.beat.tick conversion.
// All positions are in ticks (960 PPQ, see `ticksPerQuarter`).

/// A snap/quantize grid. Straight values from a whole note down to a 1/32 note,
/// each with a triplet variant (two thirds of the straight length).
public enum Grid: String, CaseIterable, Codable, Hashable, Sendable {
    case whole, half, quarter, eighth, sixteenth, thirtySecond
    case wholeTriplet, halfTriplet, quarterTriplet, eighthTriplet, sixteenthTriplet, thirtySecondTriplet

    /// Straight grids, coarsest first.
    public static let straight: [Grid] = [.whole, .half, .quarter, .eighth, .sixteenth, .thirtySecond]
    /// Triplet grids, coarsest first.
    public static let triplets: [Grid] = [.wholeTriplet, .halfTriplet, .quarterTriplet,
                                          .eighthTriplet, .sixteenthTriplet, .thirtySecondTriplet]

    /// Denominator of the note value (1 = whole … 32 = thirty-second).
    public var denominator: Int {
        switch self {
        case .whole, .wholeTriplet: return 1
        case .half, .halfTriplet: return 2
        case .quarter, .quarterTriplet: return 4
        case .eighth, .eighthTriplet: return 8
        case .sixteenth, .sixteenthTriplet: return 16
        case .thirtySecond, .thirtySecondTriplet: return 32
        }
    }

    public var isTriplet: Bool { Grid.triplets.contains(self) }

    /// Length of one grid step in ticks. Every value divides evenly at 960 PPQ.
    public var ticks: Tick {
        let straightTicks = ticksPerQuarter * 4 / Tick(denominator)
        return isTriplet ? straightTicks * 2 / 3 : straightTicks
    }

    /// Short display label such as "1/8" or "1/8T".
    public var label: String { "1/\(denominator)" + (isTriplet ? "T" : "") }
}

/// How `snap` resolves a tick that lies between two grid lines.
public enum SnapMode: Sendable {
    case nearest, floor, ceiling
}

/// Snaps a tick to `grid` (grid lines are multiples of `grid.ticks` from tick 0).
/// `nearest` rounds halves up (towards the later grid line).
public func snap(_ tick: Tick, grid: Grid, mode: SnapMode = .nearest) -> Tick {
    snap(tick, step: grid.ticks, mode: mode)
}

/// Snaps a tick to an arbitrary positive step. A non-positive step returns the tick unchanged.
public func snap(_ tick: Tick, step: Tick, mode: SnapMode = .nearest) -> Tick {
    guard step > 0 else { return tick }
    let lower = floorDiv(tick, step).saturatingMultiplied(by: step)
    switch mode {
    case .floor:
        return lower
    case .ceiling:
        return lower == tick ? tick : lower.saturatingAdding(step)
    case .nearest:
        return tick - lower >= step - (tick - lower) ? lower.saturatingAdding(step) : lower
    }
}

/// Latest position edits may produce (~1.1e12 ticks, far beyond any song). Keeping positions and
/// lengths below this keeps sums such as `start + length` free of overflow.
public let maxTimelineTick: Tick = 1 << 40

/// Clamps a position into 0...maxTimelineTick.
public func clampTimeline(_ tick: Tick) -> Tick { min(max(tick, 0), maxTimelineTick) }

extension Tick {
    func saturatingAdding(_ other: Tick) -> Tick {
        let (r, overflow) = addingReportingOverflow(other)
        return overflow ? (other > 0 ? .max : .min) : r
    }
    func saturatingMultiplied(by other: Tick) -> Tick {
        let (r, overflow) = multipliedReportingOverflow(by: other)
        return overflow ? ((self < 0) != (other < 0) ? .min : .max) : r
    }
}

/// Floor division that also works for negative numerators.
func floorDiv(_ a: Tick, _ b: Tick) -> Tick {
    let q = a / b
    return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
}

// MARK: - Bar.Beat.Tick

/// A 1-based musical position: bar 1, beat 1, tick 0 is the start of the song.
/// `tick` is the offset inside the beat (0 ..< ticksPerBeat).
public struct BarBeatTick: Hashable, Comparable, Sendable, CustomStringConvertible {
    public var bar: Int
    public var beat: Int
    public var tick: Tick

    public init(bar: Int, beat: Int = 1, tick: Tick = 0) {
        self.bar = bar; self.beat = beat; self.tick = tick
    }

    /// "bar.beat.tick", e.g. "3.2.480".
    public var description: String { "\(bar).\(beat).\(tick)" }

    /// Parses "bar", "bar.beat" or "bar.beat.tick". Returns nil for malformed text.
    public init?(_ text: String) {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        guard let bar = Int(parts[0]) else { return nil }
        let beat = parts.count > 1 ? Int(parts[1]) : 1
        let tick = parts.count > 2 ? Tick(parts[2]) : 0
        guard let beat, let tick else { return nil }
        self.init(bar: bar, beat: beat, tick: tick)
    }

    public static func < (lhs: BarBeatTick, rhs: BarBeatTick) -> Bool {
        (lhs.bar, lhs.beat, lhs.tick) < (rhs.bar, rhs.beat, rhs.tick)
    }
}

public extension TimeSignature {
    /// True when both parts are positive and the denominator is a power of two from 1 to 32.
    var isValid: Bool {
        numerator > 0 && numerator <= 64 && [1, 2, 4, 8, 16, 32].contains(denominator)
    }

    /// Ticks in one beat (the denominator's note value). Invalid signatures fall back to 4/4.
    var ticksPerBeat: Tick {
        isValid ? ticksPerQuarter * 4 / Tick(denominator) : ticksPerQuarter
    }

    /// Ticks in one bar. Invalid signatures fall back to 4/4.
    var ticksPerBar: Tick {
        isValid ? ticksPerBeat * Tick(numerator) : ticksPerQuarter * 4
    }

    /// Converts an absolute tick to bar.beat.tick. Negative ticks yield bars below 1.
    /// Input is clamped to ±maxTimelineTick.
    func position(at rawTick: Tick) -> BarBeatTick {
        let tick = min(max(rawTick, -maxTimelineTick), maxTimelineTick)
        let barIndex = floorDiv(tick, ticksPerBar)
        let inBar = tick - barIndex * ticksPerBar
        let beatIndex = inBar / ticksPerBeat
        return BarBeatTick(bar: Int(barIndex) + 1, beat: Int(beatIndex) + 1, tick: inBar - beatIndex * ticksPerBeat)
    }

    /// Converts bar.beat.tick to an absolute tick. Out-of-range beats/ticks carry over
    /// arithmetically (bar 1 beat 5 in 4/4 equals bar 2 beat 1). Saturates instead of overflowing.
    func tick(at position: BarBeatTick) -> Tick {
        let bars = Tick(position.bar).saturatingAdding(-1).saturatingMultiplied(by: ticksPerBar)
        let beats = Tick(position.beat).saturatingAdding(-1).saturatingMultiplied(by: ticksPerBeat)
        return bars.saturatingAdding(beats).saturatingAdding(position.tick)
    }
}

public extension Project {
    /// Beat length of the initial `timeSignature` (use `timeSignature(at:)` after meter changes).
    var ticksPerBeat: Tick { timeSignature.ticksPerBeat }
    /// Bar length of the initial `timeSignature` (use `meterMap` after meter changes).
    var ticksPerBar: Tick { timeSignature.ticksPerBar }
    /// Bar.beat.tick following `meterChanges`.
    func position(at tick: Tick) -> BarBeatTick { meterMap.position(at: tick) }
    /// Absolute tick following `meterChanges`.
    func tick(at position: BarBeatTick) -> Tick { meterMap.tick(at: position) }
}
