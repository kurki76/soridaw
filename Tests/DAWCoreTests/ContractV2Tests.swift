import XCTest
@testable import DAWCore

/// Lead-owned: contract v2 must keep reading v1 documents and round-trip the new fields.
final class ContractV2Tests: XCTestCase {
    private let v1JSON = """
    {"formatVersion":1,"name":"Old","tempoBPM":100,"timeSignature":{"numerator":3,"denominator":4},
     "sampleRate":48000,"masterVolume":1,
     "tracks":[{"id":"6F1C1B0E-1D53-4C39-9E7E-3C2C33C1A001","name":"Gtr","kind":"audio","colorIndex":2,
       "volume":1,"pan":0,"isMuted":false,"isSoloed":false,"isRecordArmed":true,"effects":[],
       "regions":[{"id":"6F1C1B0E-1D53-4C39-9E7E-3C2C33C1A002","name":"Take","start":0,"length":3840,
         "isMuted":false,"content":{"audio":{"file":"take.wav","offsetSeconds":0}}}]}]}
    """

    func testV1DocumentDecodesWithV2Defaults() throws {
        let project = try JSONDecoder().decode(Project.self, from: Data(v1JSON.utf8))
        XCTAssertEqual(project.name, "Old")
        XCTAssertEqual(project.markers, [])
        XCTAssertEqual(project.countInBars, 0)
        let track = try XCTUnwrap(project.tracks.first)
        XCTAssertEqual(track.input, TrackInput())
        XCTAssertFalse(track.isInputMonitored)
        let region = try XCTUnwrap(track.regions.first)
        XCTAssertEqual(region.fadeInSeconds, 0)
        XCTAssertEqual(region.fadeOutSeconds, 0)
    }

    func testV2FieldsRoundTripWithDocumentedKeys() throws {
        var project = Project(name: "New")
        project.markers = [Marker(name: "Verse", tick: 3840)]
        project.countInBars = 9 // clamped to 4
        var track = Track(name: "Gtr", kind: .audio)
        track.input = TrackInput(firstChannel: 1, isStereo: true)
        track.isInputMonitored = true
        var region = Region(name: "Take", start: 0, length: 960, content: .audio(file: "a.wav", offsetSeconds: 0))
        region.fadeInSeconds = 0.05
        region.fadeOutSeconds = 0.2
        track.regions = [region]
        track.effects = [EffectSlot(kind: .distortion)]
        project.tracks = [track]

        let data = try JSONEncoder().encode(project)
        let json = String(decoding: data, as: UTF8.self)
        for key in ["\"markers\"", "\"countInBars\"", "\"input\"", "\"isInputMonitored\"",
                    "\"fadeInSeconds\"", "\"fadeOutSeconds\"", "\"distortion\""] {
            XCTAssertTrue(json.contains(key), "missing \(key)")
        }
        let decoded = try JSONDecoder().decode(Project.self, from: data)
        XCTAssertEqual(decoded, project)
        XCTAssertEqual(decoded.countInBars, 4)
    }

    func testDefaultsAreNotWritten() throws {
        let json = String(decoding: try JSONEncoder().encode(Project()), as: UTF8.self)
        XCTAssertFalse(json.contains("markers"))
        XCTAssertFalse(json.contains("countInBars"))
    }

    @MainActor func testSilentEngineHasV2Defaults() async {
        let engine = SilentEngine()
        XCTAssertEqual(engine.inputDevices, [])
        XCTAssertNil(engine.selectedInputDeviceID)
        XCTAssertNoThrow(try engine.selectInputDevice(id: nil))
        let peaks = await engine.waveformPeaks(file: "x.wav")
        XCTAssertNil(peaks)
        XCTAssertFalse(engine.transport.isCountingIn)
    }
}
