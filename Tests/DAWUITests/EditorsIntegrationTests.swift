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
