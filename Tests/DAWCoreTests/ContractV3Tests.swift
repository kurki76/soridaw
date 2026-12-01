import XCTest
@testable import DAWCore

/// Lead-owned: contract v3 keeps reading v2 documents, round-trips the new fields and
/// defines the tempo map every workspace relies on.
final class ContractV3Tests: XCTestCase {
    func testTempoMapWithoutChangesMatchesV1Formula() {
        let p = Project(tempoBPM: 120)
        XCTAssertEqual(p.seconds(at: 960), 0.5, accuracy: 1e-12)
        XCTAssertEqual(p.tick(at: 0.5), 960)
        XCTAssertEqual(p.tempo(at: 123_456), 120)
    }

    func testTempoMapStepChanges() {
        var p = Project(tempoBPM: 120)
        p.tempoChanges = [TempoChange(tick: 3840 * 2, bpm: 60), TempoChange(tick: 3840, bpm: 240)] // unsorted on purpose
        XCTAssertEqual(p.tempoChanges.map(\.tick), [3840, 7680], "setter sorts")
        // bar 1 at 120 bpm = 2 s, bar 2 at 240 bpm = 1 s, then 60 bpm: one quarter = 1 s.
        XCTAssertEqual(p.seconds(at: 3840), 2, accuracy: 1e-12)
        XCTAssertEqual(p.seconds(at: 7680), 3, accuracy: 1e-12)
        XCTAssertEqual(p.seconds(at: 7680 + 960), 4, accuracy: 1e-12)
        for tick: Tick in [0, 1, 959, 3840, 5000, 7680, 9000, 100_000] {
            XCTAssertEqual(p.tick(at: p.seconds(at: tick)), tick, "round trip at \(tick)")
        }
        XCTAssertEqual(p.tempo(at: 3839), 120)
        XCTAssertEqual(p.tempo(at: 3840), 240)
        XCTAssertEqual(p.tempo(at: 9000), 60)
    }

    func testTempoChangeAtZeroReplacesInitialTempo() {
        var p = Project(tempoBPM: 120)
        p.tempoChanges = [TempoChange(tick: 0, bpm: 60)]
        XCTAssertEqual(p.seconds(at: 960), 1, accuracy: 1e-12)
        XCTAssertEqual(p.tick(at: 1), 960)
    }

    func testV2DocumentDecodesWithV3Defaults() throws {
        var v2 = Project(name: "V2")
        v2.markers = [Marker(name: "A", tick: 0)]
        var track = Track(name: "T", kind: .instrument)
        track.regions = [Region(name: "R", start: 0, length: 960, content: .midi(notes: []))]
        v2.tracks = [track]
        let json = String(decoding: try JSONEncoder().encode(v2), as: UTF8.self)
        for key in ["buses", "tempoChanges", "meterChanges", "sends", "automation", "takes", "midiControllers"] {
            XCTAssertFalse(json.contains("\"\(key)\""), "\(key) not written by default")
        }
        let decoded = try JSONDecoder().decode(Project.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.buses, [])
        XCTAssertEqual(decoded.tracks[0].automationMode, .read)
        XCTAssertNil(decoded.tracks[0].outputBusID)
        XCTAssertEqual(decoded.tracks[0].regions[0].takes, [])
    }

