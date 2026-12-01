import DAWCore
import Foundation
import Testing
@testable import DAWUI

@Suite("LiveEdit")
@MainActor
struct LiveEditTests {
    private func storeWithTrack() -> (ProjectStore, UUID) {
        let store = ProjectStore()
        let id = store.addTrack(kind: .instrument)
        store.undoManager.removeAllActions()
        return (store, id)
    }

    private func volumeEdit(_ store: ProjectStore, _ id: UUID) -> LiveEdit<Double> {
        .store(store, "Volume") { v in store.updateTrack(id: id, actionName: "Volume") { $0.volume = v } }
    }

    @Test("drag steps reach the store live and undo as one step")
    func liveDragIsOneUndoStep() throws {
        let (store, id) = storeWithTrack()
        let original = try #require(store.track(id: id)).volume
        let edit = volumeEdit(store, id)

        edit.follow(from: nil, to: 0.5)
        #expect(store.track(id: id)?.volume == 0.5)
        #expect(store.isInGesture)
        edit.follow(from: 0.5, to: 0.3)
        #expect(store.track(id: id)?.volume == 0.3)
        edit.follow(from: 0.3, to: nil)
        #expect(!store.isInGesture)

        store.undo()
        #expect(store.track(id: id)?.volume == original)
        #expect(!store.canUndo)
    }

    @Test("commit is a single undoable step")
    func commitOnce() throws {
        let (store, id) = storeWithTrack()
        let original = try #require(store.track(id: id)).volume
        volumeEdit(store, id).commit(1.5)
        #expect(store.track(id: id)?.volume == 1.5)
        #expect(!store.isInGesture)
        store.undo()
        #expect(store.track(id: id)?.volume == original)
    }

    @Test("follow maps optional transitions to begin / change / end")
    func followTransitions() {
        var log: [String] = []
        let edit = LiveEdit<Int>(begin: { log.append("begin") },
                                 change: { log.append("change \($0)") },
                                 end: { log.append("end") })
        edit.follow(from: nil, to: nil)
        edit.follow(from: nil, to: 1)
        edit.follow(from: 1, to: 2)
        edit.follow(from: 2, to: nil)
        #expect(log == ["begin", "change 1", "change 2", "end"])
    }
}

@Suite("DockView open requests")
@MainActor
struct DockOpenRequestTests {
    @Test("soriOpenPianoRoll is accepted only for the dock's own store")
    func matchesStore() {
        let store = ProjectStore()
        let other = ProjectStore()
        let id = UUID()
        let info = [SoriNotificationKey.regionID: id]
        let mine = Notification(name: .soriOpenPianoRoll, object: store, userInfo: info)
        let theirs = Notification(name: .soriOpenPianoRoll, object: other, userInfo: info)
        let noID = Notification(name: .soriOpenPianoRoll, object: store, userInfo: nil)
        #expect(DockView.regionID(fromOpenRequest: mine, for: store) == id)
        #expect(DockView.regionID(fromOpenRequest: theirs, for: store) == nil)
        #expect(DockView.regionID(fromOpenRequest: noID, for: store) == nil)
    }
}

@Suite("Distortion parameters")
struct DistortionSpecTests {
    private func spec(_ key: String) throws -> EffectParameterSpec {
        try #require(EffectParameterSpec.specs(for: .distortion).first { $0.key == key })
    }

    @Test("rows match the ARCHITECTURE.md table in display order")
    func table() throws {
        #expect(EffectParameterSpec.specs(for: .distortion).map(\.key) == ["drive", "tone", "mix", "output"])
        let drive = try spec("drive"), tone = try spec("tone"), mix = try spec("mix"), output = try spec("output")
        #expect(drive.range == 0...40 && drive.curve == .linear && drive.defaultValue == 0.3)
        #expect(tone.range == 1000...12000 && tone.curve == .logarithmic && tone.defaultValue == 0.5)
        #expect(mix.range == 0...1 && mix.curve == .linear && mix.defaultValue == 1)
        #expect(output.range == -24...6 && output.curve == .linear && output.defaultValue == 0.8)
    }

    @Test("defaults read as expected units")
    func readouts() throws {
        #expect(try spec("drive").format(normalized: 0.3) == "+12.0 dB")
        #expect(try spec("output").format(normalized: 0.8) == "0.0 dB")
        #expect(try spec("mix").format(normalized: 1) == "100%")
        #expect(try spec("tone").format(normalized: 0).hasSuffix("kHz"))
    }
}
