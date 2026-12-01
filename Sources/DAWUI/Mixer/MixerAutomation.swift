import DAWCore
import SwiftUI

extension AutomationValue {
    /// Automation 0...1 → linear gain 0...2 (volume, send level).
    static func gain(fromNormalized n: Double) -> Double { min(max(n, 0), 1) * MixerMath.maxGain }
    /// Automation 0...1 → pan -1...1.
    static func pan(fromNormalized n: Double) -> Double { min(max(n, 0), 1) * 2 - 1 }
    /// Send level 0...2 → 0...1 (same mapping as volume).
    static func normalized(sendLevel: Double) -> Double { normalized(gain: sendLevel) }
    /// Effect parameters are already 0...1.
    static func normalized(parameter: Double) -> Double { min(max(parameter, 0), 1) }
}

/// What a mixer control shows during playback: the lane value at the playhead when the owner's
/// mode plays automation (read/touch/latch) and an enabled lane with points exists, otherwise
/// the control's static value. The engine plays the lanes; the UI only mirrors them.
enum MixerAutomationFollow {
    static let refresh: TimeInterval = 1.0 / 30

    /// The enabled lane `target` would follow in `mode`, or nil (off mode, no lane, disabled lane).
    static func lane(in lanes: [AutomationLane], target: AutomationTarget, mode: AutomationMode) -> AutomationLane? {
        guard mode != .off else { return nil }
        return lanes.first { $0.target == target && $0.isEnabled && !$0.points.isEmpty }
    }

    /// Lane value (0...1) at the playhead while playing, nil when the static value applies.
    static func normalizedValue(lanes: [AutomationLane], target: AutomationTarget, mode: AutomationMode,
                                transport: TransportState) -> Double? {
        guard transport.isPlaying, let lane = lane(in: lanes, target: target, mode: mode) else { return nil }
        return lane.value(at: transport.position)
    }

    /// The value a control displays (in its own unit).
    static func displayed(staticValue: Double, lanes: [AutomationLane], target: AutomationTarget,
                          mode: AutomationMode, transport: TransportState,
                          denormalize: (Double) -> Double) -> (value: Double, isAutomated: Bool) {
        guard let n = normalizedValue(lanes: lanes, target: target, mode: mode, transport: transport) else {
            return (staticValue, false)
        }
        return (denormalize(n), true)
    }

    /// The master has no mode in the contract: its lane plays like read, and writing is touch
    /// when the mixer's "기록" toggle is on.
    static func masterMode(isWriteEnabled: Bool) -> AutomationMode { isWriteEnabled ? .touch : .read }
}

/// Re-renders `content` at ~30 Hz (like the meters) with the automated value while a lane can
/// be followed. The timeline is paused, not removed, when there is nothing to follow, so the
/// control keeps its identity (and drag state) when a write pass creates the lane mid-drag.
struct MixerAutomatedValue<Content: View>: View {
    let engine: any AudioEngineControlling
    let lanes: [AutomationLane]
    let target: AutomationTarget
    let mode: AutomationMode
    let staticValue: Double
    let denormalize: (Double) -> Double
    @ViewBuilder let content: (_ value: Double, _ isAutomated: Bool) -> Content

    var body: some View {
        let canFollow = MixerAutomationFollow.lane(in: lanes, target: target, mode: mode) != nil
        TimelineView(.animation(minimumInterval: MixerAutomationFollow.refresh, paused: !canFollow)) { _ in
            let shown = canFollow
                ? MixerAutomationFollow.displayed(staticValue: staticValue, lanes: lanes, target: target, mode: mode,
                                                  transport: engine.transport, denormalize: denormalize)
                : (value: staticValue, isAutomated: false)
            content(shown.value, shown.isAutomated)
        }
    }
}

