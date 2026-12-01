import XCTest
import DAWCore
@testable import DAWUI

/// Count-in menu, input-device errors and the follow-up wiring (engine bundle URL, piano-roll notice).
@MainActor
final class ArrangeRecordingControlsTests: XCTestCase {
    func testCountInChoicesAndLabels() {
        XCTAssertEqual(CountInMenu.choices.map(CountInMenu.label), ["끔", "1마디", "2마디"])
        let store = ProjectStore()
        store.setCountIn(bars: 2)
        XCTAssertEqual(store.project.countInBars, 2)
    }

    func testInputDeviceErrorMessage() {
        let message = ArrangeViewState.message(for: EngineError.inputDeviceUnavailable("USB Mic"))
        XCTAssertTrue(message.contains("USB Mic"))
    }

    func testDoubleClickPostsDockNotificationForMIDIRegionsOnly() {
        var p = Project()
        var t = Track(name: "K", kind: .instrument)
        t.regions = [Region(name: "m", start: 0, length: 960, content: .midi(notes: []))]
        var a = Track(name: "A", kind: .audio)
        a.regions = [Region(name: "a", start: 0, length: 960, content: .audio(file: "x.wav", offsetSeconds: 0))]
        p.tracks = [t, a]
        let s = SoriSession(store: ProjectStore(project: p), engine: SilentEngine(), ui: ArrangeViewState())
        var received: [UUID] = []
        let token = NotificationCenter.default.addObserver(forName: DockView.openPianoRoll, object: nil, queue: nil) { note in
            if let id = note.object as? UUID { received.append(id) }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        s.openRegion(t.regions[0].id)
        s.openRegion(a.regions[0].id)
        XCTAssertEqual(received, [t.regions[0].id])
        XCTAssertEqual(s.ui.pianoRollRegionID, t.regions[0].id)
    }
}
