import AVFoundation
import DAWCore

/// Cycle and metronome settings expressed in ticks (as the UI sees them).
struct TransportSettings: Equatable {
    var isCycleEnabled = false
    var cycleStart: Tick = 0
    var cycleEnd: Tick = ticksPerQuarter * 16
    var isMetronomeOn = false
}

/// What a `load` changed that the transport needs to react to.
struct GraphUpdate: Equatable {
    /// Tempo, time signature or sample rate changed: positions in samples moved.
    var timingChanged = false
    /// Audio tracks whose players must be rescheduled if playing.
    var rescheduledTracks: Set<UUID> = []
}

/// Builds and diffs the node graph for a project on a given `AVAudioEngine`.
///
///     track source → effects → track mixer ─┐
///     track source → effects → track mixer ─┼→ master mixer ─┐
///                                           │   clock/metronome ─┼→ output mixer → engine.mainMixerNode
///
/// Shared by the live engine and the offline renderer. Main thread only.
final class EngineGraph {
    let engine: AVAudioEngine
    let format: AVAudioFormat
    let transport: SnapshotBox<TransportPlan>
    let clock: ClockCore
    let masterMixer = AVAudioMixerNode()
    let outputMixer = AVAudioMixerNode()
    let masterMeter = MeterSlot()
    let fileCache: AudioFileCache
    private let clockNode: AVAudioSourceNode
    private let installsMeters: Bool

    private(set) var strips: [UUID: TrackStrip] = [:]
    private(set) var project = Project()
    private(set) var bundleURL: URL?
    private(set) var tempo: TempoMap
    private(set) var beatGrid: BeatGrid
    /// Problems found during the last `apply` (e.g. unreadable audio files).
    private(set) var loadErrors: [EngineError] = []
    private var generation: Int64 = 0

    var sampleRate: Double { format.sampleRate }

    /// Live input shared with monitor nodes (nil for offline rendering).
    let inputRings: SnapshotBox<InputRing>?

    init(engine: AVAudioEngine, sampleRate: Double, installsMeters: Bool, inputRings: SnapshotBox<InputRing>? = nil) {
        self.engine = engine
        self.inputRings = inputRings
        self.installsMeters = installsMeters
        format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        tempo = TempoMap(sampleRate: sampleRate, tempoBPM: project.tempoBPM)
        beatGrid = BeatGrid(tempo: tempo)
        transport = SnapshotBox(TransportPlan())
        clock = ClockCore(sampleRate: sampleRate, transport: transport)
        clockNode = clock.makeSourceNode(format: format)
        fileCache = AudioFileCache(format: format)

        for node in [masterMixer, outputMixer, clockNode] as [AVAudioNode] { engine.attach(node) }
        engine.connect(masterMixer, to: outputMixer, fromBus: 0, toBus: 0, format: format)
        engine.connect(clockNode, to: outputMixer, fromBus: 0, toBus: 1, format: format)
        engine.connect(outputMixer, to: engine.mainMixerNode, format: format)
        if installsMeters { masterMeter.install(on: masterMixer) }
    }

    func teardown() {
        for strip in strips.values { strip.teardown() }
        strips = [:]
        masterMixer.removeTap(onBus: 0)
        for node in [masterMixer, outputMixer, clockNode] as [AVAudioNode] {
            engine.disconnectNodeOutput(node)
            engine.detach(node)
        }
    }

    // MARK: - Project diffing

    @discardableResult
    func apply(project newProject: Project, bundleURL newBundleURL: URL?) -> GraphUpdate {
        var update = GraphUpdate()
        let newTempo = TempoMap(project: newProject, sampleRate: sampleRate)
        update.timingChanged = newTempo != tempo
        if update.timingChanged { beatGrid = BeatGrid(tempo: newTempo) }
        let bundleChanged = newBundleURL != bundleURL
        tempo = newTempo
        bundleURL = newBundleURL
        project = newProject
        loadErrors = []

        let liveIDs = Set(newProject.tracks.map(\.id))
        for (id, strip) in strips where !liveIDs.contains(id) {
            strip.teardown()
            strips[id] = nil
        }

        let anySoloed = newProject.tracks.contains { $0.isSoloed }
        for track in newProject.tracks {
            if let strip = strips[track.id], strip.kind == track.kind {
                let old = strip.track
                strip.track = track
                if old.effects != track.effects { strip.updateEffects(track.effects) }
                strip.applyMix(track, anySoloed: anySoloed)
                strip.applyMonitoring(track)
                if old.regions != track.regions || old.synth != track.synth || update.timingChanged || bundleChanged {
                    if refreshContent(of: strip) { update.rescheduledTracks.insert(track.id) }
                }
            } else {
                strips[track.id]?.teardown()
                let strip = TrackStrip(track: track, engine: engine, format: format, transport: transport,
                                       inputRings: inputRings)
                strip.connect(to: masterMixer, bus: masterMixer.nextAvailableInputBus)
                strip.applyMix(track, anySoloed: anySoloed)
                if installsMeters { strip.meter.install(on: strip.mixer) }
                strips[track.id] = strip
                if refreshContent(of: strip) { update.rescheduledTracks.insert(track.id) }
            }
        }
        pruneFileCache()
        let master = newProject.masterVolume.isFinite ? min(max(newProject.masterVolume, 0), 2) : 1
        masterMixer.outputVolume = Float(master)
        return update
    }

