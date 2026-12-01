import AppKit
import DAWCore
import Foundation
import Testing
@testable import DAWUI

@Suite("Mixer M3: automation write")
@MainActor
struct EditorsAutomationWriteTests {
    private func setup(mode: AutomationMode) -> (ProjectStore, SilentEngine, UUID) {
        let store = ProjectStore()
        let id = store.addTrack(kind: .audio)
        store.setAutomationMode(trackID: id, mode)
        store.undoManager.removeAllActions()
        return (store, SilentEngine(), id)
    }

    private func volumeEdit(_ writer: AutomationWriter, _ store: ProjectStore, _ engine: SilentEngine,
                            _ id: UUID) -> LiveEdit<Double> {
        let mode = store.track(id: id)?.automationMode ?? .read
        return writer.edit(store: store, engine: engine, owner: .track(id), target: .volume, mode: mode,
                           actionName: "Volume", normalize: AutomationValue.normalized(gain:)) { v in
            store.updateTrack(id: id, actionName: "Volume") { $0.volume = v }
        }
    }

    @Test("normalised values follow the contract mapping")
    func normalisation() {
        #expect(AutomationValue.normalized(gain: 1) == 0.5)
        #expect(AutomationValue.normalized(gain: 2) == 1)
        #expect(AutomationValue.normalized(gain: 5) == 1)
        #expect(AutomationValue.normalized(pan: -1) == 0)
        #expect(AutomationValue.normalized(pan: 0) == 0.5)
        #expect(AutomationValue.writes(.touch) && AutomationValue.writes(.latch))
        #expect(!AutomationValue.writes(.read) && !AutomationValue.writes(.off))
    }

    @Test("touch mode while stopped is a plain edit without lanes")
    func stoppedIsPlainEdit() {
        let (store, engine, id) = setup(mode: .touch)
        let edit = volumeEdit(AutomationWriter(), store, engine, id)
        edit.follow(from: nil, to: 0.5)
        edit.follow(from: 0.5, to: nil)
        #expect(store.track(id: id)?.volume == 0.5)
        #expect(store.automationLanes(owner: .track(id)).isEmpty)
        #expect(!store.isInGesture)
        store.undo()
        #expect(store.track(id: id)?.volume == 1)
    }

    @Test("read mode while playing does not write")
    func readModeDoesNotWrite() {
        let (store, engine, id) = setup(mode: .read)
        engine.play()
        let edit = volumeEdit(AutomationWriter(), store, engine, id)
        edit.commit(0.4)
        #expect(store.automationLanes(owner: .track(id)).isEmpty)
        #expect(store.track(id: id)?.volume == 0.4)
    }

    @Test("touch drag while playing writes a lane and undoes as one step")
    func touchWrites() throws {
        let (store, engine, id) = setup(mode: .touch)
        engine.play()
        let writer = AutomationWriter()
        let edit = volumeEdit(writer, store, engine, id)
        engine.seek(to: 960)
        edit.follow(from: nil, to: 1.0)
        engine.seek(to: 1920)
        edit.follow(from: 1.0, to: 0.5)
        edit.follow(from: 0.5, to: nil)
        #expect(!store.isInGesture)
        #expect(!writer.isLatched)
        let lane = try #require(store.automationLanes(owner: .track(id)).first)
        #expect(lane.target == .volume)
        #expect(lane.points.map(\.tick) == [960, 1920])
        #expect(lane.points.map(\.value) == [0.5, 0.25])
        #expect(store.track(id: id)?.volume == 0.5)

        store.undo()
        #expect(store.automationLanes(owner: .track(id)).isEmpty)
        #expect(store.track(id: id)?.volume == 1)
        #expect(!store.canUndo)
    }

