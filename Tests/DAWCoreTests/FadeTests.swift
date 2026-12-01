import XCTest
@testable import DAWCore

/// At 120 BPM: 960 ticks = 0.5 s, 3840 ticks = 2 s.
@MainActor
final class FadeTests: XCTestCase {
    private func audioStore(length: Tick = 3840) -> (ProjectStore, UUID) {
        let (s, a, _) = Fixture.store()
        let r = Fixture.audio(start: 960, length: length, offset: 0)
        s.addRegion(r, toTrack: a)
        s.undoManager.removeAllActions()
        return (s, r.id)
    }

    private func fades(_ s: ProjectStore, _ id: UUID) -> (Double, Double) {
        let r = s.region(id: id)?.region
        return (r?.fadeInSeconds ?? -1, r?.fadeOutSeconds ?? -1)
    }

    // MARK: setRegionFades

    func testSetRegionFadesAndUndo() {
        let (s, id) = audioStore()
        s.setRegionFades(id: id, fadeIn: 0.5, fadeOut: 0.25)
        XCTAssertEqual(fades(s, id).0, 0.5); XCTAssertEqual(fades(s, id).1, 0.25)
        XCTAssertEqual(s.undoManager.undoActionName, "Region Fades")
        s.setRegionFades(id: id, fadeIn: 1, fadeOut: 0)
        s.undo()
        XCTAssertEqual(fades(s, id).0, 0.5)
        s.undo()
        XCTAssertEqual(fades(s, id).0, 0); XCTAssertEqual(fades(s, id).1, 0)
        XCTAssertFalse(s.canUndo)
        s.redo()
        XCTAssertEqual(fades(s, id).1, 0.25)
    }

    func testNegativeAndNonFiniteFadesBecomeZero() {
        let (s, id) = audioStore()
        s.setRegionFades(id: id, fadeIn: -1, fadeOut: 0.5)
        XCTAssertEqual(fades(s, id).0, 0); XCTAssertEqual(fades(s, id).1, 0.5)
        s.setRegionFades(id: id, fadeIn: .nan, fadeOut: .infinity)
        XCTAssertEqual(fades(s, id).0, 0); XCTAssertEqual(fades(s, id).1, 0)
    }

    func testFadesLongerThanRegionScaleProportionally() {
        let (s, id) = audioStore()   // 2 s
        s.setRegionFades(id: id, fadeIn: 3, fadeOut: 1)
        XCTAssertEqual(fades(s, id).0, 1.5, accuracy: 1e-9)
        XCTAssertEqual(fades(s, id).1, 0.5, accuracy: 1e-9)
        s.setRegionFades(id: id, fadeIn: 2, fadeOut: 0)
        XCTAssertEqual(fades(s, id).0, 2, accuracy: 1e-9)
    }

    func testSetRegionFadesIgnoresMIDIAndUnknown() {
        let (s, _, inst) = Fixture.store()
        let m = Fixture.midi(start: 0, length: 960)
        s.addRegion(m, toTrack: inst)
        s.undoManager.removeAllActions()
        s.setRegionFades(id: m.id, fadeIn: 0.1, fadeOut: 0.1)
        s.setRegionFades(id: UUID(), fadeIn: 0.1, fadeOut: 0.1)
        XCTAssertEqual(s.region(id: m.id)?.region.fadeInSeconds, 0)
        XCTAssertFalse(s.canUndo)
    }

    func testNormalizedFadesHelper() {
        XCTAssertTrue(Region.normalizedFades(fadeIn: 0, fadeOut: 0, duration: 0) == (0, 0))
        XCTAssertTrue(Region.normalizedFades(fadeIn: 1, fadeOut: 1, duration: 0) == (0, 0))
        XCTAssertTrue(Region.normalizedFades(fadeIn: 1, fadeOut: 3, duration: 2) == (0.5, 1.5))
        XCTAssertTrue(Region.normalizedFades(fadeIn: 1, fadeOut: 1, duration: .nan) == (0, 0))
    }

    // MARK: Split

    func testSplitGivesLeftTheFadeInAndRightTheFadeOut() {
        let (s, id) = audioStore()   // 960..4800, 2 s
        s.setRegionFades(id: id, fadeIn: 0.25, fadeOut: 0.75)
        s.splitRegion(id: id, at: 1920)   // left 0.5 s, right 1.5 s
        let regions = s.project.tracks[0].regions
        XCTAssertEqual(regions.count, 2)
        XCTAssertEqual(regions[0].fadeInSeconds, 0.25); XCTAssertEqual(regions[0].fadeOutSeconds, 0)
        XCTAssertEqual(regions[1].fadeInSeconds, 0); XCTAssertEqual(regions[1].fadeOutSeconds, 0.75)
        s.undo()
        XCTAssertEqual(fades(s, id).0, 0.25); XCTAssertEqual(fades(s, id).1, 0.75)
    }

