import CoreGraphics
import DAWCore
import Foundation

/// What the lane under the note grid shows: note velocities or one controller.
enum PianoRollLane: Hashable {
    case velocity
    case controller(MIDIControlEvent.Kind)
}

/// Pure helpers for the controller lane: names, value ⇄ y mapping and draw / erase edits.
/// Events are region-relative; edits return new arrays and only touch events of one kind.
enum ControllerLane {
    /// Spacing of painted events (a 1/64 note): smooth enough for sweeps, light on events.
    static let paintStep: Tick = ticksPerQuarter / 16
    static let ccResolution: Double = 127
    static let bendResolution: Double = 8192

    /// Common controllers offered first in the lane menu.
    static let presets: [MIDIControlEvent.Kind] = [
        .controlChange(1), .controlChange(7), .controlChange(10), .controlChange(11), .controlChange(64),
        .pitchBend, .channelPressure,
    ]

    static func name(_ kind: MIDIControlEvent.Kind) -> String {
        switch kind {
        case .pitchBend: return "피치벤드"
        case .channelPressure: return "채널 프레셔"
        case let .controlChange(n):
            switch n {
            case 1: return "CC1 모듈레이션"
            case 7: return "CC7 볼륨"
            case 10: return "CC10 팬"
            case 11: return "CC11 익스프레션"
            case 64: return "CC64 서스테인"
            default: return "CC\(n)"
            }
        }
    }

    /// Short header label ("CC1", "벤드", "프레셔").
    static func shortName(_ lane: PianoRollLane) -> String {
        switch lane {
        case .velocity: return "세기"
        case .controller(.pitchBend): return "벤드"
        case .controller(.channelPressure): return "프레셔"
        case let .controller(.controlChange(n)): return "CC\(n)"
        }
    }

    /// Display value: CC and pressure 0...127, pitch bend -8192...8191.
    static func format(_ value: Double, kind: MIDIControlEvent.Kind) -> String {
        if case .pitchBend = kind {
            let v = Int((min(max(value, -1), 1) * bendResolution).rounded())
            return v > 0 ? "+\(min(v, 8191))" : "\(v)"
        }
        return "\(Int((min(max(value, 0), 1) * ccResolution).rounded()))"
    }

    /// Value at a y position in a lane of `height` (top = range maximum), quantised to MIDI steps.
    static func value(atY y: CGFloat, height: CGFloat, kind: MIDIControlEvent.Kind) -> Double {
        let range = kind.valueRange
        let fraction = Double(1 - min(max(y / max(height, 1), 0), 1))
        return quantized(range.lowerBound + fraction * (range.upperBound - range.lowerBound), kind: kind)
    }

    static func y(forValue value: Double, height: CGFloat, kind: MIDIControlEvent.Kind) -> CGFloat {
        let range = kind.valueRange
        let fraction = (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound)
            / (range.upperBound - range.lowerBound)
        return height * CGFloat(1 - fraction)
    }

    static func quantized(_ value: Double, kind: MIDIControlEvent.Kind) -> Double {
        let range = kind.valueRange
        let steps = kind == .pitchBend ? bendResolution : ccResolution
        return min(max((value * steps).rounded() / steps, range.lowerBound), range.upperBound)
    }

    /// Events of `kind`, sorted by tick.
    static func events(_ events: [MIDIControlEvent], of kind: MIDIControlEvent.Kind) -> [MIDIControlEvent] {
        events.filter { $0.kind == kind }.sorted { $0.tick < $1.tick }
    }

    /// Draws a straight line of `kind` events from one drag sample to the next: events of that
    /// kind in the covered steps are replaced by one event per `step`, values interpolated.
    static func painting(_ events: [MIDIControlEvent], kind: MIDIControlEvent.Kind,
                         from a: (tick: Tick, value: Double), to b: (tick: Tick, value: Double),
                         step: Tick = paintStep) -> [MIDIControlEvent] {
        let step = max(step, 1)
        let (p, q) = a.tick <= b.tick ? (a, b) : (b, a)
        let first = max(0, p.tick) / step * step
        let last = max(0, q.tick) / step * step
        let kept = events.filter { $0.kind != kind || $0.tick < first || $0.tick >= last + step }
        let span = Double(max(q.tick - p.tick, 1))
        let painted = stride(from: first, through: last, by: Int(step)).map { tick -> MIDIControlEvent in
            let t = q.tick == p.tick ? 1 : min(max(Double(tick - p.tick) / span, 0), 1)
            let value = quantized(p.value + (q.value - p.value) * t, kind: kind)
            return MIDIControlEvent(tick: tick, kind: kind, value: value)
        }
        return (kept + painted).sorted { $0.tick < $1.tick }
    }

    /// Removes `kind` events whose tick lies in `range`.
    static func erasing(_ events: [MIDIControlEvent], kind: MIDIControlEvent.Kind,
                        in range: ClosedRange<Tick>) -> [MIDIControlEvent] {
        events.filter { $0.kind != kind || !range.contains($0.tick) }
    }

    /// Controller kinds used in a region, in first-use order (marked in the lane menu; kinds
    /// outside the presets are listed there too).
    static func usedKinds(in events: [MIDIControlEvent]) -> [MIDIControlEvent.Kind] {
        var seen: [MIDIControlEvent.Kind] = []
        for e in events.sorted(by: { $0.tick < $1.tick }) where !seen.contains(e.kind) { seen.append(e.kind) }
        return seen
    }
}
