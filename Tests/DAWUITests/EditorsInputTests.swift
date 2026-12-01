import DAWCore
import Foundation
import Testing
@testable import DAWUI

@Suite("Fade text")
struct FadeTextTests {
    @Test("seconds show as whole milliseconds")
    func milliseconds() {
        #expect(FadeText.milliseconds(0) == "0")
        #expect(FadeText.milliseconds(0.25) == "250")
        #expect(FadeText.milliseconds(0.0125) == "13")
        #expect(FadeText.milliseconds(-1) == "0")
        #expect(FadeText.milliseconds(.nan) == "0")
    }

    @Test("ms text parses to seconds; bad text is rejected")
    func parse() {
        #expect(FadeText.parseSeconds("250") == 0.25)
        #expect(FadeText.parseSeconds(" 250 ms ") == 0.25)
        #expect(FadeText.parseSeconds("12.5MS") == 0.0125)
        #expect(FadeText.parseSeconds("0") == 0)
        #expect(FadeText.parseSeconds("") == nil)
        #expect(FadeText.parseSeconds("abc") == nil)
        #expect(FadeText.parseSeconds("-10") == nil)
        #expect(FadeText.parseSeconds("inf") == nil)
    }

    @Test("editing one fade keeps the other and fits the edited one into the room left")
    func editKeepsOtherFade() {
        let a = FadeText.fades(setting: .fadeIn, to: 5, fadeIn: 0.1, fadeOut: 0.5, regionSeconds: 2)
        #expect(a.fadeIn == 1.5 && a.fadeOut == 0.5)
        let b = FadeText.fades(setting: .fadeOut, to: 0.3, fadeIn: 0.1, fadeOut: 0.5, regionSeconds: 2)
        #expect(b.fadeIn == 0.1 && b.fadeOut == 0.3)
        let c = FadeText.fades(setting: .fadeIn, to: 1, fadeIn: 0, fadeOut: 3, regionSeconds: 2)
        #expect(c.fadeIn == 0)
    }
}

@Suite("Region fade fields")
@MainActor
struct RegionFadeFieldTests {
    /// 120 BPM: one bar of 4/4 = 2 s.
    private func audioRegion() -> (ProjectStore, UUID) {
        let store = ProjectStore()
        let track = store.addTrack(kind: .audio)
        let region = Region(name: "Take", start: 0, length: ticksPerQuarter * 4,
                            content: .audio(file: "take.wav", offsetSeconds: 0))
        store.addRegion(region, toTrack: track)
        store.undoManager.removeAllActions()
        return (store, region.id)
    }

    @Test("ms entry reaches the store in seconds, one undo step")
    func commitsSeconds() throws {
        let (store, id) = audioRegion()
        let shown = RegionFadeFields.apply(.fadeIn, seconds: 0.25, regionID: id, store: store)
        #expect(shown == "250")
        #expect(store.region(id: id)?.region.fadeInSeconds == 0.25)
        store.undo()
        #expect(store.region(id: id)?.region.fadeInSeconds == 0)
    }

    @Test("a fade longer than the region shows the clamped stored value")
    func showsClampedValue() throws {
        let (store, id) = audioRegion()
        _ = RegionFadeFields.apply(.fadeOut, seconds: 0.5, regionID: id, store: store)
        let shown = RegionFadeFields.apply(.fadeIn, seconds: 10, regionID: id, store: store)
        #expect(shown == "1500")
        let region = try #require(store.region(id: id)?.region)
        #expect(region.fadeInSeconds == 1.5)
        #expect(region.fadeOutSeconds == 0.5)
    }

    @Test("MIDI regions keep no fades")
    func midiIgnored() {
        let store = ProjectStore()
        let track = store.addTrack(kind: .instrument)
        let region = Region(name: "M", start: 0, length: 1920, content: .midi(notes: []))
        store.addRegion(region, toTrack: track)
        #expect(RegionFadeFields.apply(.fadeIn, seconds: 0.1, regionID: region.id, store: store) == "0")
        #expect(!region.hasAudioContent)
    }
}

@Suite("Input channels")
struct InputChannelTests {
    private let device = AudioInputDevice(id: "a", name: "Interface", channelCount: 4)

    @Test("mono lists every channel 1-based")
    func mono() {
        let labels = InputChannels.options(channelCount: 3, isStereo: false).map(\.label)
        #expect(labels == ["입력 1", "입력 2", "입력 3"])
    }

    @Test("stereo lists pairs and drops a trailing odd channel")
    func stereo() {
        let options = InputChannels.options(channelCount: 5, isStereo: true)
        #expect(options.map(\.label) == ["입력 1–2", "입력 3–4"])
        #expect(options.map(\.input.firstChannel) == [0, 2])
        #expect(InputChannels.options(channelCount: 1, isStereo: true).isEmpty)
    }

    @Test("empty device list falls back to channels 1–2 without a device name")
    func fallback() {
        let info = InputChannels.device(in: [], selectedID: nil)
        #expect(info == InputDeviceInfo(name: nil, channelCount: 2))
        #expect(!info.isKnown)
        #expect(InputChannels.options(channelCount: info.channelCount, isStereo: false).map(\.label) == ["입력 1", "입력 2"])
        #expect(InputChannels.options(channelCount: info.channelCount, isStereo: true).map(\.label) == ["입력 1–2"])
    }

