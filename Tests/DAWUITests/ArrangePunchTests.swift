import XCTest
import DAWCore
@testable import DAWUI

/// Engine stand-in that records punch calls (SilentEngine relies on the no-op default).
@MainActor
private final class PunchSpyEngine: AudioEngineControlling {
    var transport = TransportState()
    var punchCalls: [(Bool, Tick, Tick)] = []
    func load(project: Project, bundleURL: URL?) {}
    func play() { transport.isPlaying = true }
    func stop() { transport.isPlaying = false }
    func seek(to tick: Tick) { transport.position = tick }
    func setCycle(enabled: Bool, start: Tick, end: Tick) {
        transport.isCycleEnabled = enabled; transport.cycleStart = start; transport.cycleEnd = end
    }
    func setMetronome(_ on: Bool) {}
    func startRecording() throws {}
    func stopRecording() -> [UUID: Region] { [:] }
    func noteOn(trackID: UUID, pitch: UInt8, velocity: UInt8) {}
    func noteOff(trackID: UUID, pitch: UInt8) {}
    func meter(for trackID: UUID?) -> MeterLevel { MeterLevel() }
    func bounce(to url: URL, from start: Tick, to end: Tick) async throws {}
    var inputDevices: [AudioInputDevice] { [] }
    var selectedInputDeviceID: String? { nil }
    func selectInputDevice(id: String?) throws {}
    func waveformPeaks(file: String) async -> WaveformPeaks? { nil }
    func audioFileDuration(at url: URL) throws -> Double { 0 }
    func setPunch(enabled: Bool, start: Tick, end: Tick) {
        punchCalls.append((enabled, start, end))
        transport.isPunchEnabled = enabled; transport.punchStart = start; transport.punchEnd = end
    }
    // Lead: v3 members (temporary contract defaults removed after M3 merge).
    func controlChange(trackID: UUID, kind: MIDIControlEvent.Kind, value: Double) {}
    func bounce(to url: URL, from start: Tick, to end: Tick, format: ExportFormat, normalize: Bool) async throws {}
    func bounceStems(to folder: URL, trackIDs: [UUID], from start: Tick, to end: Tick,
                     format: ExportFormat) async throws -> [UUID: URL] { [:] }
}

@MainActor
final class ArrangePunchTests: XCTestCase {
    private let scale = TimelineScale(pixelsPerQuarter: 40)

    func testZones() {
        let punch = PunchRange(isEnabled: true, start: 960, end: 3_840)   // 40 … 160 px
        XCTAssertEqual(RulerPunch.zone(x: 42, y: 12, punch: punch, scale: scale), .leftEdge)
        XCTAssertEqual(RulerPunch.zone(x: 158, y: 12, punch: punch, scale: scale), .rightEdge)
        XCTAssertEqual(RulerPunch.zone(x: 100, y: 12, punch: punch, scale: scale), .body)
        XCTAssertNil(RulerPunch.zone(x: 100, y: 25, punch: punch, scale: scale), "outside the band")
        XCTAssertNil(RulerPunch.zone(x: 300, y: 12, punch: punch, scale: scale))
    }

    func testDraggingSnapsAndNeverInverts() {
        let p = Project()
        let punch = PunchRange(isEnabled: true, start: 960, end: 3_840)
        let moved = RulerPunch.dragged(punch, zone: .body, dx: 43, scale: scale, project: p, snap: .beat)
        XCTAssertEqual(moved, PunchRange(isEnabled: true, start: 1_920, end: 4_800))
        let squeezed = RulerPunch.dragged(punch, zone: .leftEdge, dx: 1_000, scale: scale, project: p, snap: .beat)
        XCTAssertEqual(squeezed.start, 3_839)
        XCTAssertEqual(RulerPunch.range(from: 80, to: 0, scale: scale, project: p, snap: .off),
                       PunchRange(isEnabled: true, start: 0, end: 1_920))
        XCTAssertNil(RulerPunch.range(from: 10, to: 12, scale: scale, project: p, snap: .bar))
    }

    func testTogglePunchUsesCycleRangeAndTellsEngine() {
        let engine = PunchSpyEngine()
        let s = SoriSession(store: ProjectStore(), engine: engine, ui: ArrangeViewState())
        s.ui.punch = PunchRange(isEnabled: false, start: 0, end: 0)
        engine.setCycle(enabled: false, start: 3_840, end: 7_680)
        s.togglePunch()
        XCTAssertEqual(s.ui.punch, PunchRange(isEnabled: true, start: 3_840, end: 7_680))
        XCTAssertEqual(engine.punchCalls.last?.0, true)
        XCTAssertEqual(engine.punchCalls.last?.1, 3_840)
        s.togglePunch()
        XCTAssertFalse(s.ui.punch.isEnabled)
        XCTAssertEqual(engine.punchCalls.last?.0, false)
    }

    func testPunchWorksWithDefaultEngineNoOp() {
        let s = SoriSession(store: ProjectStore(), engine: SilentEngine(), ui: ArrangeViewState())
        s.togglePunch()
        XCTAssertTrue(s.ui.punch.isEnabled, "UI keeps its own state even when the engine ignores punch")
    }
}
