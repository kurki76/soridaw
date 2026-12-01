import XCTest
@testable import DAWCore

final class ModelsTests: XCTestCase {
    func testTickSecondRoundTrip() {
        let p = Project(tempoBPM: 120)
        XCTAssertEqual(p.seconds(at: ticksPerQuarter * 2), 1.0, accuracy: 1e-9)
        XCTAssertEqual(p.tick(at: 1.0), ticksPerQuarter * 2)
    }
    func testProjectCodableRoundTrip() throws {
        var p = Project(name: "T")
        var t = Track(name: "Keys", kind: .instrument)
        t.regions = [Region(name: "R", start: 0, length: 960, content: .midi(notes: [MIDINote(pitch: 60, start: 0, length: 480)]))]
        p.tracks = [t]
        let data = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: data), p)
    }
}
