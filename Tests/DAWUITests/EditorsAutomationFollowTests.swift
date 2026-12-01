import DAWCore
import Foundation
import Testing
@testable import DAWUI

@Suite("Mixer M3 wrap-up: controls follow automation")
@MainActor
struct EditorsAutomationFollowTests {
    private func lane(_ target: AutomationTarget, _ points: [(Tick, Double)], enabled: Bool = true) -> AutomationLane {
        AutomationLane(target: target, points: points.map { AutomationPoint(tick: $0.0, value: $0.1) }, isEnabled: enabled)
    }

    private func transport(playing: Bool, at position: Tick) -> TransportState {
        var t = TransportState()
        t.isPlaying = playing
        t.position = position
        return t
    }

    @Test("read/touch/latch follow the lane value at the playhead while playing")
    func followsWhilePlaying() {
        let lanes = [lane(.volume, [(0, 0), (960, 1)])]
        for mode in [AutomationMode.read, .touch, .latch] {
            let n = MixerAutomationFollow.normalizedValue(lanes: lanes, target: .volume, mode: mode,
                                                          transport: transport(playing: true, at: 480))
            #expect(n == 0.5)
        }
    }

    @Test("off mode, stopped transport, disabled or empty lanes show the static value")
    func staticCases() {
        let playing = transport(playing: true, at: 480)
        let lanes = [lane(.volume, [(0, 0.2)])]
        #expect(MixerAutomationFollow.normalizedValue(lanes: lanes, target: .volume, mode: .off, transport: playing) == nil)
        #expect(MixerAutomationFollow.normalizedValue(lanes: lanes, target: .volume, mode: .read,
                                                      transport: transport(playing: false, at: 480)) == nil)
        #expect(MixerAutomationFollow.normalizedValue(lanes: [lane(.volume, [(0, 0.2)], enabled: false)],
                                                      target: .volume, mode: .read, transport: playing) == nil)
        #expect(MixerAutomationFollow.normalizedValue(lanes: [lane(.volume, [])], target: .volume, mode: .read,
                                                      transport: playing) == nil)
        #expect(MixerAutomationFollow.normalizedValue(lanes: lanes, target: .pan, mode: .read, transport: playing) == nil)
        let shown = MixerAutomationFollow.displayed(staticValue: 1.3, lanes: lanes, target: .volume, mode: .off,
                                                    transport: playing, denormalize: AutomationValue.gain(fromNormalized:))
        #expect(shown.value == 1.3 && !shown.isAutomated)
    }

    @Test("displayed values convert back to control units")
    func denormalise() {
        let playing = transport(playing: true, at: 0)
        let pan = MixerAutomationFollow.displayed(staticValue: 0, lanes: [lane(.pan, [(0, 0.25)])], target: .pan,
                                                  mode: .read, transport: playing,
                                                  denormalize: AutomationValue.pan(fromNormalized:))
        #expect(pan.value == -0.5 && pan.isAutomated)
        let sendID = UUID()
        let send = MixerAutomationFollow.displayed(staticValue: 1, lanes: [lane(.sendLevel(sendID), [(0, 0.75)])],
                                                   target: .sendLevel(sendID), mode: .latch, transport: playing,
                                                   denormalize: AutomationValue.gain(fromNormalized:))
        #expect(send.value == 1.5)
        #expect(AutomationValue.gain(fromNormalized: 2) == 2)
        #expect(AutomationValue.pan(fromNormalized: -1) == -1)
        #expect(AutomationValue.normalized(sendLevel: 1) == 0.5)
        #expect(AutomationValue.normalized(parameter: 1.4) == 1)
    }

    @Test("the master follows its lane like read; the write toggle makes it touch")
    func masterMode() {
        #expect(MixerAutomationFollow.masterMode(isWriteEnabled: false) == .read)
        #expect(MixerAutomationFollow.masterMode(isWriteEnabled: true) == .touch)
        #expect(!EditorFocus().isMasterAutomationWriteEnabled)
    }
}

@Suite("Mixer M3 wrap-up: send, effect and master writes")
@MainActor
struct EditorsAutomationWritePassTests {
    /// Edits hold their writer weakly (the app uses `AutomationWriter.shared`), so tests keep one.
    private let writer = AutomationWriter()

