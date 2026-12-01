import DAWCore
import Foundation

/// Bar.beat.tick ⇄ tick conversions for display. Local until core-model's time utilities land.
struct BarBeatTick: Equatable {
    var bar: Int    // 1-based
    var beat: Int   // 1-based
    var tick: Int   // 0-based, within the beat

    static func ticksPerBeat(_ signature: TimeSignature) -> Tick {
        let denominator = max(1, signature.denominator)
        return ticksPerQuarter * 4 / Tick(denominator)
    }

    static func ticksPerBar(_ signature: TimeSignature) -> Tick {
        ticksPerBeat(signature) * Tick(max(1, signature.numerator))
    }

    /// Position on the timeline (bar 1 beat 1 = tick 0).
    init(position: Tick, signature: TimeSignature) {
        let perBeat = Self.ticksPerBeat(signature)
        let perBar = Self.ticksPerBar(signature)
        let t = max(0, position)
        bar = Int(t / perBar) + 1
        beat = Int((t % perBar) / perBeat) + 1
        tick = Int(t % perBeat)
    }

    init(bar: Int, beat: Int, tick: Int) { self.bar = bar; self.beat = beat; self.tick = tick }

    func position(signature: TimeSignature) -> Tick {
        Tick(max(bar - 1, 0)) * Self.ticksPerBar(signature)
            + Tick(max(beat - 1, 0)) * Self.ticksPerBeat(signature)
            + Tick(max(tick, 0))
    }

    /// Positions read "3.2.480"; durations read "2.1.0" (bars.beats.ticks, zero-based).
    var positionString: String { "\(bar).\(beat).\(tick)" }

    static func durationString(_ length: Tick, signature: TimeSignature) -> String {
        let perBeat = ticksPerBeat(signature)
        let perBar = ticksPerBar(signature)
        let l = max(0, length)
        return "\(l / perBar).\((l % perBar) / perBeat).\(l % perBeat)"
    }

    /// Parses "bar.beat.tick" (missing parts default to 1 / 1 / 0). Returns nil on malformed input.
    static func parsePosition(_ text: String, signature: TimeSignature) -> Tick? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard (1...3).contains(parts.count), parts.allSatisfy({ $0 != nil }) else { return nil }
        let values = parts.compactMap { $0 }
        let bar = values[0], beat = values.count > 1 ? values[1] : 1, tick = values.count > 2 ? values[2] : 0
        guard bar >= 1, beat >= 1, beat <= signature.numerator, tick >= 0, Tick(tick) < ticksPerBeat(signature) else {
            return nil
        }
        return BarBeatTick(bar: bar, beat: beat, tick: tick).position(signature: signature)
    }

    /// Parses "bars.beats.ticks" durations. Returns nil on malformed or zero-length input.
    static func parseDuration(_ text: String, signature: TimeSignature) -> Tick? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard (1...3).contains(parts.count), parts.allSatisfy({ $0 != nil }) else { return nil }
        let values = parts.compactMap { $0 }
        guard values.allSatisfy({ $0 >= 0 }) else { return nil }
        let bars = Tick(values[0])
        let beats = Tick(values.count > 1 ? values[1] : 0)
        let ticks = Tick(values.count > 2 ? values[2] : 0)
        let total = bars * ticksPerBar(signature) + beats * ticksPerBeat(signature) + ticks
        return total > 0 ? total : nil
    }
}
