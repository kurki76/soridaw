import AVFoundation
import DAWCore

/// An ordered chain of effect units between an input node and `output` (a unity mixer).
/// Shared by track and bus strips. Main thread.
final class EffectChain {
    /// Where the chain ends; the strip fans out from here.
    let output = AVAudioMixerNode()
    /// Effect automation for this chain, run by the strip's gain stages.
    let automation = SnapshotBox<EffectAutomationProgram>(.empty)
    private(set) var units: [EffectUnit] = []
    private unowned let engine: AVAudioEngine
    private let format: AVAudioFormat
    private let input: AVAudioNode

    init(engine: AVAudioEngine, format: AVAudioFormat, input: AVAudioNode) {
        self.engine = engine
        self.format = format
        self.input = input
        engine.attach(output)
    }

    /// Replaces the units (slots added, removed, reordered or changed kind).
    func rebuild(_ slots: [EffectSlot], lanes: LaneSet) {
        engine.disconnectNodeOutput(input)
        for unit in units {
            engine.disconnectNodeOutput(unit.node)
            engine.detach(unit.node)
        }
        units = slots.map(EffectUnit.init(slot:))
        var previous: AVAudioNode = input
        for (unit, slot) in zip(units, slots) {
            unit.apply(slot, automated: lanes.automatedKeys(slot: slot.id))
            engine.attach(unit.node)
            engine.connect(previous, to: unit.node, format: format)
            previous = unit.node
        }
        engine.connect(previous, to: output, fromBus: 0, toBus: 0, format: format)
    }

    /// Applies parameters in place when the structure is unchanged; otherwise rebuilds.
    func update(_ slots: [EffectSlot], lanes: LaneSet) {
        let sameStructure = slots.count == units.count
            && zip(slots, units).allSatisfy { $0.id == $1.slotID && $0.kind == $1.kind }
        guard sameStructure else { return rebuild(slots, lanes: lanes) }
        for (slot, unit) in zip(slots, units) { unit.apply(slot, automated: lanes.automatedKeys(slot: slot.id)) }
    }

    /// Republishes the render-thread effect automation.
    func updateAutomation(lanes: LaneSet, tempo: TempoMap) {
        automation.publish(EffectAutomationProgram.make(units: units, lanes: lanes, tempo: tempo))
    }

    func teardown() {
        for node in units.map(\.node) + [output] {
            engine.disconnectNodeOutput(node)
            engine.detach(node)
        }
        units = []
    }
}

/// A send's gain stage feeding a bus.
final class SendStage {
    let sendID: UUID
    let busID: UUID
    let isPreFader: Bool
    let stage: GainStage

    init(send: Send, transport: SnapshotBox<TransportPlan>, effects: SnapshotBox<EffectAutomationProgram>) {
        sendID = send.id
        busID = send.busID
        isPreFader = send.isPreFader
        stage = GainStage(transport: transport, effects: effects)
    }
}

/// Where a track's output and sends go, after dropping references to missing buses.
struct TrackRouting: Equatable {
    struct Target: Equatable {
        var sendID: UUID
        var busID: UUID
        var isPreFader: Bool
    }

    var outputBusID: UUID?
    var sends: [Target]

    init(track: Track, busIDs: Set<UUID>) {
        outputBusID = track.outputBusID.flatMap { busIDs.contains($0) ? $0 : nil }
        sends = track.sends.filter { busIDs.contains($0.busID) }
            .map { Target(sendID: $0.id, busID: $0.busID, isPreFader: $0.isPreFader) }
    }
}
