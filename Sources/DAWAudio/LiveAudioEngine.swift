import AVFoundation
import CoreAudio
import DAWCore

/// `AudioEngineControlling` on top of AVAudioEngine.
///
/// Graph per track: source (AVAudioPlayerNode for audio, AVAudioSourceNode synth for
/// instruments) → effects → track mixer → master mixer → output. Transport timing is
/// sample accurate: every node starts from the same engine sample time (`TransportPlan.anchor`).
@MainActor
public final class LiveAudioEngine: AudioEngineControlling {
    /// Time between pressing play and the first sample, so every player can be scheduled first.
    static let startLeadSeconds = 0.06
    /// How far ahead audio regions are scheduled, and how often that is topped up.
    static let scheduleLookaheadSeconds = 2.0
    static let refillInterval: TimeInterval = 0.25
    /// Longest the main thread waits for the first render after (re)starting the engine.
    static let renderWaitSeconds = 0.25
    /// Requested I/O buffer: effect automation is applied once per render cycle.
    static let ioBufferFrames: UInt32 = 256

    let engine = AVAudioEngine()
    private(set) var graph: EngineGraph
    private var settings = TransportSettings()
    private var parkedPosition: Tick = 0
    private var refillTimer: Timer?
    private var configurationObserver: NSObjectProtocol?

    // Recording
    private(set) var isRecording = false
    private var recordStartTick: Tick = 0
    /// Transport plan in force when recording began; input timestamps are mapped with it.
    private var recordPlan: TransportPlan?
    private var midiTakes: [UUID: MIDITake] = [:]
    var pendingRecordedRegions: [UUID: Region] = [:]
    private let waveforms = WaveformCache()

    // Input (see LiveAudioEngine+Input.swift)
    let inputRings = SnapshotBox<InputRing>(InputRing.silent)
    var capture: InputCapture?
    var deviceObserver: AudioDeviceObserver?
    let takeWriter = TakeWriter()
    var hasAudioTakes = false
    /// Capture was started for a recording before the microphone permission was answered.
    var capturesBeforePermission = false
    /// When false the input device is never opened (tests without hardware).
    var isInputCaptureEnabled = true
    public internal(set) var inputDevices: [AudioInputDevice] = []
    public internal(set) var selectedInputDeviceID: String?

    /// Most recent non-fatal problem (unreadable file, engine start failure, ...).
    public private(set) var lastError: EngineError?
    /// Called on the main actor whenever `lastError` is set.
    public var onError: ((EngineError) -> Void)?