    private func pruneFileCache() {
        var referenced = Set<URL>()
        for track in project.tracks {
            for region in track.regions {
                if case let .audio(file, _) = region.content {
                    referenced.insert(AudioFileCache.resolve(file: file, bundleURL: bundleURL))
                }
            }
        }
        fileCache.prune(keeping: referenced)
    }

    /// Rebuilds a strip's playable content. Returns true for audio tracks (players need rescheduling).
    private func refreshContent(of strip: TrackStrip) -> Bool {
        let track = strip.track
        if let synth = strip.synth {
            let events = NoteSequenceBuilder.events(for: track, tempo: tempo)
            synth.program.publish(SynthProgram(patch: track.synth ?? SynthPatch(), events: events))
            return false
        }
        let clips = SegmentPlanner.clips(for: track, tempo: tempo, bundleURL: bundleURL, cache: fileCache) {
            loadErrors.append($0)
        }
        strip.scheduler?.setClips(clips)
        return true
    }

    // MARK: - Transport

    /// Samples in `bars` bars of metronome beats (tempo and meter at `tick`).
    func countInFrames(bars: Int, at tick: Tick = 0) -> Int64 {
        Int64((Double(max(0, bars) * tempo.beatsPerBar(at: tick)) * tempo.samplesPerBeat(at: tick)).rounded())
    }

    func makePlan(isPlaying: Bool, startTick: Tick, anchor: Int64, settings: TransportSettings,
                  countInFrames: Int64 = 0) -> TransportPlan {
        generation += 1
        return TransportPlan(
            generation: generation, isPlaying: isPlaying, anchor: anchor,
            startPosition: tempo.samples(at: max(0, startTick)),
            cycleEnabled: settings.isCycleEnabled,
            cycleStart: tempo.samples(at: settings.cycleStart), cycleEnd: tempo.samples(at: settings.cycleEnd),
            isMetronomeOn: settings.isMetronomeOn, grid: beatGrid,
            samplesPerBeat: tempo.samplesPerBeat(at: max(0, startTick)), beatsPerBar: tempo.beatsPerBar(at: max(0, startTick)),
            countInStart: anchor - max(0, countInFrames))
    }

    /// Publishes a playing plan and (re)starts every audio player at `anchor`.
    @discardableResult
    func startTransport(atTick tick: Tick, anchor: Int64, settings: TransportSettings, horizon: Int64,
                        countInFrames: Int64 = 0) -> TransportPlan {
        let plan = makePlan(isPlaying: true, startTick: tick, anchor: anchor, settings: settings, countInFrames: countInFrames)
        transport.publish(plan)
        for strip in strips.values { strip.scheduler?.start(plan: plan, atEngineTime: anchor, horizon: horizon) }
        return plan
    }

    func stopTransport(atTick tick: Tick, settings: TransportSettings) {
        transport.publish(makePlan(isPlaying: false, startTick: tick, anchor: 0, settings: settings))
        for strip in strips.values { strip.scheduler?.stop() }
    }

    func setMetronome(_ on: Bool) {
        transport.publish(transport.value.with(isMetronomeOn: on))
    }

    /// Restarts specific players mid-playback (their regions changed) at `engineTime`.
    func restartPlayers(_ ids: Set<UUID>, atEngineTime engineTime: Int64, horizon: Int64) {
        let plan = transport.value
        guard plan.isPlaying else { return }
        for id in ids { strips[id]?.scheduler?.start(plan: plan, atEngineTime: engineTime, horizon: horizon) }
    }

    /// Schedules more audio up to `horizon` elapsed samples (called periodically while playing).
    func refill(horizon: Int64) {
        guard transport.value.isPlaying else { return }
        for strip in strips.values { strip.scheduler?.refill(horizon: horizon) }
    }
}
