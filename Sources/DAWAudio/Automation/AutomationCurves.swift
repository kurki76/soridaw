import Foundation
import DAWCore

/// One breakpoint of an automation lane on the timeline (samples).
struct CurvePoint: Equatable {
    var sample: Int64
    var value: Double
    var isHold: Bool
}

/// A lane's slice of a `CurvePoints` table (count 0 = no lane).
struct CurveRange: Equatable {
    var start: Int32 = 0
    var count: Int32 = 0
    var isEmpty: Bool { count == 0 }
}

/// Breakpoints of several automation lanes in one preallocated buffer. A trivial value:
/// the owning program class frees it. Reads are allocation and lock free (render thread).
struct CurvePoints {
    let buffer: UnsafeMutableBufferPointer<CurvePoint>

    /// Value of `range` at a timeline sample. Same rule as `AutomationLane.value(at:)`:
    /// clamp to the first/last point, `hold` keeps the earlier value, otherwise linear.
    @inline(__always)
    func value(_ range: CurveRange, at sample: Int64) -> Double {
        let start = Int(range.start), count = Int(range.count)
        let first = buffer[start], last = buffer[start + count - 1]
        if sample <= first.sample { return first.value }
        if sample >= last.sample { return last.value }
        var low = start, high = start + count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if buffer[mid].sample <= sample { low = mid } else { high = mid - 1 }
        }
        let a = buffer[low], b = buffer[low + 1]
        guard !a.isHold, b.sample > a.sample else { return a.value }
        return a.value + (b.value - a.value) * Double(sample - a.sample) / Double(b.sample - a.sample)
    }

    func deallocate() { buffer.deallocate() }
}

/// Converts lanes into sample-domain breakpoints (main thread).
///
/// Breakpoint values come from `AutomationLane.value(at:)`. Linear segments that span a
/// tempo change get an extra breakpoint at the change, so interpolating in samples matches
/// interpolating in ticks exactly.
struct CurveBuilder {
    private(set) var points: [CurvePoint] = []

    /// Adds `lane` when it is enabled and has points; returns its range (empty otherwise).
    mutating func add(_ lane: AutomationLane?, tempo: TempoMap) -> CurveRange {
        guard let lane, lane.isEnabled, !lane.points.isEmpty else { return CurveRange() }
        let sorted = lane.points.enumerated().sorted { ($0.element.tick, $0.offset) < ($1.element.tick, $1.offset) }.map(\.element)
        let ordered = AutomationLane(id: lane.id, target: lane.target, points: sorted, isEnabled: true)
        let changeTicks = tempo.tempos.dropFirst().map(\.tick)
        let start = points.count
        for (index, point) in sorted.enumerated() {
            points.append(CurvePoint(sample: tempo.samples(at: point.tick), value: point.value, isHold: point.curve == .hold))
            guard point.curve == .linear, index + 1 < sorted.count else { continue }
            let next = sorted[index + 1].tick
            for tick in changeTicks where tick > point.tick && tick < next {
                points.append(CurvePoint(sample: tempo.samples(at: tick), value: ordered.value(at: tick) ?? point.value,
                                         isHold: false))
            }
        }
        return CurveRange(start: Int32(start), count: Int32(points.count - start))
    }

    func build() -> CurvePoints {
        let buffer = UnsafeMutableBufferPointer<CurvePoint>.allocate(capacity: max(points.count, 1))
        _ = buffer.initialize(from: points)
        return CurvePoints(buffer: buffer)
    }
}

/// Lanes of a track or bus that the engine plays, honouring `automationMode` (`.off` ignores
/// every lane) and `isEnabled`. The first enabled lane per target wins.
struct LaneSet {
    let lanes: [AutomationLane]

    init(_ lanes: [AutomationLane], mode: AutomationMode = .read) {
        self.lanes = mode == .off ? [] : lanes.filter { $0.isEnabled && !$0.points.isEmpty }
    }

    func lane(for target: AutomationTarget) -> AutomationLane? { lanes.first { $0.target == target } }

    /// Keys of `slotID` that have a lane.
    func automatedKeys(slot slotID: UUID) -> Set<String> {
        Set(lanes.compactMap { lane in
            if case let .effect(id, key) = lane.target, id == slotID { return key }
            return nil
        })
    }
}
