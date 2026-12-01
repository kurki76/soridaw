import CoreGraphics
import DAWCore
import Foundation

/// Selected automation in the arrange area: one point, or a time range on one lane of a track, bus or the master.
public struct AutomationSelection: Equatable, Sendable {
    public var owner: AutomationOwner
    public var laneID: UUID
    /// Index into the lane's (sorted) points.
    public var pointIndex: Int?
    /// Time range to erase.
    public var range: ClosedRange<Tick>?

    public init(owner: AutomationOwner, laneID: UUID, pointIndex: Int? = nil, range: ClosedRange<Tick>? = nil) {
        self.owner = owner; self.laneID = laneID; self.pointIndex = pointIndex; self.range = range
    }

    public init(trackID: UUID, laneID: UUID, pointIndex: Int? = nil, range: ClosedRange<Tick>? = nil) {
        self.init(owner: .track(trackID), laneID: laneID, pointIndex: pointIndex, range: range)
    }

    /// The owning track, when the lane belongs to a track.
    public var trackID: UUID? {
        if case let .track(id) = owner { return id }
        return nil
    }
}

/// Automation targets an owner (track, bus, master) offers, and how their values read.
enum AutomationTargets {
    struct Option: Hashable {
        var target: AutomationTarget
        var name: String
        /// Menu group ("믹서", "센드", or the effect slot name).
        var group: String
    }

    /// Volume, pan, mute, each send, and every parameter of every effect slot of `track`.
    static func options(for track: Track, project: Project) -> [Option] {
        options(for: .track(track.id), project: project)
    }

    /// Targets of any owner: tracks get mixer, sends and effects; buses mixer and effects; the master volume only.
    static func options(for owner: AutomationOwner, project: Project) -> [Option] {
        let volume = Option(target: .volume, name: "볼륨", group: "믹서")
        if case .master = owner { return [volume] }
        var out: [Option] = [
            volume,
            Option(target: .pan, name: "팬", group: "믹서"),
            Option(target: .mute, name: "뮤트", group: "믹서"),
        ]
        if case let .track(id) = owner, let track = project.tracks.first(where: { $0.id == id }) {
            for send in track.sends {
                out.append(Option(target: .sendLevel(send.id), name: "센드 → \(busName(send.busID, project))", group: "센드"))
            }
        }
        for (i, slot) in effects(of: owner, in: project).enumerated() {
            let slotName = "\(i + 1). \(slot.kind.displayName)"
            for spec in EffectParameterSpec.specs(for: slot.kind) {
                out.append(Option(target: .effect(slot.id, spec.key), name: spec.label, group: slotName))
            }
        }
        return out
    }

    static func name(_ target: AutomationTarget, track: Track, project: Project) -> String {
        name(target, owner: .track(track.id), project: project, sends: track.sends, effects: track.effects)
    }

    static func name(_ target: AutomationTarget, owner: AutomationOwner, project: Project) -> String {
        let sends = trackOf(owner, project)?.sends ?? []
        return name(target, owner: owner, project: project, sends: sends, effects: effects(of: owner, in: project))
    }

    private static func name(_ target: AutomationTarget, owner: AutomationOwner, project: Project,
                             sends: [Send], effects: [EffectSlot]) -> String {
        switch target {
        case .volume: return "볼륨"
        case .pan: return "팬"
        case .mute: return "뮤트"
        case let .sendLevel(id):
            let bus = sends.first { $0.id == id }.map { busName($0.busID, project) } ?? "?"
            return "센드 → \(bus)"
        case let .effect(slotID, key):
            guard let slot = effects.first(where: { $0.id == slotID }) else { return key }
            let label = EffectParameterSpec.specs(for: slot.kind).first { $0.key == key }?.label ?? key
            return "\(slot.kind.displayName) · \(label)"
        }
    }

    /// Human-readable value (0...1 normalised, contract v3 mapping).
    static func format(_ value: Double, target: AutomationTarget, track: Track) -> String {
        format(value, target: target, effects: track.effects)
    }

    static func format(_ value: Double, target: AutomationTarget, effects: [EffectSlot]) -> String {
        switch target {
        case .volume, .sendLevel: return TimeFormat.decibels(gain: value * 2)
        case .pan:
            let pan = Int(((value * 2 - 1) * 100).rounded())
            return pan == 0 ? "C" : (pan < 0 ? "L\(-pan)" : "R\(pan)")
        case .mute: return value >= 0.5 ? "뮤트" : "켬"
        case let .effect(slotID, key):
            guard let slot = effects.first(where: { $0.id == slotID }),
                  let spec = EffectParameterSpec.specs(for: slot.kind).first(where: { $0.key == key })
            else { return String(format: "%.2f", value) }
            return spec.format(normalized: value)
        }
    }

