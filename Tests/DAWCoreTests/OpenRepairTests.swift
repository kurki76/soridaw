import XCTest
@testable import DAWCore

/// `ProjectStore.open` drops sends to missing buses and sends outputs to missing buses to master.
@MainActor
final class OpenRepairTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws { dir = try Fixture.tempDir() }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func open(_ json: String) throws -> ProjectStore {
        let b = dir.appendingPathComponent("\(UUID()).soridaw")
        try FileManager.default.createDirectory(at: b, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: b.appendingPathComponent("project.json"))
        return try ProjectStore.open(b)
    }

    private func trackJSON(id: UUID, sends: String, output: UUID?, automation: String) -> String {
        let out = output.map { ",\"outputBusID\":\"\($0.uuidString)\"" } ?? ""
        return """
        {"id":"\(id.uuidString)","name":"T","kind":"audio","colorIndex":0,"volume":1,"pan":0,"isMuted":false,
         "isSoloed":false,"isRecordArmed":false,"effects":[],"regions":[],"sends":[\(sends)],
         "automation":[\(automation)]\(out)}
        """
    }

    private func sendJSON(id: UUID, bus: UUID) -> String {
        "{\"id\":\"\(id.uuidString)\",\"busID\":\"\(bus.uuidString)\",\"level\":0.5,\"isPreFader\":false}"
    }

    private func laneJSON(id: UUID, target: String) -> String {
        "{\"id\":\"\(id.uuidString)\",\"target\":\(target),\"points\":[],\"isEnabled\":true}"
    }

    func testOpenDropsDanglingSendsAndResetsOutputs() throws {
        let bus = UUID(), ghost = UUID()
        let t1 = UUID(), t2 = UUID()
        let goodSend = UUID(), badSend = UUID()
        let goodLane = UUID(), badLane = UUID(), volLane = UUID()
        let track1 = trackJSON(
            id: t1,
            sends: [sendJSON(id: goodSend, bus: bus), sendJSON(id: badSend, bus: ghost)].joined(separator: ","),
            output: ghost,
            automation: [laneJSON(id: goodLane, target: "{\"sendLevel\":{\"_0\":\"\(goodSend.uuidString)\"}}"),
                         laneJSON(id: badLane, target: "{\"sendLevel\":{\"_0\":\"\(badSend.uuidString)\"}}"),
                         laneJSON(id: volLane, target: "{\"volume\":{}}")].joined(separator: ","))
        let track2 = trackJSON(id: t2, sends: "", output: bus, automation: "")
        let json = """
        {"formatVersion":1,"name":"Ext","tempoBPM":120,"timeSignature":{"numerator":4,"denominator":4},
         "sampleRate":48000,"masterVolume":1,"tracks":[\(track1),\(track2)],
         "buses":[{"id":"\(bus.uuidString)","name":"Verb","colorIndex":0,"volume":1,"pan":0,"isMuted":false,
                   "effects":[],"automation":[]}]}
        """

        let s = try open(json)

        let a = s.track(id: t1)!
        XCTAssertEqual(a.sends.map(\.id), [goodSend])
        XCTAssertEqual(a.automation.map(\.id), [goodLane, volLane], "lanes of dropped sends go too")
        XCTAssertNil(a.outputBusID, "missing bus → master")
        XCTAssertEqual(s.track(id: t2)?.outputBusID, bus, "valid output kept")
        XCTAssertFalse(s.canUndo, "repair is not an undo step")
    }

    func testOpenWithoutBusesDropsAllSends() throws {
        let t = UUID(), send = UUID()
        let json = """
        {"formatVersion":1,"name":"Ext","tempoBPM":120,"timeSignature":{"numerator":4,"denominator":4},
         "sampleRate":48000,"masterVolume":1,
         "tracks":[\(trackJSON(id: t, sends: sendJSON(id: send, bus: UUID()), output: UUID(), automation: ""))]}
        """
        let s = try open(json)
        XCTAssertEqual(s.track(id: t)?.sends, [])
        XCTAssertNil(s.track(id: t)?.outputBusID)
    }

    func testValidRoutingIsUntouched() {
        var p = Project()
        let bus = Bus(name: "B")
        p.buses = [bus]
        var t = Track(name: "T", kind: .audio)
        t.sends = [Send(busID: bus.id)]
        t.outputBusID = bus.id
        p.tracks = [t]
        XCTAssertEqual(ProjectStore.repairingBusRouting(p), p)
    }
}