/// Live edits for mixer and inspector controls. Each one writes automation in touch/latch while
/// playing (through `AutomationWriter`, one undo step per pass) and is a plain live edit otherwise.
@MainActor
enum MixerAutomationEdits {
    static func trackVolume(store: ProjectStore, engine: any AudioEngineControlling, track: Track,
                            writer: AutomationWriter? = nil) -> LiveEdit<Double> {
        let id = track.id
        return (writer ?? .shared).edit(store: store, engine: engine, owner: .track(id), target: .volume,
                           mode: track.automationMode, actionName: "Volume",
                           normalize: AutomationValue.normalized(gain:)) { value in
            store.updateTrack(id: id, actionName: "Volume") { $0.volume = min(max(value, 0), MixerMath.maxGain) }
        }
    }

    static func trackPan(store: ProjectStore, engine: any AudioEngineControlling, track: Track,
                         writer: AutomationWriter? = nil) -> LiveEdit<Double> {
        let id = track.id
        return (writer ?? .shared).edit(store: store, engine: engine, owner: .track(id), target: .pan,
                           mode: track.automationMode, actionName: "Pan",
                           normalize: AutomationValue.normalized(pan:)) { value in
            store.updateTrack(id: id, actionName: "Pan") { $0.pan = min(max(value, -1), 1) }
        }
    }

    static func sendLevel(store: ProjectStore, engine: any AudioEngineControlling, track: Track, sendID: UUID,
                          writer: AutomationWriter? = nil) -> LiveEdit<Double> {
        let trackID = track.id
        return (writer ?? .shared).edit(store: store, engine: engine, owner: .track(trackID), target: .sendLevel(sendID),
                           mode: track.automationMode, actionName: "Send Level",
                           normalize: AutomationValue.normalized(sendLevel:)) { level in
            store.setSend(trackID: trackID, sendID: sendID, level: min(max(level, 0), MixerMath.maxGain))
        }
    }

    static func busVolume(store: ProjectStore, engine: any AudioEngineControlling, bus: Bus,
                          writer: AutomationWriter? = nil) -> LiveEdit<Double> {
        let id = bus.id
        return (writer ?? .shared).edit(store: store, engine: engine, owner: .bus(id), target: .volume,
                           mode: bus.automationMode, actionName: "Bus Volume",
                           normalize: AutomationValue.normalized(gain:)) { value in
            store.updateBus(id: id, actionName: "Bus Volume") { $0.volume = min(max(value, 0), MixerMath.maxGain) }
        }
    }

    static func busPan(store: ProjectStore, engine: any AudioEngineControlling, bus: Bus,
                       writer: AutomationWriter? = nil) -> LiveEdit<Double> {
        let id = bus.id
        return (writer ?? .shared).edit(store: store, engine: engine, owner: .bus(id), target: .pan,
                           mode: bus.automationMode, actionName: "Bus Pan",
                           normalize: AutomationValue.normalized(pan:)) { value in
            store.updateBus(id: id, actionName: "Bus Pan") { $0.pan = min(max(value, -1), 1) }
        }
    }

    /// Master volume: writes the master lane (owner `.master`) in touch when `isWriteEnabled`.
    static func masterVolume(store: ProjectStore, engine: any AudioEngineControlling, isWriteEnabled: Bool,
                             writer: AutomationWriter? = nil) -> LiveEdit<Double> {
        (writer ?? .shared).edit(store: store, engine: engine, owner: .master, target: .volume,
                    mode: MixerAutomationFollow.masterMode(isWriteEnabled: isWriteEnabled),
                    actionName: "Master Volume", normalize: AutomationValue.normalized(gain:)) { value in
            store.setMasterVolume(value)
        }
    }

    /// An effect parameter (normalised 0...1). Without an engine (inspector previews) it is a
    /// plain live edit.
    static func effectParameter(store: ProjectStore, engine: (any AudioEngineControlling)?, owner: AutomationOwner,
                                mode: AutomationMode, slotID: UUID, key: String,
                                writer: AutomationWriter? = nil,
                                apply: @escaping @MainActor (Double) -> Void) -> LiveEdit<Double> {
        guard let engine else { return .store(store, "Edit Effect", apply: apply) }
        return (writer ?? .shared).edit(store: store, engine: engine, owner: owner, target: .effect(slotID, key), mode: mode,
                           actionName: "Edit Effect", normalize: AutomationValue.normalized(parameter:),
                           apply: apply)
    }
}
