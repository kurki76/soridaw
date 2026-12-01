import DAWCore
import Foundation

/// Inspector text for musical time, built on DAWCore's `BarBeatTick` / `TimeSignature` helpers.
/// Positions read "3.2.480" (1-based bar and beat); durations read "2.1.0" (bars.beats.ticks counts).
enum BarBeatText {
    /// Timeline position; negative ticks show as the song start.
    static func position(_ tick: Tick, signature: TimeSignature) -> String {
        signature.position(at: max(0, tick)).description
    }

    static func duration(_ length: Tick, signature: TimeSignature) -> String {
        let perBeat = signature.ticksPerBeat
        let perBar = signature.ticksPerBar
        let l = max(0, length)
        return "\(l / perBar).\((l % perBar) / perBeat).\(l % perBeat)"
    }

    /// Parses "bar.beat.tick" (missing parts default to 1 / 1 / 0). Out-of-range parts are
    /// rejected rather than carried over. Returns nil on malformed input.
    static func parsePosition(_ text: String, signature: TimeSignature) -> Tick? {
        guard let p = BarBeatTick(text), p.bar >= 1, p.beat >= 1, p.beat <= signature.numerator,
              p.tick >= 0, p.tick < signature.ticksPerBeat else { return nil }
        return signature.tick(at: p)
    }

    /// Parses "bars.beats.ticks" durations. Returns nil on malformed or zero-length input.
    static func parseDuration(_ text: String, signature: TimeSignature) -> Tick? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            .map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard (1...3).contains(parts.count), parts.allSatisfy({ $0 != nil }) else { return nil }
        let values = parts.compactMap { $0 }
        guard values.allSatisfy({ $0 >= 0 }) else { return nil }
        let bars = Tick(values[0])
        let beats = Tick(values.count > 1 ? values[1] : 0)
        let ticks = Tick(values.count > 2 ? values[2] : 0)
        let total = bars * signature.ticksPerBar + beats * signature.ticksPerBeat + ticks
        return total > 0 ? total : nil
    }
}
