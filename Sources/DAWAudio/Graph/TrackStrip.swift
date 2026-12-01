import AVFoundation
import DAWCore

/// One track's nodes:
///
///     source (player or synth) [+ input monitor] → effects → chain out ─┬→ fader → mixer ─┬→ master or bus
///                                                                       └→ pre-fader sends └→ post-fader sends → buses
///
/// The fader (`GainStage`) applies volume, pan, mute/solo and their automation; `mixer`
/// is a unity node carrying the meter tap and the fan-out.
final class TrackStrip {
    let id: UUID
    let kind: TrackKind
    let source: AVAudioNode
    let synth: SynthCore?
    let scheduler: AudioRegionScheduler?
    let fader: GainStage
    let mixer = AVAudioMixerNode()
    let meter = MeterSlot()
    /// Live input monitoring (audio tracks in the live engine only).
    let monitor: InputMonitor?
    private let monitorNode: AVAudioSourceNode?
    /// Sums the player and the monitor ahead of the effects when monitoring exists.
    private let sourceMixer: AVAudioMixerNode?
    let chain: EffectChain
    private(set) var sendStages: [SendStage] = []
    private(set) var routing: TrackRouting?
    /// The track as last applied, used for diffing.
    var track: Track

    private unowned let engine: AVAudioEngine
    private let format: AVAudioFormat
    private let transport: SnapshotBox<TransportPlan>

    init(track: Track, engine: AVAudioEngine, format: AVAudioFormat, transport: SnapshotBox<TransportPlan>,
         inputRings: SnapshotBox<InputRing>? = nil) {
        id = track.id
        kind = track.kind
        self.track = track
        self.engine = engine
        self.format = format
        self.transport = transport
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
        chain = EffectChain(engine: engine, format: format, input: sourceMixer ?? source)
        fader = GainStage(transport: transport, effects: chain.automation)
        engine.attach(fader.node)
        chain.rebuild(track.effects, lanes: lanes)
        applyMonitoring(track)
    }

    /// Lanes the engine plays for this track (honours `automationMode`).
    var lanes: LaneSet { LaneSet(track.automation, mode: track.automationMode) }

    // MARK: - Routing

    /// Connects the fan-outs: chain → fader + pre-fader sends, mixer → `output` + post-fader sends.
    /// `busInputs` maps bus ids to their input mixers.
    func route(_ routing: TrackRouting, output: AVAudioMixerNode, busInputs: [UUID: AVAudioMixerNode]) {
        engine.disconnectNodeOutput(chain.output)
        engine.disconnectNodeOutput(fader.node)
        engine.disconnectNodeOutput(mixer)
        for node in sendStages.map(\.stage.node) {
            engine.disconnectNodeOutput(node)
            engine.detach(node)
        }
        sendStages = routing.sends.compactMap { target in
            guard busInputs[target.busID] != nil,
                  let send = track.sends.first(where: { $0.id == target.sendID }) else { return nil }
            return SendStage(send: send, transport: transport, effects: chain.automation)
        }
        var preTargets = [AVAudioConnectionPoint(node: fader.node, bus: 0)]
        var postTargets = [AVAudioConnectionPoint(node: output, bus: output.nextAvailableInputBus)]
        for send in sendStages {
            engine.attach(send.stage.node)
            let point = AVAudioConnectionPoint(node: send.stage.node, bus: 0)
            if send.isPreFader { preTargets.append(point) } else { postTargets.append(point) }
        }
        // Reconnect the whole fan-out path: a running engine drops downstream links when a
        // node's inputs are rewired.
        engine.connect(chain.output, to: preTargets, fromBus: 0, format: format)
        engine.connect(fader.node, to: mixer, fromBus: 0, toBus: 0, format: format)
        engine.connect(mixer, to: postTargets, fromBus: 0, format: format)
        for send in sendStages {
            guard let busInput = busInputs[send.busID] else { continue }
            engine.connect(send.stage.node, to: busInput, fromBus: 0, toBus: busInput.nextAvailableInputBus, format: format)
        }
        self.routing = routing
    }

    // MARK: - Parameters

    /// Volume, pan, mute/solo and send levels (with automation). Glitch free while playing.
    func applyMix(_ track: Track, anySoloed: Bool, tempo: TempoMap) {
        let lanes = LaneSet(track.automation, mode: track.automationMode)
        let silenced = anySoloed && !track.isSoloed
        fader.set(GainProgram(gain: track.volume, pan: track.pan, isMuted: track.isMuted, isSilenced: silenced,
                              gainLane: lanes.lane(for: .volume), panLane: lanes.lane(for: .pan),
                              muteLane: lanes.lane(for: .mute), tempo: tempo))
        for stage in sendStages {
            guard let send = track.sends.first(where: { $0.id == stage.sendID }) else { continue }
            // Pre-fader sends follow mute/solo themselves; post-fader sends get them from the fader.
            stage.stage.set(GainProgram(gain: send.level, isMuted: stage.isPreFader && track.isMuted,
                                        isSilenced: stage.isPreFader && silenced,
                                        gainLane: lanes.lane(for: .sendLevel(send.id)),
                                        muteLane: stage.isPreFader ? lanes.lane(for: .mute) : nil, tempo: tempo))
        }
    }

    /// Effect parameters (structure changes rebuild the chain) and effect automation.
    func applyEffects(_ track: Track, tempo: TempoMap) {
        let lanes = LaneSet(track.automation, mode: track.automationMode)
        chain.update(track.effects, lanes: lanes)
        chain.updateAutomation(lanes: lanes, tempo: tempo)
    }

    /// Monitoring follows record-arm + `isInputMonitored`, with the track's input channels.
    func applyMonitoring(_ track: Track) {
        monitor?.configure(isEnabled: track.isRecordArmed && track.isInputMonitored, input: track.input)
    }

    var effects: [EffectUnit] { chain.units }

    func teardown() {
        scheduler?.stop()
        mixer.removeTap(onBus: 0)
        monitor?.configure(isEnabled: false, input: TrackInput())
        chain.teardown()
        let extra: [AVAudioNode] = [monitorNode, sourceMixer].compactMap { $0 }
        for node in [source, fader.node, mixer] + extra + sendStages.map(\.stage.node) {
            engine.disconnectNodeOutput(node)
            engine.detach(node)
        }
        sendStages = []
    }
}
