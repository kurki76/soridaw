import XCTest
@testable import DAWCore

/// Pieces of a comped region that lie entirely in a comp gap are muted (they keep their takes).
@MainActor
final class CompGapTests: XCTestCase {
    /// Audio region 3840..<7680 with takes a, b and comp [0, 960) a + [2880, 3840) b (gap in between).
    private func gapped() -> (ProjectStore, UUID, Region, [UUID]) {
        let (s, audio, _) = Fixture.store()
        let r = Fixture.audio(start: 3840, length: 3840, file: "a.wav")
        s.addRegion(r, toTrack: audio)
        let b = s.addTake(regionID: r.id, Take(name: "", content: .audio(file: "b.wav", offsetSeconds: 0)))!
        let a = s.region(id: r.id)!.region.takes[0].id
        s.setCompSegments(regionID: r.id, [CompSegment(start: 0, length: 960, takeID: a),
                                           CompSegment(start: 2880, length: 960, takeID: b)])
        s.undoManager.removeAllActions()
        return (s, audio, r, [a, b])
    }

    private func regions(_ s: ProjectStore, _ track: UUID) -> [Region] {
        s.track(id: track)!.regions.sorted { $0.start < $1.start }
    }

    func testSplitPieceInsideGapIsMutedAndKeepsTakes() {
        let (s, audio, r, ids) = gapped()
        s.splitRegion(id: r.id, at: 3840 + 1200)
        let right = regions(s, audio)[1]
        s.splitRegion(id: right.id, at: 3840 + 2400)
        let pieces = regions(s, audio)
        XCTAssertEqual(pieces.count, 3)
        XCTAssertEqual(pieces.map(\.isMuted), [false, true, false])
        XCTAssertEqual(pieces[1].compSegments, [])
        XCTAssertEqual(pieces[1].takes.map(\.id), ids, "takes kept for re-comping")
        XCTAssertEqual(pieces[0].compSegments, [CompSegment(start: 0, length: 960, takeID: ids[0])])
        XCTAssertEqual(pieces[2].compSegments, [CompSegment(start: 480, length: 960, takeID: ids[1])])
        s.undo()
        XCTAssertEqual(regions(s, audio).map(\.isMuted), [false, false])
    }

    func testSplitInsideGapMutesOnlyTheGapOnlyPiece() {
        let (s, audio, r, _) = gapped()
        s.splitRegion(id: r.id, at: 3840 + 960)  // right piece still reaches take b
        XCTAssertEqual(regions(s, audio).map(\.isMuted), [false, false])
        s.splitRegion(id: regions(s, audio)[1].id, at: 3840 + 2880)
        XCTAssertEqual(regions(s, audio).map(\.isMuted), [false, true, false])
    }

    func testTrimIntoGapMutes() {
        let (s, audio, r, _) = gapped()
        s.trimRegion(id: r.id, start: 3840 + 1000, end: 3840 + 2000)
        let trimmed = s.region(id: r.id)!.region
        XCTAssertTrue(trimmed.isMuted)
        XCTAssertEqual(trimmed.compSegments, [])
        XCTAssertEqual(trimmed.takes.count, 2)
        s.undo()
        XCTAssertFalse(s.region(id: r.id)!.region.isMuted)
        _ = audio
    }

    func testResizeShorterThanFirstSegmentMutes() {
        let (s, _, r, ids) = gapped()
        s.setCompSegments(regionID: r.id, [CompSegment(start: 2880, length: 960, takeID: ids[1])])
        s.resizeRegion(id: r.id, start: r.start, length: 2000)
        XCTAssertTrue(s.region(id: r.id)!.region.isMuted)
        s.undo()
        XCTAssertFalse(s.region(id: r.id)!.region.isMuted)
    }

    func testOverlapTrimLeavingGapPieceMutes() {
        let (s, audio, r, _) = gapped()
        // Covers everything except [1000, 2000) of the comped region.
        s.addRegion(Fixture.audio(start: 3840, length: 1000, file: "x.wav"), toTrack: audio)
        s.addRegion(Fixture.audio(start: 3840 + 2000, length: 1840, file: "y.wav"), toTrack: audio)
        let left = s.region(id: r.id)!.region
        XCTAssertEqual(left.start, 3840 + 1000)
        XCTAssertTrue(left.isMuted)
    }

    func testRegionWithoutTakesIsNeverMutedBySplit() {
        let (s, audio, _) = Fixture.store()
        let r = Fixture.audio(start: 0, length: 1920)
        s.addRegion(r, toTrack: audio)
        s.splitRegion(id: r.id, at: 960)
        XCTAssertEqual(regions(s, audio).map(\.isMuted), [false, false])
    }

    func testActiveTakePiecesStayUnmuted() {
        let (s, audio, _) = Fixture.store()
        let r = Fixture.audio(start: 0, length: 1920)
        s.addRegion(r, toTrack: audio)
        s.addTake(regionID: r.id, Take(name: "", content: .audio(file: "b.wav", offsetSeconds: 0)))
        s.splitRegion(id: r.id, at: 960)
        XCTAssertEqual(regions(s, audio).map(\.isMuted), [false, false])
        XCTAssertTrue(regions(s, audio).allSatisfy { $0.activeTakeID != nil })
    }
}