    private func trackWithSend(mode: AutomationMode) throws -> (ProjectStore, UUID, UUID) {
        let store = ProjectStore()
        let track = store.addTrack(kind: .audio)
        let bus = store.addBus()
        store.addSend(trackID: track, busID: bus)
        store.setAutomationMode(trackID: track, mode)
        let sendID = try #require(store.track(id: track)?.sends.first?.id)
        store.undoManager.removeAllActions()
        return (store, track, sendID)
    }

    @Test("touch send drag while playing writes a send lane as one undo step")
    func sendTouchWrite() throws {
        let (store, trackID, sendID) = try trackWithSend(mode: .touch)
        let engine = SilentEngine()
        engine.play()
        let track = try #require(store.track(id: trackID))
        let edit = MixerAutomationEdits.sendLevel(store: store, engine: engine, track: track, sendID: sendID, writer: writer)
        engine.seek(to: 480)
        edit.follow(from: nil, to: 1.0)
        engine.seek(to: 960)
        edit.follow(from: 1.0, to: 1.5)
        edit.follow(from: 1.5, to: nil)

        #expect(!store.isInGesture)
        let lane = try #require(store.automationLanes(owner: .track(trackID)).first)
        #expect(lane.target == .sendLevel(sendID))
        #expect(lane.points.map(\.tick) == [480, 960])
        #expect(lane.points.map(\.value) == [0.5, 0.75])
        #expect(store.track(id: trackID)?.sends.first?.level == 1.5)

        store.undo()
        #expect(store.automationLanes(owner: .track(trackID)).isEmpty)
        #expect(store.track(id: trackID)?.sends.first?.level == 0.5)
        #expect(!store.canUndo)
    }

    @Test("send drag in read mode is a plain edit")
    func sendReadIsPlain() throws {
        let (store, trackID, sendID) = try trackWithSend(mode: .read)
        let engine = SilentEngine()
        engine.play()
        let track = try #require(store.track(id: trackID))
        MixerAutomationEdits.sendLevel(store: store, engine: engine, track: track, sendID: sendID,
                                       writer: writer).commit(1.2)
        #expect(store.automationLanes(owner: .track(trackID)).isEmpty)
        #expect(store.track(id: trackID)?.sends.first?.level == 1.2)
    }

    @Test("latch send pass stays open after release until playback stops")
    func sendLatch() throws {
        let (store, trackID, sendID) = try trackWithSend(mode: .latch)
        let engine = SilentEngine()
        engine.play()
        let track = try #require(store.track(id: trackID))
        engine.seek(to: 240)
        MixerAutomationEdits.sendLevel(store: store, engine: engine, track: track, sendID: sendID, writer: writer)
            .commit(2)
        #expect(writer.isLatched)
        engine.seek(to: 1920)
        writer.poll()
        engine.stop()
        writer.poll()
        #expect(!writer.isLatched && !store.isInGesture)
        let lane = try #require(store.automationLanes(owner: .track(trackID)).first)
        #expect(lane.points.map(\.tick) == [240, 1920])
        #expect(lane.points.allSatisfy { $0.value == 1 })
    }

    private func effectEdit(_ store: ProjectStore, engine: (any AudioEngineControlling)?, owner: AutomationOwner,
                            mode: AutomationMode, slotID: UUID, writer: AutomationWriter,
                            apply: @escaping @MainActor (Double) -> Void) -> LiveEdit<Double> {
        MixerAutomationEdits.effectParameter(store: store, engine: engine, owner: owner, mode: mode,
                                             slotID: slotID, key: "mix", writer: writer, apply: apply)
    }