    @Test("latch keeps writing after release until playback stops")
    func latchHoldsUntilStop() throws {
        let (store, engine, id) = setup(mode: .latch)
        engine.play()
        let writer = AutomationWriter()
        let edit = volumeEdit(writer, store, engine, id)
        engine.seek(to: 480)
        edit.follow(from: nil, to: 0.8)
        edit.follow(from: 0.8, to: nil)
        #expect(writer.isLatched)
        #expect(store.isInGesture)

        engine.seek(to: 3840)
        writer.poll()
        #expect(writer.isLatched)
        engine.stop()
        writer.poll()
        #expect(!writer.isLatched)
        #expect(!store.isInGesture)
        let lane = try #require(store.automationLanes(owner: .track(id)).first)
        #expect(lane.points.map(\.tick) == [480, 3840])
        #expect(lane.points.allSatisfy { abs($0.value - 0.4) < 1e-9 })
        store.undo()
        #expect(store.automationLanes(owner: .track(id)).isEmpty)
    }

    @Test("a new drag ends a waiting latch pass first")
    func newDragEndsLatch() {
        let (store, engine, id) = setup(mode: .latch)
        engine.play()
        let writer = AutomationWriter()
        volumeEdit(writer, store, engine, id).commit(0.6)
        #expect(writer.isLatched)
        let pan = writer.edit(store: store, engine: engine, owner: .track(id), target: .pan, mode: .read,
                              actionName: "Pan", normalize: AutomationValue.normalized(pan:)) { v in
            store.updateTrack(id: id, actionName: "Pan") { $0.pan = v }
        }
        pan.commit(0.5)
        #expect(!writer.isLatched)
        #expect(!store.isInGesture)
        #expect(store.automationLanes(owner: .track(id)).count == 1)
    }

    @Test("bus volume writes to the bus lane")
    func busWrite() throws {
        let store = ProjectStore()
        let busID = store.addBus()
        let engine = SilentEngine()
        engine.play()
        let writer = AutomationWriter()
        let edit = writer.edit(store: store, engine: engine, owner: .bus(busID), target: .volume, mode: .touch,
                               actionName: "Bus Volume", normalize: AutomationValue.normalized(gain:)) { v in
            store.updateBus(id: busID, actionName: "Bus Volume") { $0.volume = v }
        }
        edit.commit(2)
        let lane = try #require(store.automationLanes(owner: .bus(busID)).first)
        #expect(lane.points.last?.value == 1)
        #expect(store.bus(id: busID)?.volume == 2)
    }
}

@Suite("Mixer M3: routing and focus")
@MainActor
struct EditorsRoutingTests {
    @Test("output names and available send buses")
    func routingText() throws {
        let store = ProjectStore()
        let track = store.addTrack(kind: .audio)
        let a = store.addBus(name: "Verb")
        let b = store.addBus(name: "Delay")
        #expect(RoutingText.outputName(nil, buses: store.project.buses) == "마스터")
        #expect(RoutingText.outputName(a, buses: store.project.buses) == "Verb")
        store.addSend(trackID: track, busID: a)
        let t = try #require(store.track(id: track))
        #expect(RoutingText.availableSendBuses(for: t, buses: store.project.buses).map(\.id) == [b])
    }

    @Test("bus senders list tracks that send or output to it")
    func senders() {
        let store = ProjectStore()
        let t1 = store.addTrack(kind: .audio)
        let t2 = store.addTrack(kind: .instrument)
        _ = store.addTrack(kind: .audio)
        let bus = store.addBus(name: "FX")
        store.addSend(trackID: t1, busID: bus)
        store.setTrackOutput(id: t2, busID: bus)
        let names = [t1, t2].compactMap { store.track(id: $0)?.name }
        #expect(BusRouting.senders(to: bus, in: store.project) == names)
    }

