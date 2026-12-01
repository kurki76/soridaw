import XCTest
import DAWCore
@testable import DAWUI

/// Export dialog settings and the engine calls behind them.
@MainActor
final class ArrangeExportTests: XCTestCase {
    private func project() -> Project {
        var p = Project()
        var a = Track(name: "A", kind: .audio), b = Track(name: "B", kind: .instrument)
        a.regions = [Region(name: "r", start: 0, length: 3_840 * 4, content: .audio(file: "a.wav", offsetSeconds: 0))]
        b.regions = [Region(name: "m", start: 3_840, length: 3_840, content: .midi(notes: []))]
        p.tracks = [a, b]
        return p
    }

    func testFormatsMapToContract() {
        XCTAssertEqual(ExportSettings.FormatChoice.wav16.format, .wav(bitDepth: 16))
        XCTAssertEqual(ExportSettings.FormatChoice.wav32f.format, .wav(bitDepth: 32))
        XCTAssertEqual(ExportSettings.FormatChoice.aiff24.format, .aiff(bitDepth: 24))
        XCTAssertEqual(ExportSettings.FormatChoice.m4a.format.fileExtension, "m4a")
        XCTAssertEqual(ExportSettings().format, .wav24)
    }

    func testDefaultsAndRanges() {
        let p = project()
        var t = TransportState()
        var s = ExportSettings(project: p, transport: t)
        XCTAssertEqual(s.range, .song)
        XCTAssertEqual(s.stemTrackIDs.count, 2)
        XCTAssertEqual(s.toBar, 5)
        XCTAssertEqual(s.ticks(project: p, transport: t, punch: PunchRange())?.end, 3_840 * 4)

        t.isCycleEnabled = true; t.cycleStart = 3_840; t.cycleEnd = 7_680
        s = ExportSettings(project: p, transport: t)
        XCTAssertEqual(s.range, .cycle)
        XCTAssertEqual(s.ticks(project: p, transport: t, punch: PunchRange())?.start, 3_840)

        s.range = .punch
        XCTAssertEqual(s.ticks(project: p, transport: t, punch: PunchRange(isEnabled: true, start: 960, end: 1_920))?.end, 1_920)
        XCTAssertNil(s.ticks(project: p, transport: t, punch: PunchRange(isEnabled: true, start: 0, end: 0)))

        s.range = .bars; s.fromBar = 2; s.toBar = 4
        let r = s.ticks(project: p, transport: t, punch: PunchRange())
        XCTAssertEqual(r?.start, 3_840); XCTAssertEqual(r?.end, 3_840 * 3)
    }

    func testProblems() {
        let p = project()
        var s = ExportSettings(project: p, transport: TransportState())
        XCTAssertNil(s.problem(project: p, transport: TransportState(), punch: PunchRange()))
        s.stems = true; s.stemTrackIDs = []
        XCTAssertNotNil(s.problem(project: p, transport: TransportState(), punch: PunchRange()))
        s.stemTrackIDs = [p.tracks[1].id, UUID()]
        XCTAssertEqual(s.stemTracks(in: p), [p.tracks[1].id])
        XCTAssertNotNil(ExportSettings().problem(project: Project(), transport: TransportState(), punch: PunchRange()), "empty song")
    }

    func testRenderUsesEngineAndSurfacesUnsupportedFormats() async throws {
        let engine = SilentEngine()
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("x.wav")
        try await SoriSession.render(engine: engine, to: url, range: (0, 960), format: .wav(bitDepth: 24), normalize: false, stems: nil)
        do {
            try await SoriSession.render(engine: engine, to: url, range: (0, 960), format: .m4a(kilobitsPerSecond: 256), normalize: false, stems: nil)
            XCTFail("default engine does not encode m4a yet")
        } catch let EngineError.renderFailed(reason) {
            XCTAssertTrue(ArrangeViewState.message(for: EngineError.renderFailed(reason)).contains(reason))
        }
        do {
            try await SoriSession.render(engine: engine, to: url, range: (0, 960), format: .caf, normalize: false, stems: [UUID()])
            XCTFail("default engine throws for stems")
        } catch {}
    }

    func testBounceOpensTheExportDialog() {
        let s = SoriSession(store: ProjectStore(), engine: SilentEngine(), ui: ArrangeViewState())
        s.bounce()
        XCTAssertTrue(s.ui.isExportPresented)
    }
}