    /// Lane value of the track's static setting, used for the first point added to an empty lane.
    static func currentValue(_ target: AutomationTarget, track: Track) -> Double {
        switch target {
        case .volume: return min(max(track.volume / 2, 0), 1)
        case .pan: return min(max((track.pan + 1) / 2, 0), 1)
        case .mute: return track.isMuted ? 1 : 0
        case let .sendLevel(id): return min(max((track.sends.first { $0.id == id }?.level ?? 1) / 2, 0), 1)
        case let .effect(slotID, key):
            guard let slot = track.effects.first(where: { $0.id == slotID }) else { return 0.5 }
            return EffectParameterSpec.normalized(slot, key: key)
        }
    }

    /// Display name of an owner: the track or bus name, or "마스터".
    static func ownerName(_ owner: AutomationOwner, project: Project) -> String {
        switch owner {
        case let .track(id): return trackOf(owner, project)?.name ?? id.uuidString
        case let .bus(id): return busName(id, project)
        case .master: return "마스터"
        }
    }

    /// Effect slots of the owner (none for the master).
    static func effects(of owner: AutomationOwner, in project: Project) -> [EffectSlot] {
        switch owner {
        case .track: return trackOf(owner, project)?.effects ?? []
        case let .bus(id): return project.buses.first { $0.id == id }?.effects ?? []
        case .master: return []
        }
    }

    private static func trackOf(_ owner: AutomationOwner, _ project: Project) -> Track? {
        guard case let .track(id) = owner else { return nil }
        return project.tracks.first { $0.id == id }
    }

    private static func busName(_ id: UUID, _ project: Project) -> String {
        project.buses.first { $0.id == id }?.name ?? "?"
    }
}

/// Pure geometry and edits for one automation lane (content-space frame `top`/`height`).
struct AutomationGeometry {
    static let padding: CGFloat = 5
    static let pointHitRadius: CGFloat = 6
    static let pointSize: CGFloat = 6

    var scale: TimelineScale
    var top: CGFloat
    var height: CGFloat

    func y(_ value: Double) -> CGFloat {
        top + Self.padding + CGFloat(1 - min(max(value, 0), 1)) * max(1, height - Self.padding * 2)
    }

    func value(atY y: CGFloat) -> Double {
        let v = 1 - Double((y - top - Self.padding) / max(1, height - Self.padding * 2))
        return min(max(v, 0), 1)
    }

    /// Index of the point within reach of `p` (nearest wins).
    func pointIndex(near p: CGPoint, in points: [AutomationPoint]) -> Int? {
        var best: (Int, CGFloat)?
        for (i, pt) in points.enumerated() {
            let d = hypot(scale.x(pt.tick) - p.x, y(pt.value) - p.y)
            if d <= Self.pointHitRadius, d < (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }

    /// Curve vertices in (tick, value) between `from` and `to`, including `.hold` steps.
    /// Empty when the lane has no points.
    static func vertices(_ points: [AutomationPoint], from: Tick, to: Tick) -> [(tick: Tick, value: Double)] {
        guard let first = points.first, let last = points.last else { return [] }
        let lane = AutomationLane(target: .volume, points: points)
        var out: [(Tick, Double)] = [(from, lane.value(at: from) ?? first.value)]
        var previous: AutomationPoint?
        for p in points {
            defer { previous = p }
            guard p.tick > from else { continue }
            if p.tick >= to {
                break
            }
            if let prev = previous, prev.curve == .hold || p.tick == prev.tick {
                out.append((p.tick, prev.tick < from ? (lane.value(at: from) ?? prev.value) : prev.value))
            }
            out.append((p.tick, p.value))
        }
        let endValue = lane.value(at: to) ?? last.value
        // A hold step that lands exactly at `to` keeps the earlier value up to the edge.
        out.append((to, endValue))
        return out
    }

    /// Moves point `index` by a time/value drag: time stays between its neighbours so the order holds.
    static func moved(_ points: [AutomationPoint], index: Int, toTick tick: Tick, value: Double) -> [AutomationPoint] {
        guard points.indices.contains(index) else { return points }
        var out = points
        let lower = index > 0 ? points[index - 1].tick : 0
        let upper = index < points.count - 1 ? points[index + 1].tick : maxTimelineTick
        out[index].tick = min(max(tick, lower), upper)
        out[index].value = min(max(value, 0), 1)
        return out
    }
}