    func testSplitClampsFadesToPieceLength() {
        let (s, id) = audioStore()
        s.setRegionFades(id: id, fadeIn: 1.5, fadeOut: 0.5)
        s.splitRegion(id: id, at: 1440)   // left 0.25 s, right 1.75 s
        let regions = s.project.tracks[0].regions
        XCTAssertEqual(regions[0].fadeInSeconds, 0.25, accuracy: 1e-9)
        XCTAssertEqual(regions[1].fadeOutSeconds, 0.5, accuracy: 1e-9)
        s.splitRegion(id: regions[1].id, at: 4560)  // right piece 0.125 s
        XCTAssertEqual(s.project.tracks[0].regions.last?.fadeOutSeconds ?? -1, 0.125, accuracy: 1e-9)
    }

    // MARK: Trims

    func testLeftTrimClampsFadeInFirst() {
        let (s, id) = audioStore()   // 960..4800
        s.setRegionFades(id: id, fadeIn: 1, fadeOut: 0.5)
        s.mutateRegion(id: id, actionName: "Resize Region") { r in   // the arrange UI's left-edge path
            r.start = 3840; r.length = 960                             // now 0.5 s, same end
        }
        XCTAssertEqual(fades(s, id).0, 0, accuracy: 1e-9)
        XCTAssertEqual(fades(s, id).1, 0.5, accuracy: 1e-9)
        s.undo()
        XCTAssertEqual(fades(s, id).0, 1); XCTAssertEqual(fades(s, id).1, 0.5)
    }

    func testLeftTrimViaResizeRegionClampsFadeIn() {
        let (s, id) = audioStore()
        s.setRegionFades(id: id, fadeIn: 1.5, fadeOut: 0.25)
        s.resizeRegion(id: id, start: 2880, length: 1920)   // 1 s, same end
        XCTAssertEqual(fades(s, id).0, 0.75, accuracy: 1e-9)
        XCTAssertEqual(fades(s, id).1, 0.25, accuracy: 1e-9)
    }

    func testRightTrimClampsFadeOutFirst() {
        let (s, id) = audioStore()
        s.setRegionFades(id: id, fadeIn: 0.25, fadeOut: 1.5)
        s.resizeRegion(id: id, start: 960, length: 1920)   // 1 s, same start
        XCTAssertEqual(fades(s, id).0, 0.25, accuracy: 1e-9)
        XCTAssertEqual(fades(s, id).1, 0.75, accuracy: 1e-9)
        s.resizeRegion(id: id, start: 960, length: 240)    // 0.125 s: fade-in itself must shrink
        XCTAssertEqual(fades(s, id).0, 0.125, accuracy: 1e-9)
        XCTAssertEqual(fades(s, id).1, 0, accuracy: 1e-9)
        s.undo(); s.undo()
        XCTAssertEqual(fades(s, id).1, 1.5)
    }

    func testTrimThatStillFitsKeepsFades() {
        let (s, id) = audioStore()
        s.setRegionFades(id: id, fadeIn: 0.25, fadeOut: 0.25)
        s.resizeRegion(id: id, start: 960, length: 1920)
        XCTAssertEqual(fades(s, id).0, 0.25); XCTAssertEqual(fades(s, id).1, 0.25)
    }

    func testResizeBothEdgesScalesProportionally() {
        let (s, id) = audioStore()
        s.setRegionFades(id: id, fadeIn: 1.5, fadeOut: 0.5)
        s.resizeRegion(id: id, start: 1920, length: 960)   // both edges moved, 0.5 s
        XCTAssertEqual(fades(s, id).0, 0.375, accuracy: 1e-9)
        XCTAssertEqual(fades(s, id).1, 0.125, accuracy: 1e-9)
    }

    func testMoveKeepsFades() {
        let (s, id) = audioStore()
        s.setRegionFades(id: id, fadeIn: 0.5, fadeOut: 0.5)
        s.moveRegions(ids: [id], by: 960)
        XCTAssertEqual(fades(s, id).0, 0.5); XCTAssertEqual(fades(s, id).1, 0.5)
    }

    func testOverlapTrimDropsFadeOnCutEdge() {
        let (s, a, _) = Fixture.store()
        let under = Fixture.audio(start: 0, length: 3840)
        s.addRegion(under, toTrack: a)
        s.setRegionFades(id: under.id, fadeIn: 0.25, fadeOut: 0.5)
        s.addRegion(Fixture.audio(start: 2880, length: 1920), toTrack: a)   // covers the tail
        XCTAssertEqual(fades(s, under.id).0, 0.25)
        XCTAssertEqual(fades(s, under.id).1, 0, "the cut edge has no fade")
    }

    func testDuplicateKeepsFades() {
        let (s, id) = audioStore()
        s.setRegionFades(id: id, fadeIn: 0.5, fadeOut: 0.25)
        let copy = s.duplicateRegion(id: id)!
        XCTAssertEqual(fades(s, copy).0, 0.5); XCTAssertEqual(fades(s, copy).1, 0.25)
    }
}
