import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

final class RecordingMathTests: XCTestCase {
    private let tempo = TempoMap(sampleRate: 48_000, tempoBPM: 120)

    func testAudioRegionTrimsPreRollAndLatency() throws {
        // Input began 0.1 s (4800 samples) before the record position.
        let region = try XCTUnwrap(RecordingMath.audioRegion(
            name: "Vox", storedName: "take.wav", frames: 48_000 + 4_800, fileSampleRate: 48_000,
            inputStart: 96_000 - 4_800, recordStart: 96_000, tempo: tempo))
        XCTAssertEqual(region.start, ticksPerQuarter * 4)
        XCTAssertEqual(region.length, ticksPerQuarter * 2)
        guard case let .audio(file, offset) = region.content else { return XCTFail() }
        XCTAssertEqual(file, "take.wav")
        XCTAssertEqual(offset, 0.1, accuracy: 1e-9)
    }

    func testAudioRegionStartsLateWhenInputStartsLate() throws {
        let region = try XCTUnwrap(RecordingMath.audioRegion(
            name: "Vox", storedName: "t.wav", frames: 24_000, fileSampleRate: 48_000,
            inputStart: 24_000, recordStart: 0, tempo: tempo))
        XCTAssertEqual(region.start, ticksPerQuarter)
        XCTAssertEqual(region.length, ticksPerQuarter)
    }

    func testEmptyTakeMakesNoRegion() {
        XCTAssertNil(RecordingMath.audioRegion(name: "V", storedName: "t.wav", frames: 100, fileSampleRate: 48_000,
                                               inputStart: 0, recordStart: 4_800, tempo: tempo))
        XCTAssertNil(RecordingMath.midiRegion(name: "S", take: MIDITake(trackID: UUID()), recordStart: 0, recordEnd: 960))
    }

    func testMIDITakeBuildsRelativeNotes() throws {
        var take = MIDITake(trackID: UUID())
        take.noteOn(pitch: 60, velocity: 90, at: 1_000)
        take.noteOff(pitch: 60, at: 1_480)
        take.noteOn(pitch: 64, velocity: 80, at: 1_200)
        take.closeAll(at: 2_000)
        let region = try XCTUnwrap(RecordingMath.midiRegion(name: "S", take: take, recordStart: 960, recordEnd: 2_000))
        XCTAssertEqual(region.start, 960)
        XCTAssertEqual(region.length, 1_040)
        guard case let .midi(notes) = region.content else { return XCTFail() }
        XCTAssertEqual(notes.map(\.pitch), [60, 64])
        XCTAssertEqual(notes.map(\.start), [40, 240])
        XCTAssertEqual(notes.map(\.length), [480, 800])
        XCTAssertEqual(notes.first?.velocity, 90)
    }

    func testHostTimeMapping() {
        let stamp: (sample: Int64, hostTime: UInt64) = (10_000, AVAudioTimeHost.ticks(forSeconds: 5))
        let later = AVAudioTimeHost.ticks(forSeconds: 5.5)
        XCTAssertEqual(RecordingMath.engineTime(ofHostTime: later, stamp: stamp, sampleRate: 48_000), 34_000)
    }

    func testFileNamesAreSafe() {
        let name = RecordingMath.fileName(trackName: "Lead / Vox:1")
        XCTAssertTrue(name.hasPrefix("Take-Lead___Vox_1-"))
        XCTAssertTrue(name.hasSuffix(".wav"))
        XCTAssertFalse(name.contains("/"))
    }
}
