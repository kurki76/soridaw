import DAWCore
import Foundation
import Testing
@testable import DAWUI

@Suite("Piano roll: controller lane")
@MainActor
struct EditorsControllerLaneTests {
    private let cc1 = MIDIControlEvent.Kind.controlChange(1)

    @Test("presets include CC 1/7/10/11/64, pitch bend and channel pressure")
    func presets() {
        let ccs = ControllerLane.presets.compactMap { k -> UInt8? in
            if case let .controlChange(n) = k { return n } else { return nil }
        }
        #expect(ccs == [1, 7, 10, 11, 64])
        #expect(ControllerLane.presets.contains(.pitchBend))
        #expect(ControllerLane.presets.contains(.channelPressure))
        #expect(ControllerLane.name(.controlChange(64)) == "CC64 서스테인")
        #expect(ControllerLane.name(.controlChange(74)) == "CC74")
        #expect(ControllerLane.shortName(.velocity) == "세기")
        #expect(ControllerLane.shortName(.controller(.pitchBend)) == "벤드")
    }

    @Test("y maps to the kind's range; pitch bend is centred")
    func valueMapping() {
        #expect(ControllerLane.value(atY: 0, height: 100, kind: cc1) == 1)
        #expect(ControllerLane.value(atY: 100, height: 100, kind: cc1) == 0)
        #expect(ControllerLane.value(atY: 0, height: 100, kind: .pitchBend) == 1)
        #expect(ControllerLane.value(atY: 100, height: 100, kind: .pitchBend) == -1)
        #expect(ControllerLane.value(atY: 50, height: 100, kind: .pitchBend) == 0)
        #expect(ControllerLane.y(forValue: 0, height: 100, kind: .pitchBend) == 50)
        #expect(ControllerLane.y(forValue: 1, height: 100, kind: cc1) == 0)
        // Quantised to MIDI steps.
        let v = ControllerLane.value(atY: 33, height: 100, kind: cc1)
        #expect((v * 127).rounded() == v * 127)
    }

    @Test("display values")
    func formatting() {
        #expect(ControllerLane.format(1, kind: cc1) == "127")
        #expect(ControllerLane.format(0, kind: .channelPressure) == "0")
        #expect(ControllerLane.format(0, kind: .pitchBend) == "0")
        #expect(ControllerLane.format(1, kind: .pitchBend) == "+8191")
        #expect(ControllerLane.format(-1, kind: .pitchBend) == "-8192")
    }

    @Test("painting a line fills each step with interpolated values and keeps other kinds")
    func paintLine() {
        let other = MIDIControlEvent(tick: 120, kind: .pitchBend, value: 0.5)
        let old = MIDIControlEvent(tick: 60, kind: cc1, value: 0.9)
        let result = ControllerLane.painting([other, old], kind: cc1, from: (0, 0), to: (240, 1), step: 60)
        let painted = ControllerLane.events(result, of: cc1)
        #expect(painted.map(\.tick) == [0, 60, 120, 180, 240])
        #expect(painted.first?.value == 0)
        #expect(painted.last?.value == 1)
        #expect(painted.map(\.value) == painted.map(\.value).sorted())
        #expect(result.contains(other))
        #expect(!result.contains(old))
    }

    @Test("a single sample replaces only its step; reversed drags work")
    func paintPoint() {
        let keep = MIDIControlEvent(tick: 300, kind: cc1, value: 0.2)
        let result = ControllerLane.painting([keep], kind: cc1, from: (130, 0.5), to: (130, 0.5), step: 60)
        #expect(ControllerLane.events(result, of: cc1).map(\.tick) == [120, 300])
        let reversed = ControllerLane.painting([], kind: cc1, from: (240, 1), to: (0, 0), step: 120)
        #expect(reversed.map(\.tick) == [0, 120, 240])
        #expect(reversed.first?.value == 0)
    }

    @Test("erasing removes only the kind inside the range")
    func erase() {
        let events = [
            MIDIControlEvent(tick: 0, kind: cc1, value: 0.1),
            MIDIControlEvent(tick: 100, kind: cc1, value: 0.2),
            MIDIControlEvent(tick: 100, kind: .channelPressure, value: 0.3),
            MIDIControlEvent(tick: 400, kind: cc1, value: 0.4),
        ]
        let result = ControllerLane.erasing(events, kind: cc1, in: 50...300)
        #expect(result.map(\.tick) == [0, 100, 400])
        #expect(result.contains { $0.kind == .channelPressure })
    }

    @Test("used kinds keep first-use order")
    func usedKinds() {
        let events = [
            MIDIControlEvent(tick: 50, kind: .controlChange(74), value: 0.1),
            MIDIControlEvent(tick: 10, kind: .pitchBend, value: 0),
            MIDIControlEvent(tick: 60, kind: .controlChange(74), value: 0.2),
        ]
        #expect(ControllerLane.usedKinds(in: events) == [.pitchBend, .controlChange(74)])
    }

    @Test("committing a lane edit replaces only that kind in the region (one undo step)")
    func commitThroughStore() throws {
        let store = ProjectStore()
        let track = store.addTrack(kind: .instrument)
        let region = Region(name: "R", start: 0, length: 3840, content: .midi(notes: []))
        store.addRegion(region, toTrack: track)
        let bend = MIDIControlEvent(tick: 0, kind: .pitchBend, value: 0.25)
        store.setControllers([bend], inRegion: region.id)
        store.undoManager.removeAllActions()

        let current = try #require(store.region(id: region.id)).region.midiControllers
        let edited = ControllerLane.painting(current, kind: cc1, from: (0, 0), to: (240, 1), step: 120)
        store.setControllers(edited, inRegion: region.id, kind: cc1)
        let after = try #require(store.region(id: region.id)).region.midiControllers
        #expect(ControllerLane.events(after, of: cc1).count == 3)
        #expect(after.contains(bend))
        store.undo()
        #expect(store.region(id: region.id)?.region.midiControllers == [bend])
    }
}
