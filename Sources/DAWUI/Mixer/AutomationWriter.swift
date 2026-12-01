import DAWCore
import Foundation

/// Normalised automation values (contract v3: always 0...1) for mixer controls.
enum AutomationValue {
    /// Linear gain 0...2 → 0...1 (0.5 = unity).
    static func normalized(gain: Double) -> Double { min(max(gain / MixerMath.maxGain, 0), 1) }
    /// Pan -1...1 → 0...1.
    static func normalized(pan: Double) -> Double { min(max((pan + 1) / 2, 0), 1) }

    /// True when a mode records control moves while the transport plays.
    static func writes(_ mode: AutomationMode) -> Bool { mode == .touch || mode == .latch }
}

/// Turns fader and pan drags into automation writes when the owner's mode is touch or latch and
/// the transport is playing; otherwise a drag is a plain live edit (one undo step).
///
/// A writing drag runs one store gesture "Write Automation": the control value and the lane both
/// follow the drag, and the pass undoes as one step. Touch ends the pass on release (the core
/// glides back to the original curve). Latch keeps the pass open after release and ends it where
/// playback stops (`endAutomationWrite(at:)` holds the last value up to there).
///
/// Drags span several view updates, so the pass lives here rather than in a view.
@MainActor
final class AutomationWriter {
    static let shared = AutomationWriter()

    private struct Pass {
        weak var store: ProjectStore?
        let engine: any AudioEngineControlling
        let isWriting: Bool
        let mode: AutomationMode
        var lastTick: Tick
    }

    private var active: Pass?
    private var latched: Pass?
    private var pollTask: Task<Void, Never>?
    static let pollInterval: Duration = .milliseconds(50)

    /// True while a latch pass waits for playback to stop.
    var isLatched: Bool { latched != nil }

    /// A live edit for one control.
    /// - Parameters:
    ///   - mode: the owner's automation mode.
    ///   - normalize: control value → automation value 0...1.
    ///   - apply: sets the control value on the model (inside the open gesture).
    func edit(store: ProjectStore, engine: any AudioEngineControlling, owner: AutomationOwner,
              target: AutomationTarget, mode: AutomationMode, actionName: String,
              normalize: @escaping (Double) -> Double,
              apply: @escaping @MainActor (Double) -> Void) -> LiveEdit<Double> {
        LiveEdit(
            begin: { [weak self] in
                self?.begin(store: store, engine: engine, owner: owner, target: target, mode: mode,
                            actionName: actionName)
            },
            change: { [weak self] value in
                apply(value)
                self?.write(normalize(value))
            },
            end: { [weak self] in self?.end() }
        )
    }

    func begin(store: ProjectStore, engine: any AudioEngineControlling, owner: AutomationOwner,
               target: AutomationTarget, mode: AutomationMode, actionName: String) {
        finishLatched()
        if active != nil { end() }
        let shouldWrite = AutomationValue.writes(mode) && engine.transport.isPlaying
        store.beginGesture(shouldWrite ? "Write Automation" : actionName)
        var isWriting = false
        if shouldWrite, let laneID = store.addAutomationLane(owner: owner, target: target) {
            isWriting = store.beginAutomationWrite(owner: owner, laneID: laneID, mode: mode)
        }
        active = Pass(store: store, engine: engine, isWriting: isWriting, mode: mode,
                      lastTick: engine.transport.position)
    }

    func write(_ normalized: Double) {
        guard var pass = active, pass.isWriting, let store = pass.store else { return }
        let tick = pass.engine.transport.position
        pass.lastTick = tick
        active = pass
        store.writeAutomation(value: normalized, at: tick)
    }

    func end() {
        guard let pass = active else { return }
        active = nil
        if pass.isWriting, pass.mode == .latch, pass.engine.transport.isPlaying {
            latched = pass
            startPolling()
            return
        }
        close(pass, at: nil)
    }

    /// Ends a latch pass once playback has stopped; call periodically (done automatically).
    func poll() {
        guard var pass = latched else { return }
        guard pass.store != nil else { latched = nil; return }
        if pass.engine.transport.isPlaying {
            pass.lastTick = max(pass.lastTick, pass.engine.transport.position)
            latched = pass
        } else {
            finishLatched()
        }
    }

    /// Ends a waiting latch pass at the last playing position.
    func finishLatched() {
        guard let pass = latched else { return }
        latched = nil
        pollTask?.cancel()
        pollTask = nil
        close(pass, at: pass.lastTick)
    }

    private func close(_ pass: Pass, at tick: Tick?) {
        guard let store = pass.store else { return }
        if pass.isWriting { store.endAutomationWrite(at: tick) }
        store.endGesture()
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                guard let self, self.latched != nil else { return }
                self.poll()
            }
        }
    }
}
