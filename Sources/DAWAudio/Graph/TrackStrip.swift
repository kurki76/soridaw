import AVFoundation
import DAWCore

/// One track's nodes: source (player or synth) → effects → track mixer (volume, pan, mute).
final class TrackStrip {
    let id: UUID
    let kind: TrackKind
    let source: AVAudioNode
    let synth: SynthCore?
    let scheduler: AudioRegionScheduler?
    let mixer = AVAudioMixerNode()
    let meter = MeterSlot()
    private(set) var effects: [EffectUnit] = []
    /// The track as last applied, used for diffing.
    var track: Track

    private unowned let engine: AVAudioEngine
    private let format: AVAudioFormat

    init(track: Track, engine: AVAudioEngine, format: AVAudioFormat, transport: SnapshotBox<TransportPlan>) {
        id = track.id
        kind = track.kind
        self.track = track
        self.engine = engine
        self.format = format
        switch track.kind {
        case .audio:
            let scheduler = AudioRegionScheduler()
            self.scheduler = scheduler
            synth = nil
            source = scheduler.player
        case .instrument:
            let synth = SynthCore(sampleRate: format.sampleRate, transport: transport, patch: track.synth ?? SynthPatch())
            self.synth = synth
            scheduler = nil
            source = synth.makeSourceNode(format: format)
        }
        engine.attach(source)
        engine.attach(mixer)
        rebuildEffects(track.effects)
    }

    /// Connects the strip's output to `bus` of `destination`.
    func connect(to destination: AVAudioMixerNode, bus: AVAudioNodeBus) {
        engine.connect(mixer, to: destination, fromBus: 0, toBus: bus, format: format)
    }

    /// Replaces the effect chain (used when slots are added, removed, reordered or change kind).
    func rebuildEffects(_ slots: [EffectSlot]) {
        engine.disconnectNodeOutput(source)
        for unit in effects {
            engine.disconnectNodeOutput(unit.node)
            engine.detach(unit.node)
        }
        effects = slots.map(EffectUnit.init(slot:))
        var previous: AVAudioNode = source
        for unit in effects {
            engine.attach(unit.node)
            engine.connect(previous, to: unit.node, format: format)
            previous = unit.node
        }
        engine.connect(previous, to: mixer, format: format)
    }

    /// Applies effect parameters in place when the chain structure is unchanged; otherwise rebuilds.
    func updateEffects(_ slots: [EffectSlot]) {
        let sameStructure = slots.count == effects.count
            && zip(slots, effects).allSatisfy { $0.id == $1.slotID && $0.kind == $1.kind }
        if sameStructure {
            for (slot, unit) in zip(slots, effects) { unit.apply(slot) }
        } else {
            rebuildEffects(slots)
        }
    }

    /// Volume, pan and mute/solo: parameter changes only, glitch free while playing.
    func applyMix(_ track: Track, anySoloed: Bool) {
        let audible = !track.isMuted && (!anySoloed || track.isSoloed)
        let volume = track.volume.isFinite ? min(max(track.volume, 0), 2) : 1
        mixer.outputVolume = audible ? Float(volume) : 0
        mixer.pan = Float(track.pan.isFinite ? min(max(track.pan, -1), 1) : 0)
    }

    func teardown() {
        scheduler?.stop()
        mixer.removeTap(onBus: 0)
        for node in [source, mixer] + effects.map(\.node) {
            engine.disconnectNodeOutput(node)
            engine.detach(node)
        }
        effects = []
    }
}