    public init(sampleRate: Double = 48_000) {
        graph = EngineGraph(engine: engine, sampleRate: sampleRate, installsMeters: true, inputRings: inputRings)
        engine.prepare()
        startEngineIfNeeded()
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleConfigurationChange() }
        }
        inputDevices = AudioDeviceCatalog.inputDevices()
        deviceObserver = AudioDeviceObserver { [weak self] in self?.handleInputDevicesChange() }
    }

    deinit {
        refillTimer?.invalidate()
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        engine.stop()
    }

    // MARK: - AudioEngineControlling

    public var transport: TransportState {
        var state = TransportState()
        state.isPlaying = graph.transport.value.isPlaying
        state.isRecording = isRecording
        state.position = currentTick
        state.isCycleEnabled = settings.isCycleEnabled
        state.cycleStart = settings.cycleStart
        state.cycleEnd = settings.cycleEnd
        state.isMetronomeOn = settings.isMetronomeOn
        state.isCountingIn = isCountingIn
        return state
    }

    public func load(project: Project, bundleURL: URL?) {
        let sampleRate = project.sampleRate > 0 ? project.sampleRate : graph.sampleRate
        if sampleRate != graph.sampleRate {
            rebuildGraph(sampleRate: sampleRate, project: project, bundleURL: bundleURL)
            return
        }
        let wasPlaying = isPlaying
        let tick = currentTick
        let update = graph.apply(project: project, bundleURL: bundleURL)
        graph.loadErrors.forEach(report)
        updateCapture()
        guard wasPlaying else { return }
        if update.timingChanged {
            // The take's timeline mapping is no longer valid: close it before re-anchoring.
            if isRecording { pendingRecordedRegions.merge(finishRecording()) { $1 } }
            restartTransport(at: tick)
        } else if !update.rescheduledTracks.isEmpty {
            let restartAt = engineTimeNow() + leadFrames
            graph.restartPlayers(update.rescheduledTracks, atEngineTime: restartAt, horizon: horizon(at: restartAt))
        }
    }

    public func play() {
        guard !isPlaying else { return }
        restartTransport(at: parkedPosition)
    }

    public func stop() {
        if isRecording { pendingRecordedRegions.merge(finishRecording()) { $1 } }
        guard isPlaying else { return }
        parkedPosition = currentTick
        graph.stopTransport(atTick: parkedPosition, settings: effectiveSettings)
        refillTimer?.invalidate()
        refillTimer = nil
    }

    public func seek(to tick: Tick) {
        let target = max(0, tick)
        // Jumping while recording ends the take at the jump (it keeps its original position).
        if isRecording { pendingRecordedRegions.merge(finishRecording()) { $1 } }
        if isPlaying { restartTransport(at: target) } else { parkedPosition = target }
    }

    public func setCycle(enabled: Bool, start: Tick, end: Tick) {
        let new = TransportSettings(isCycleEnabled: enabled, cycleStart: max(0, min(start, end)),
                                    cycleEnd: max(0, max(start, end)), isMetronomeOn: settings.isMetronomeOn)
        guard new != settings else { return }
        let tick = currentTick
        settings = new
        if isPlaying && !isRecording { restartTransport(at: tick) }
    }

    public func setMetronome(_ on: Bool) {
        settings.isMetronomeOn = on
        graph.setMetronome(on)
    }

    public func startRecording() throws {
        guard !isRecording else { return }
        let armed = graph.project.tracks.filter(\.isRecordArmed)
        guard !armed.isEmpty else { throw EngineError.noArmedTrack }
        let audioTracks = armed.filter { $0.kind == .audio }
        if !audioTracks.isEmpty { try beginAudioCapture(for: audioTracks) }

        midiTakes = Dictionary(uniqueKeysWithValues: armed.filter { $0.kind == .instrument }.map { ($0.id, MIDITake(trackID: $0.id)) })
        pendingRecordedRegions = [:]
        isRecording = true
        // Recording runs linearly (no cycle) from the current position.
        let start = isPlaying ? currentTick : parkedPosition
        recordStartTick = start
        restartTransport(at: start, countInFrames: graph.countInFrames(bars: graph.project.countInBars, at: start))
        recordPlan = graph.transport.value
    }

    public func stopRecording() -> [UUID: Region] {
        var regions = pendingRecordedRegions
        pendingRecordedRegions = [:]
        if isRecording { regions.merge(finishRecording()) { $1 } }
        stop()
        updateCapture()
        return regions
    }

    public func noteOn(trackID: UUID, pitch: UInt8, velocity: UInt8) {
        guard let synth = graph.strips[trackID]?.synth else { return }
        synth.liveNotes.push(LiveNote(pitch: min(pitch, 127), velocity: max(1, min(velocity, 127)), isOn: true))
        if isRecording { midiTakes[trackID]?.noteOn(pitch: pitch, velocity: velocity, at: currentTick) }
    }

    public func noteOff(trackID: UUID, pitch: UInt8) {
        guard let synth = graph.strips[trackID]?.synth else { return }
        synth.liveNotes.push(LiveNote(pitch: min(pitch, 127), velocity: 0, isOn: false))
        if isRecording { midiTakes[trackID]?.noteOff(pitch: pitch, at: currentTick) }
    }

    public func meter(for trackID: UUID?) -> MeterLevel {
        guard let trackID else { return graph.masterMeter.level }
        if let bus = graph.buses[trackID] { return bus.meter.level }
        guard let strip = graph.strips[trackID] else { return MeterLevel() }
        if strip.kind == .audio, strip.track.isRecordArmed { return inputMeter(for: strip.track) }
        return strip.meter.level
    }

    public func bounce(to url: URL, from start: Tick, to end: Tick) async throws {
        let project = graph.project
        let bundleURL = graph.bundleURL
        try await Task.detached(priority: .userInitiated) {
            try OfflineRenderer.bounce(project: project, bundleURL: bundleURL, to: url, from: start, to: end)
        }.value
    }

    // MARK: - Files (v2)

    public func waveformPeaks(file: String) async -> WaveformPeaks? {
        await waveforms.peaks(for: AudioFileCache.resolve(file: file, bundleURL: graph.bundleURL))
    }

    public func audioFileDuration(at url: URL) throws -> Double {
        try WaveformCache.duration(of: url)
    }

    // MARK: - Transport internals

    private var isPlaying: Bool { graph.transport.value.isPlaying }

    private var effectiveSettings: TransportSettings {
        var effective = settings
        if isRecording { effective.isCycleEnabled = false }
        return effective
    }

    /// Render-time position: derived from the last block the clock node rendered.
    private var currentTick: Tick {
        let plan = graph.transport.value
        guard plan.isPlaying else { return parkedPosition }
        let rendered = graph.clock.renderedUpTo.load()
        return graph.tempo.tick(atSample: plan.timeline(atEngineTime: rendered))
    }

    private var leadFrames: Int64 { Int64(Self.startLeadSeconds * graph.sampleRate) }

    private func horizon(at engineTime: Int64) -> Int64 {
        engineTime - graph.transport.value.anchor + Int64(Self.scheduleLookaheadSeconds * graph.sampleRate)
    }

    /// True between starting a recording with a count-in and the first recorded sample.
    private var isCountingIn: Bool {
        let plan = graph.transport.value
        return isRecording && plan.isPlaying && plan.hasCountIn && graph.clock.renderedUpTo.load() < plan.anchor
    }

    /// Starts playback at `tick`. A count-in delays the first sample by `countInFrames`
    /// while the clock clicks whole bars (the position stays at `tick`).
    private func restartTransport(at tick: Tick, countInFrames: Int64 = 0) {
        startEngineIfNeeded()
        let anchor = engineTimeNow() + leadFrames + max(0, countInFrames)
        parkedPosition = tick
        graph.startTransport(atTick: tick, anchor: anchor, settings: effectiveSettings,
                             horizon: leadFrames + Int64(Self.scheduleLookaheadSeconds * graph.sampleRate),
                             countInFrames: countInFrames)
        startRefillTimer()
    }

    /// Engine sample time the clock has rendered up to. Waits briefly right after an engine (re)start.
    private func engineTimeNow() -> Int64 {
        let deadline = Date().addingTimeInterval(Self.renderWaitSeconds)
        var rendered = graph.clock.renderedUpTo.load()
        while rendered < 0, engine.isRunning, Date() < deadline {
            usleep(1_000)
            rendered = graph.clock.renderedUpTo.load()
        }
        return max(0, rendered)
    }

    private func startRefillTimer() {
        refillTimer?.invalidate()
        refillTimer = Timer.scheduledTimer(withTimeInterval: Self.refillInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying else { return }
                self.graph.refill(horizon: self.horizon(at: self.engineTimeNow()))
            }
        }
    }

    private func startEngineIfNeeded() {
        guard !engine.isRunning else { return }
        graph.clock.renderedUpTo.store(-1)
        requestIOBufferSize()
        do {
            try engine.start()
        } catch {
            report(.renderFailed("Audio engine failed to start: \(error.localizedDescription)"))
        }
    }

    /// Asks the output device for 256-frame render cycles (best effort; the device may refuse).
    private func requestIOBufferSize() {
        guard let unit = engine.outputNode.audioUnit else { return }
        var frames = Self.ioBufferFrames
        var current: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioUnitGetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &current, &size)
        guard status != noErr || current > frames else { return }
        AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, size)
    }

    private func handleConfigurationChange() {
        let wasPlaying = isPlaying
        let tick = currentTick
        // Device changes reset the engine's sample clock; close any take while its mapping is valid.
        if isRecording { pendingRecordedRegions.merge(finishRecording()) { $1 } }
        startEngineIfNeeded()
        if wasPlaying { restartTransport(at: tick) }
    }

    private func rebuildGraph(sampleRate: Double, project: Project, bundleURL: URL?) {
        let wasPlaying = isPlaying
        let tick = currentTick
        if isRecording { pendingRecordedRegions.merge(finishRecording()) { $1 } }
        refillTimer?.invalidate()
        graph.stopTransport(atTick: tick, settings: settings)
        engine.stop()
        graph.teardown()
        graph = EngineGraph(engine: engine, sampleRate: sampleRate, installsMeters: true, inputRings: inputRings)
        graph.apply(project: project, bundleURL: bundleURL)
        graph.loadErrors.forEach(report)
        parkedPosition = tick
        startEngineIfNeeded()
        if wasPlaying { restartTransport(at: tick) }
    }

    func report(_ error: EngineError) {
        lastError = error
        onError?(error)
    }

    // MARK: - Recording internals

    func recordingFolder() throws -> (URL, Bool) {
        let folder: URL
        let isInBundle = graph.bundleURL != nil
        if let bundleURL = graph.bundleURL {
            folder = bundleURL.appendingPathComponent("audio", isDirectory: true)
        } else {
            folder = AudioFileCache.temporaryRecordingsFolder
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw EngineError.renderFailed("Could not create recording folder: \(error.localizedDescription)")
        }
        return (folder, isInBundle)
    }

    /// Ends capture and builds regions. Leaves the transport running.
    func finishRecording() -> [UUID: Region] {
        let stopTick = currentTick
        let plan = recordPlan ?? graph.transport.value
        recordPlan = nil
        isRecording = false
        var regions = finishAudioTakes(recordStartTick: recordStartTick, plan: plan)
        for (trackID, var take) in midiTakes {
            take.closeAll(at: stopTick)
            let name = graph.project.tracks.first { $0.id == trackID }?.name ?? "Take"
            if let region = RecordingMath.midiRegion(name: name, take: take, recordStart: recordStartTick, recordEnd: stopTick) {
                regions[trackID] = region
            }
        }
        midiTakes = [:]
        return regions
    }
}

// MARK: - Test hooks

extension LiveAudioEngine {
    var graphForTesting: EngineGraph { graph }
}