    @Test("track effect parameter drag in touch writes an effect lane as one undo step")
    func trackEffectWrite() throws {
        let store = ProjectStore()
        let trackID = store.addTrack(kind: .audio)
        store.updateTrack(id: trackID) { $0.effects = EffectChainEditing.adding(.reverb, to: $0.effects) }
        let slot = try #require(store.track(id: trackID)?.effects.first)
        let before = slot.parameters["mix"]
        store.undoManager.removeAllActions()
        let engine = SilentEngine()
        engine.play()
        engine.seek(to: 960)
        let edit = effectEdit(store, engine: engine, owner: .track(trackID), mode: .touch, slotID: slot.id,
                              writer: writer) { n in
            store.updateTrack(id: trackID, actionName: "Edit Effect") {
                $0.effects = EffectChainEditing.setting("mix", to: n, slot: slot.id, in: $0.effects)
            }
        }
        edit.begin()
        edit.change(0.9)
        engine.seek(to: 1440)
        edit.change(0.3)
        edit.end()

        let lane = try #require(store.automationLanes(owner: .track(trackID)).first)
        #expect(lane.target == .effect(slot.id, "mix"))
        #expect(lane.points.map(\.value) == [0.9, 0.3])
        #expect(store.track(id: trackID)?.effects.first?.parameters["mix"] == 0.3)
        store.undo()
        #expect(store.automationLanes(owner: .track(trackID)).isEmpty)
        #expect(store.track(id: trackID)?.effects.first?.parameters["mix"] == before)
        #expect(!store.canUndo)
    }

    @Test("bus effect parameter writes to the bus; without an engine it is a plain edit")
    func busEffectWrite() throws {
        let store = ProjectStore()
        let busID = store.addBus()
        store.updateBus(id: busID, actionName: "Add Effect") { $0.effects = EffectChainEditing.adding(.delay, to: $0.effects) }
        let slot = try #require(store.bus(id: busID)?.effects.first)
        let apply: @MainActor (Double) -> Void = { n in
            store.updateBus(id: busID, actionName: "Edit Effect") {
                $0.effects = EffectChainEditing.setting("mix", to: n, slot: slot.id, in: $0.effects)
            }
        }
        effectEdit(store, engine: nil, owner: .bus(busID), mode: .touch, slotID: slot.id,
                   writer: writer, apply: apply).commit(0.2)
        #expect(store.automationLanes(owner: .bus(busID)).isEmpty)
        #expect(store.bus(id: busID)?.effects.first?.parameters["mix"] == 0.2)

        let engine = SilentEngine()
        engine.play()
        effectEdit(store, engine: engine, owner: .bus(busID), mode: .touch, slotID: slot.id,
                   writer: writer, apply: apply).commit(0.7)
        let lane = try #require(store.automationLanes(owner: .bus(busID)).first)
        #expect(lane.target == .effect(slot.id, "mix"))
        #expect(lane.points.last?.value == 0.7)
    }

    @Test("master fader writes the master lane only with the write toggle on")
    func masterWrites() throws {
        let store = ProjectStore()
        let engine = SilentEngine()
        engine.play()
        MixerAutomationEdits.masterVolume(store: store, engine: engine, isWriteEnabled: false,
                                          writer: writer).commit(0.8)
        #expect(store.automationLanes(owner: .master).isEmpty)
        #expect(store.project.masterVolume == 0.8)
        store.undoManager.removeAllActions()

        let edit = MixerAutomationEdits.masterVolume(store: store, engine: engine, isWriteEnabled: true,
                                                     writer: writer)
        engine.seek(to: 480)
        edit.follow(from: nil, to: 1.0)
        engine.seek(to: 960)
        edit.follow(from: 1.0, to: 2.0)
        edit.follow(from: 2.0, to: nil)
        #expect(!store.isInGesture)
        let lane = try #require(store.project.masterAutomation.first)
        #expect(lane.target == .volume)
        #expect(lane.points.map(\.value) == [0.5, 1])
        #expect(store.project.masterVolume == 2)
        store.undo()
        #expect(store.project.masterAutomation.isEmpty)
        #expect(store.project.masterVolume == 0.8)
        #expect(!store.canUndo)
    }

    @Test("master write toggle stopped is a plain edit")
    func masterStopped() {
        let store = ProjectStore()
        MixerAutomationEdits.masterVolume(store: store, engine: SilentEngine(), isWriteEnabled: true,
                                          writer: writer).commit(1.5)
        #expect(store.project.masterAutomation.isEmpty)
        #expect(store.project.masterVolume == 1.5)
    }
}