    @Test("selecting a bus clears track selection; a track selection wins")
    func busFocus() {
        let store = ProjectStore()
        let track = store.addTrack(kind: .audio)
        let bus = store.addBus()
        let focus = EditorFocus()
        store.selection.trackID = track
        focus.selectBus(bus, in: store)
        #expect(store.selection.trackID == nil)
        #expect(focus.inspectedBus(in: store)?.id == bus)
        store.selection.trackID = track
        #expect(focus.inspectedBus(in: store) == nil)
        store.selection.trackID = nil
        store.removeBus(id: bus)
        #expect(focus.inspectedBus(in: store) == nil)
    }

    @Test("bus automation mode lives on the bus and undoes")
    func busModes() {
        let store = ProjectStore()
        let a = store.addBus(), b = store.addBus()
        #expect(store.bus(id: a)?.automationMode == .read)
        store.setAutomationMode(busID: a, .latch)
        #expect(store.bus(id: a)?.automationMode == .latch)
        #expect(store.bus(id: b)?.automationMode == .read)
        store.undo()
        #expect(store.bus(id: a)?.automationMode == .read)
    }

    @Test("focused slot resolves in any chain")
    func focusedSlotInChain() {
        let focus = EditorFocus()
        let slot = EffectParameterSpec.defaultSlot(kind: .gate)
        focus.effectSlotID = slot.id
        #expect(focus.focusedSlot(in: [slot])?.id == slot.id)
        #expect(focus.focusedSlot(in: []) == nil)
    }

    @Test("removing a track effect through the store drops its automation lane")
    func effectRemovalCleansLanes() throws {
        let store = ProjectStore()
        let track = store.addTrack(kind: .audio)
        store.updateTrack(id: track) { $0.effects = EffectChainEditing.adding(.chorus, to: $0.effects) }
        let slotID = try #require(store.track(id: track)?.effects.first?.id)
        store.addAutomationLane(owner: .track(track), target: .effect(slotID, "rate"))
        store.removeTrackEffect(trackID: track, slotID: slotID)
        #expect(store.track(id: track)?.effects.isEmpty == true)
        #expect(store.automationLanes(owner: .track(track)).isEmpty)
    }
}

@Suite("Inspector M3: effect rows and symbols")
@MainActor
struct EditorsEffectSymbolTests {
    @Test("every effect and automation-mode symbol exists in SF Symbols")
    func symbolsExist() {
        for kind in EffectKind.allCases {
            #expect(NSImage(systemSymbolName: kind.symbolName, accessibilityDescription: nil) != nil,
                    "missing symbol for \(kind)")
        }
        for mode in AutomationMode.allCases {
            #expect(NSImage(systemSymbolName: RoutingText.modeSymbol(mode), accessibilityDescription: nil) != nil)
        }
    }

    @Test("v3 effects match the contract table")
    func v3Rows() {
        let chorus = EffectParameterSpec.specs(for: .chorus)
        #expect(chorus.map(\.key) == ["rate", "depth", "mix"])
        #expect(chorus[0].format(normalized: 0) == "0.05 Hz")
        #expect(chorus[0].format(normalized: 1) == "5.00 Hz")
        #expect(EffectParameterSpec.format(440, unit: .hertz) == "440 Hz")
        let limiter = EffectParameterSpec.specs(for: .limiter)
        #expect(limiter.map(\.key) == ["ceiling", "release"])
        #expect(limiter[0].format(normalized: 1) == "0.0 dB")
        #expect(abs(limiter[0].value(forNormalized: 0.9) - -1.2) < 1e-9)
        let gate = EffectParameterSpec.specs(for: .gate)
        #expect(gate.map(\.key) == ["threshold", "attack", "release"])
        #expect(gate.map(\.defaultValue) == [0.4, 0.3, 0.4])
        #expect(abs(gate[2].value(forNormalized: 1) - 2000) < 1e-6)
        for kind in [EffectKind.chorus, .limiter, .gate] {
            let slot = EffectParameterSpec.defaultSlot(kind: kind)
            #expect(Set(slot.parameters.keys) == Set(EffectParameterSpec.specs(for: kind).map(\.key)))
        }
    }
}