    @Test("device resolution: selected id, system default, unknown id, no inputs")
    func deviceResolution() {
        let other = AudioInputDevice(id: "b", name: "Mic", channelCount: 1)
        #expect(InputChannels.device(in: [device, other], selectedID: "b").channelCount == 1)
        #expect(InputChannels.device(in: [device, other], selectedID: nil).name == "Interface")
        #expect(InputChannels.device(in: [device], selectedID: "gone").isKnown == false)
        let silent = AudioInputDevice(id: "c", name: "Out", channelCount: 0)
        #expect(InputChannels.device(in: [silent], selectedID: "c").channelCount == 2)
    }

    @Test("an out-of-range current input stays listed and is marked missing")
    func outOfRange() {
        let current = TrackInput(firstChannel: 7, isStereo: false)
        let options = InputChannels.options(for: current, channelCount: 4)
        #expect(options.count == 5)
        let last = options.last
        #expect(last?.input == current)
        #expect(last?.isAvailable == false)
        #expect(last?.label == "입력 8 (장치에 없음)")
        #expect(InputChannels.options(for: TrackInput(firstChannel: 1), channelCount: 4).count == 4)
    }

    @Test("mono/stereo toggle keeps the input on existing channels")
    func toggle() {
        #expect(InputChannels.toggledStereo(TrackInput(firstChannel: 3), channelCount: 4)
                == TrackInput(firstChannel: 2, isStereo: true))
        #expect(InputChannels.toggledStereo(TrackInput(firstChannel: 4), channelCount: 5)
                == TrackInput(firstChannel: 2, isStereo: true))
        #expect(InputChannels.toggledStereo(TrackInput(firstChannel: 0), channelCount: 1)
                == TrackInput(firstChannel: 0, isStereo: false))
        #expect(InputChannels.toggledStereo(TrackInput(firstChannel: 6, isStereo: true), channelCount: 4)
                == TrackInput(firstChannel: 3, isStereo: false))
    }
}

@Suite("Input editing")
@MainActor
struct InputEditingTests {
    @Test("monitoring toggle reaches the store and undoes in one step")
    func monitoring() {
        let store = ProjectStore()
        let id = store.addTrack(kind: .audio)
        store.undoManager.removeAllActions()
        InputEditing.toggleMonitoring(store, trackID: id)
        #expect(store.track(id: id)?.isInputMonitored == true)
        InputEditing.toggleMonitoring(store, trackID: id)
        #expect(store.track(id: id)?.isInputMonitored == false)
        store.undo()
        #expect(store.track(id: id)?.isInputMonitored == true)
    }

    @Test("instrument tracks ignore input edits")
    func instrumentIgnored() {
        let store = ProjectStore()
        let id = store.addTrack(kind: .instrument)
        InputEditing.toggleMonitoring(store, trackID: id)
        InputEditing.toggleStereo(store, trackID: id, channelCount: 2)
        #expect(store.track(id: id)?.isInputMonitored == false)
        #expect(store.track(id: id)?.input == TrackInput())
    }

    @Test("stereo toggle stores the snapped pair")
    func stereo() {
        let store = ProjectStore()
        let id = store.addTrack(kind: .audio)
        store.setTrackInput(id: id, TrackInput(firstChannel: 1))
        InputEditing.toggleStereo(store, trackID: id, channelCount: 2)
        #expect(store.track(id: id)?.input == TrackInput(firstChannel: 0, isStereo: true))
    }

    @Test("strip input row shows only on record-armed audio tracks")
    func stripRowVisibility() {
        var audio = Track(name: "A", kind: .audio)
        #expect(!StripInputRow.isShown(for: audio))
        audio.isRecordArmed = true
        #expect(StripInputRow.isShown(for: audio))
        var synth = Track(name: "S", kind: .instrument)
        synth.isRecordArmed = true
        #expect(!StripInputRow.isShown(for: synth))
    }
}

@Suite("Held notes")
struct HeldNotesTests {
    @Test("note-off goes to the track the note started on")
    func releaseUsesStartTrack() {
        var held = HeldNotes()
        let a = UUID()
        #expect(held.press(pitch: 60, trackID: a) == nil)
        #expect(held.release(pitch: 60) == .init(trackID: a, pitch: 60))
        #expect(held.release(pitch: 60) == nil)
    }

    @Test("re-pressing a held pitch releases the earlier note first")
    func repress() {
        var held = HeldNotes()
        let a = UUID(), b = UUID()
        _ = held.press(pitch: 64, trackID: a)
        #expect(held.press(pitch: 64, trackID: b) == .init(trackID: a, pitch: 64))
        #expect(held.release(pitch: 64)?.trackID == b)
    }

    @Test("release all empties the ledger in pitch order")
    func releaseAll() {
        var held = HeldNotes()
        let a = UUID()
        _ = held.press(pitch: 67, trackID: a)
        _ = held.press(pitch: 60, trackID: a)
        #expect(held.releaseAll().map(\.pitch) == [60, 67])
        #expect(held.notes.isEmpty)
    }
}
