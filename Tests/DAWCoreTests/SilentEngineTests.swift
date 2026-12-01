import XCTest
@testable import DAWCore

@MainActor
final class SilentEngineTests: XCTestCase {
    func testTransportStateChanges() async throws {
        let e = SilentEngine()
        XCTAssertEqual(e.transport, TransportState())
        e.load(project: Project(), bundleURL: nil)
        e.play(); XCTAssertTrue(e.transport.isPlaying)
        e.seek(to: -5); XCTAssertEqual(e.transport.position, 0)
        e.seek(to: 960); XCTAssertEqual(e.transport.position, 960)
        e.setCycle(enabled: true, start: 10, end: 20)
        XCTAssertTrue(e.transport.isCycleEnabled)
        XCTAssertEqual(e.transport.cycleStart, 10); XCTAssertEqual(e.transport.cycleEnd, 20)
        e.setMetronome(true); XCTAssertTrue(e.transport.isMetronomeOn)
        try e.startRecording(); XCTAssertTrue(e.transport.isRecording)
        XCTAssertTrue(e.stopRecording().isEmpty)
        XCTAssertFalse(e.transport.isRecording); XCTAssertFalse(e.transport.isPlaying)
        e.noteOn(trackID: UUID(), pitch: 60, velocity: 100)
        e.noteOff(trackID: UUID(), pitch: 60)
        XCTAssertEqual(e.meter(for: nil), MeterLevel())
        try await e.bounce(to: URL(fileURLWithPath: "/dev/null"), from: 0, to: 960)
    }

    func testStoreDrivesEngineThroughOnChange() {
        let store = ProjectStore()
        var loads = 0
        store.onChange = { _ in loads += 1 }
        store.addTrack(kind: .instrument)
        store.setTempo(90)
        XCTAssertEqual(loads, 2)
    }
}
