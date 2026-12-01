import DAWCore
@testable import SoriDAW
import XCTest

final class MIDIInputTests: XCTestCase {
    /// UMP MIDI 1.0 channel-voice word: type 2, group 0, status, data1, data2.
    private func word(_ status: UInt32, _ data1: UInt32, _ data2: UInt32) -> UInt32 {
        0x2000_0000 | status << 16 | data1 << 8 | data2
    }

    func testNoteOnOffParsing() {
        XCTAssertEqual(MIDIMessageParser.message(fromWord: word(0x90, 60, 100)), .on(pitch: 60, velocity: 100))
        XCTAssertEqual(MIDIMessageParser.message(fromWord: word(0x93, 64, 1)), .on(pitch: 64, velocity: 1))
        XCTAssertEqual(MIDIMessageParser.message(fromWord: word(0x80, 60, 40)), .off(pitch: 60))
        XCTAssertEqual(MIDIMessageParser.message(fromWord: word(0x90, 60, 0)), .off(pitch: 60), "velocity 0 = note off")
    }

    func testIgnoresOtherMessages() {
        XCTAssertNil(MIDIMessageParser.message(fromWord: word(0xB0, 64, 127)), "control change")
        XCTAssertNil(MIDIMessageParser.message(fromWord: word(0xE0, 0, 64)), "pitch bend")
        XCTAssertNil(MIDIMessageParser.message(fromWord: 0x1000_0000), "system message type")
        XCTAssertNil(MIDIMessageParser.message(fromWord: 0x4090_3C00), "MIDI 2.0 type")
    }

    @MainActor func testTargetTrackPrefersSelectionThenArmedThenFirst() {
        var project = Project()
        let audio = Track(name: "Vox", kind: .audio)
        let synthA = Track(name: "A", kind: .instrument)
        var synthB = Track(name: "B", kind: .instrument)
        synthB.isRecordArmed = true
        project.tracks = [audio, synthA, synthB]
        let store = ProjectStore(project: project)

        XCTAssertEqual(MIDITargetTrack.resolve(in: store), synthB.id, "armed instrument")
        store.selection.trackID = synthA.id
        XCTAssertEqual(MIDITargetTrack.resolve(in: store), synthA.id, "selected instrument")
        store.selection.trackID = audio.id
        XCTAssertEqual(MIDITargetTrack.resolve(in: store), synthB.id, "audio selection is ignored")
        XCTAssertNil(MIDITargetTrack.resolve(in: ProjectStore(project: Project())), "no instrument tracks")
    }
}