    func testV3FieldsRoundTrip() throws {
        var p = Project(name: "V3")
        let bus = Bus(name: "Reverb")
        p.buses = [bus]
        p.tempoChanges = [TempoChange(tick: 3840, bpm: 90)]
        p.meterChanges = [MeterChange(bar: 4, timeSignature: TimeSignature(numerator: 3, denominator: 4))]
        p.masterAutomation = [AutomationLane(target: .volume, points: [AutomationPoint(tick: 0, value: 0.5)])]
        var t = Track(name: "Vox", kind: .audio)
        let send = Send(busID: bus.id, level: 0.7, isPreFader: true)
        t.sends = [send]
        t.outputBusID = bus.id
        let slot = EffectSlot(kind: .chorus)
        t.effects = [slot]
        t.automation = [
            AutomationLane(target: .sendLevel(send.id), points: [AutomationPoint(tick: 0, value: 0.2, curve: .hold)]),
            AutomationLane(target: .effect(slot.id, "mix"), points: [AutomationPoint(tick: 960, value: 1)]),
        ]
        t.automationMode = .latch
        let takeA = Take(name: "A", content: .audio(file: "a.wav", offsetSeconds: 0))
        let takeB = Take(name: "B", content: .audio(file: "b.wav", offsetSeconds: 0))
        var r = Region(name: "Comp", start: 0, length: 3840, content: takeA.content)
        r.takes = [takeA, takeB]
        r.compSegments = [CompSegment(start: 0, length: 1920, takeID: takeA.id),
                          CompSegment(start: 1920, length: 1920, takeID: takeB.id)]
        t.regions = [r]
        var synth = Track(name: "Keys", kind: .instrument)
        var m = Region(name: "M", start: 0, length: 960, content: .midi(notes: []))
        m.midiControllers = [MIDIControlEvent(tick: 0, kind: .controlChange(64), value: 1),
                             MIDIControlEvent(tick: 480, kind: .pitchBend, value: -0.5)]
        synth.regions = [m]
        p.tracks = [t, synth]

        let decoded = try JSONDecoder().decode(Project.self, from: try JSONEncoder().encode(p))
        XCTAssertEqual(decoded, p)
    }

    func testBusAutomationModeIsOptionalInJSON() throws {
        let legacy = #"{"id":"6F1C1B0E-1D53-4C39-9E7E-3C2C33C1A009","name":"FX","colorIndex":0,"volume":1,"pan":0,"isMuted":false,"effects":[],"automation":[]}"#
        var bus = try JSONDecoder().decode(Bus.self, from: Data(legacy.utf8))
        XCTAssertEqual(bus.automationMode, .read)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(bus), as: UTF8.self).contains("automationMode"))
        bus.automationMode = .touch
        XCTAssertEqual(try JSONDecoder().decode(Bus.self, from: try JSONEncoder().encode(bus)).automationMode, .touch)
    }

    func testV32PunchAndTakeControllers() throws {
        var p = Project()
        XCTAssertEqual(p.punch, PunchSettings())
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(p), as: UTF8.self).contains("punch"))
        p.punch = PunchSettings(isEnabled: true, start: 960, end: 1920)
        var take = Take(name: "T", content: .midi(notes: []))
        take.midiControllers = [MIDIControlEvent(tick: 0, kind: .controlChange(64), value: 1)]
        var t = Track(name: "K", kind: .instrument)
        var r = Region(name: "R", start: 0, length: 960, content: take.content)
        r.takes = [take]
        t.regions = [r]
        p.tracks = [t]
        let decoded = try JSONDecoder().decode(Project.self, from: try JSONEncoder().encode(p))
        XCTAssertEqual(decoded, p)
        XCTAssertEqual(decoded.tracks[0].regions[0].takes[0].midiControllers.count, 1)
    }

    func testAutomationInterpolation() {
        var lane = AutomationLane(target: .volume)
        XCTAssertNil(lane.value(at: 0))
        lane.points = [AutomationPoint(tick: 100, value: 0.2),
                       AutomationPoint(tick: 200, value: 0.6, curve: .hold),
                       AutomationPoint(tick: 300, value: 1.0),
                       AutomationPoint(tick: 300, value: 0.0)] // jump at the same tick
        XCTAssertEqual(lane.value(at: 0), 0.2)
        XCTAssertEqual(lane.value(at: 150)!, 0.4, accuracy: 1e-12)
        XCTAssertEqual(lane.value(at: 250), 0.6, "hold keeps the earlier value")
        XCTAssertEqual(lane.value(at: 300), 0.0, "last point at a tick wins")
        XCTAssertEqual(lane.value(at: 10_000), 0.0)
    }

    @MainActor func testSilentEngineHasPunchDefaults() async throws {
        let engine = SilentEngine()
        XCTAssertFalse(engine.transport.isPunchEnabled)
        engine.setPunch(enabled: true, start: 0, end: 960) // default no-op until implemented
        engine.controlChange(trackID: UUID(), kind: .pitchBend, value: 0)
        XCTAssertEqual(ExportFormat.m4a(kilobitsPerSecond: 256).fileExtension, "m4a")
    }
}
