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
    /// Live input monitoring (audio tracks in the live engine only).
    let monitor: InputMonitor?
    private let monitorNode: AVAudioSourceNode?
    /// Sums the player and the monitor ahead of the effects when monitoring exists.
    private let sourceMixer: AVAudioMixerNode?
    private(set) var effects: [EffectUnit] = []
    /// The track as last applied, used for diffing.
    var track: Track

    private unowned let engine: AVAudioEngine
    private let format: AVAudioFormat

    init(track: Track, engine: AVAudioEngine, format: AVAudioFormat, transport: SnapshotBox<TransportPlan>,
         inputRings: SnapshotBox<InputRing>? = nil) {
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
        if track.kind == .audio, let inputRings {
            let monitor = InputMonitor(rings: inputRings, outputRate: format.sampleRate)
            let node = monitor.makeSourceNode(format: format)
            let sum = AVAudioMixerNode()
            self.monitor = monitor
            monitorNode = node
            sourceMixer = sum
            engine.attach(node)
            engine.attach(sum)
        } else {
            monitor = nil
            monitorNode = nil
            sourceMixer = nil
        }
        engine.attach(source)
        engine.attach(mixer)
        if let sourceMixer, let monitorNode {
            engine.connect(source, to: sourceMixer, fromBus: 0, toBus: 0, format: format)
            engine.connect(monitorNode, to: sourceMixer, fromBus: 0, toBus: 1, format: format)
        }
        rebuildEffects(track.effects)
        applyMonitoring(track)
    }

    /// Connects the strip's output to `bus` of `destination`.
    func connect(to destination: AVAudioMixerNode, bus: AVAudioNodeBus) {
        engine.connect(mixer, to: destination, fromBus: 0, toBus: bus, format: format)
    }

    /// Replaces the effect chain (used when slots are added, removed, reordered or change kind).
    /// The node feeding the effect chain.
    private var chainInput: AVAudioNode { sourceMixer ?? source }

    func rebuildEffects(_ slots: [EffectSlot]) {
        engine.disconnectNodeOutput(chainInput)
        for unit in effects {
            engine.disconnectNodeOutput(unit.node)
            engine.detach(unit.node)
        }
        effects = slots.map(EffectUnit.init(slot:))
        var previous: AVAudioNode = chainInput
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

    /// Monitoring follows record-arm + `isInputMonitored`, with the track's input channels.
    func applyMonitoring(_ track: Track) {
        monitor?.configure(isEnabled: track.isRecordArmed && track.isInputMonitored, input: track.input)
    }

    func teardown() {
        scheduler?.stop()
        mixer.removeTap(onBus: 0)
        monitor?.configure(isEnabled: false, input: TrackInput())
        let extra: [AVAudioNode] = [monitorNode, sourceMixer].compactMap { $0 }
        for node in [source, mixer] + extra + effects.map(\.node) {
            engine.disconnectNodeOutput(node)
            engine.detach(node)
        }
        effects = []
    }
}
