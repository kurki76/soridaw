import AVFoundation
import DAWCore

/// One auxiliary bus: input mixer (track outputs and sends) → effects → fader → mixer → master.
final class BusStrip {
    let id: UUID
    let input = AVAudioMixerNode()
    /// Keeps `input` from ever being input-less: a running AVAudioEngine does not start pulling
    /// inputs added later to a mixer that joined the graph without any.
    private let silence: AVAudioSourceNode
    let chain: EffectChain
    let fader: GainStage
    let mixer = AVAudioMixerNode()
    let meter = MeterSlot()
    var bus: Bus

    private unowned let engine: AVAudioEngine
    private let format: AVAudioFormat

    init(bus: Bus, engine: AVAudioEngine, format: AVAudioFormat, transport: SnapshotBox<TransportPlan>) {
        id = bus.id
        self.bus = bus
        self.engine = engine
        self.format = format
        silence = AVAudioSourceNode(format: format) { isSilence, _, frameCount, bufferList in
            for buffer in UnsafeMutableAudioBufferListPointer(bufferList) {
                buffer.mData?.assumingMemoryBound(to: Float.self).update(repeating: 0, count: Int(frameCount))
            }
            isSilence.pointee = true
            return noErr
        }
        engine.attach(input)
        engine.attach(silence)
        engine.connect(silence, to: input, fromBus: 0, toBus: 0, format: format)
        engine.attach(mixer)
        chain = EffectChain(engine: engine, format: format, input: input)
        fader = GainStage(transport: transport, effects: chain.automation)
        engine.attach(fader.node)
        chain.rebuild(bus.effects, lanes: LaneSet(bus.automation))
        engine.connect(chain.output, to: fader.node, fromBus: 0, toBus: 0, format: format)
        engine.connect(fader.node, to: mixer, fromBus: 0, toBus: 0, format: format)
    }

    /// (Re)connects the bus output to the master mixer.
    func connect(to master: AVAudioMixerNode) {
        engine.disconnectNodeOutput(mixer)
        engine.connect(mixer, to: master, fromBus: 0, toBus: master.nextAvailableInputBus, format: format)
    }

    func apply(_ bus: Bus, tempo: TempoMap) {
        let structureChanged = bus.effects.map(\.id) != self.bus.effects.map(\.id)
            || bus.effects.map(\.kind) != self.bus.effects.map(\.kind)
        self.bus = bus
        let lanes = LaneSet(bus.automation)
        if structureChanged { chain.rebuild(bus.effects, lanes: lanes) } else { chain.update(bus.effects, lanes: lanes) }
        chain.updateAutomation(lanes: lanes, tempo: tempo)
        fader.set(GainProgram(gain: bus.volume, pan: bus.pan, isMuted: bus.isMuted,
                              gainLane: lanes.lane(for: .volume), panLane: lanes.lane(for: .pan),
                              muteLane: lanes.lane(for: .mute), tempo: tempo))
    }

    func teardown() {
        mixer.removeTap(onBus: 0)
        chain.teardown()
        for node in [silence, input, fader.node, mixer] as [AVAudioNode] {
            engine.disconnectNodeOutput(node)
            engine.detach(node)
        }
    }
}
