import AppKit
import XCTest
import DAWCore
@testable import DAWUI

/// ⌘X/⌘C/⌘V/⌘D and the focus gate that keeps those keys away from the piano roll.
@MainActor
final class ArrangeClipboardFocusTests: XCTestCase {
    typealias K = SoriSession.KeyCode

    func testRegionKeysOnlyWhileArrangeFocused() {
        for (code, expected) in [(K.x, SoriSession.KeyCommand.cut), (K.c, .copy), (K.v, .paste), (K.d, .duplicate), (K.a, .selectAll)] {
            XCTAssertEqual(SoriSession.keyCommand(keyCode: code, modifiers: .command, isArrangeFocused: true), expected)
            XCTAssertNil(SoriSession.keyCommand(keyCode: code, modifiers: .command, isArrangeFocused: false),
                         "⌘ key \(code) must pass through to the piano roll")
        }
        XCTAssertEqual(SoriSession.keyCommand(keyCode: K.delete, modifiers: [], isArrangeFocused: true), .delete)
        XCTAssertNil(SoriSession.keyCommand(keyCode: K.delete, modifiers: [], isArrangeFocused: false))
        XCTAssertNil(SoriSession.keyCommand(keyCode: K.forwardDelete, modifiers: [], isArrangeFocused: false))
        XCTAssertNil(SoriSession.keyCommand(keyCode: K.c, modifiers: [.command, .shift], isArrangeFocused: true))
    }

    func testTransportKeysWorkWithoutArrangeFocus() {
        XCTAssertEqual(SoriSession.keyCommand(keyCode: K.space, modifiers: [], isArrangeFocused: false), .togglePlay)
        XCTAssertEqual(SoriSession.keyCommand(keyCode: K.c, modifiers: [], isArrangeFocused: false), .toggleCycle)
        XCTAssertNil(SoriSession.keyCommand(keyCode: K.space, modifiers: .option, isArrangeFocused: true))
    }

    private func makeSession() -> (SoriSession, SilentEngine, [UUID]) {
        var p = Project()
        var a = Track(name: "A", kind: .instrument)
        a.regions = [Region(name: "r", start: 960, length: 1920, content: .midi(notes: [MIDINote(pitch: 60, velocity: 90, start: 0, length: 240)]))]
        let b = Track(name: "B", kind: .instrument)
        let c = Track(name: "C", kind: .audio)
        p.tracks = [a, b, c]
        let engine = SilentEngine()
        let session = SoriSession(store: ProjectStore(project: p), engine: engine, ui: ArrangeViewState())
        return (session, engine, p.tracks.map(\.id))
    }

    func testCopyPasteAtPlayheadOnSelectedTrack() {
        let (s, engine, tracks) = makeSession()
        let original = s.store.project.tracks[0].regions[0].id
        s.store.selection = Selection(trackID: tracks[0], regionIDs: [original])
        s.perform(.copy)
        XCTAssertEqual(s.store.project.tracks[0].regions.count, 1, "copy does not change the project")

        engine.seek(to: 7_777)                          // paste lands exactly at the playhead (no snap)
        s.store.selection.trackID = tracks[1]
        s.perform(.paste)
        let pasted = s.store.project.tracks[1].regions
        XCTAssertEqual(pasted.count, 1)
        XCTAssertEqual(pasted.first?.start, 7_777)
        XCTAssertNotEqual(pasted.first?.id, original)
        XCTAssertEqual(s.store.selection.regionIDs, Set(pasted.map(\.id)))
        s.store.undo()
        XCTAssertTrue(s.store.project.tracks[1].regions.isEmpty)
    }

    func testCutThenPasteAndDuplicate() {
        let (s, engine, tracks) = makeSession()
        let id = s.store.project.tracks[0].regions[0].id
        s.store.selection = Selection(trackID: tracks[0], regionIDs: [id])
        s.perform(.cut)
        XCTAssertTrue(s.store.project.tracks[0].regions.isEmpty)
        engine.seek(to: 0)
        s.perform(.paste)
        XCTAssertEqual(s.store.project.tracks[0].regions.first?.start, 0)
        s.perform(.duplicate)
        XCTAssertEqual(s.store.project.tracks[0].regions.map(\.start).sorted(), [0, 1920])
    }

    func testPasteTargetRules() {
        let (s, _, tracks) = makeSession()
        let p = s.store.project
        let clip = s.store.copyRegions(ids: [p.tracks[0].regions[0].id])
        // Selected track wins; a track of another kind refuses the paste.
        XCTAssertEqual(ArrangePaste.targetTrack(in: p, selection: Selection(trackID: tracks[1]), clipboard: clip), tracks[1])
        XCTAssertNil(ArrangePaste.targetTrack(in: p, selection: Selection(trackID: tracks[2]), clipboard: clip))
        // No track selected: the track of a selected region, else the first matching kind.
        XCTAssertEqual(ArrangePaste.targetTrack(in: p, selection: Selection(regionIDs: [p.tracks[0].regions[0].id]), clipboard: clip), tracks[0])
        XCTAssertEqual(ArrangePaste.targetTrack(in: p, selection: Selection(), clipboard: clip), tracks[0])
        XCTAssertNil(ArrangePaste.targetTrack(in: p, selection: Selection(), clipboard: RegionClipboard()))
        XCTAssertEqual(ArrangePaste.position(playhead: -5), 0)
    }

    func testDeleteFallsBackToSelectedMarker() {
        let (s, _, _) = makeSession()
        s.addMarkerAtPlayhead()
        XCTAssertEqual(s.store.project.markers.count, 1)
        s.store.selection.regionIDs = []
        s.perform(.delete)
        XCTAssertTrue(s.store.project.markers.isEmpty)
        XCTAssertNil(s.ui.selectedMarkerID)
    }
}
