import XCTest
@testable import DAWCore

final class TimeGridTests: XCTestCase {
    func testGridTicks() {
        XCTAssertEqual(Grid.whole.ticks, 3840)
        XCTAssertEqual(Grid.half.ticks, 1920)
        XCTAssertEqual(Grid.quarter.ticks, 960)
        XCTAssertEqual(Grid.eighth.ticks, 480)
        XCTAssertEqual(Grid.sixteenth.ticks, 240)
        XCTAssertEqual(Grid.thirtySecond.ticks, 120)
        XCTAssertEqual(Grid.wholeTriplet.ticks, 2560)
        XCTAssertEqual(Grid.halfTriplet.ticks, 1280)
        XCTAssertEqual(Grid.quarterTriplet.ticks, 640)
        XCTAssertEqual(Grid.eighthTriplet.ticks, 320)
        XCTAssertEqual(Grid.sixteenthTriplet.ticks, 160)
        XCTAssertEqual(Grid.thirtySecondTriplet.ticks, 80)
    }

    func testGridGroupsAndLabels() {
        XCTAssertEqual(Grid.allCases.count, 12)
        XCTAssertEqual(Set(Grid.straight).union(Grid.triplets), Set(Grid.allCases))
        XCTAssertTrue(Grid.straight.allSatisfy { !$0.isTriplet })
        XCTAssertTrue(Grid.triplets.allSatisfy { $0.isTriplet })
        XCTAssertEqual(Grid.whole.label, "1/1")
        XCTAssertEqual(Grid.thirtySecond.label, "1/32")
        XCTAssertEqual(Grid.eighthTriplet.label, "1/8T")
        // Triplets are exactly two thirds of their straight counterpart.
        for (s, t) in zip(Grid.straight, Grid.triplets) {
            XCTAssertEqual(t.ticks * 3, s.ticks * 2)
            XCTAssertEqual(t.denominator, s.denominator)
        }
    }

    func testSnapNearest() {
        XCTAssertEqual(snap(0, grid: .quarter), 0)
        XCTAssertEqual(snap(479, grid: .quarter), 0)
        XCTAssertEqual(snap(480, grid: .quarter), 960, "halves round up")
        XCTAssertEqual(snap(1000, grid: .quarter), 960)
        XCTAssertEqual(snap(330, grid: .eighthTriplet), 320)
        XCTAssertEqual(snap(-100, grid: .quarter), 0)
        XCTAssertEqual(snap(-500, grid: .quarter), -960)
    }

    func testSnapFloorAndCeiling() {
        XCTAssertEqual(snap(959, grid: .quarter, mode: .floor), 0)
        XCTAssertEqual(snap(960, grid: .quarter, mode: .floor), 960)
        XCTAssertEqual(snap(-1, grid: .quarter, mode: .floor), -960)
        XCTAssertEqual(snap(1, grid: .quarter, mode: .ceiling), 960)
        XCTAssertEqual(snap(960, grid: .quarter, mode: .ceiling), 960)
        XCTAssertEqual(snap(-1, grid: .quarter, mode: .ceiling), 0)
    }

    func testSnapWithInvalidStepIsIdentity() {
        XCTAssertEqual(snap(123, step: 0), 123)
        XCTAssertEqual(snap(123, step: -5), 123)
    }

    func testFloorDiv() {
        XCTAssertEqual(floorDiv(7, 2), 3)
        XCTAssertEqual(floorDiv(-7, 2), -4)
        XCTAssertEqual(floorDiv(-6, 2), -3)
        XCTAssertEqual(floorDiv(7, -2), -4)
    }

    func testTimeSignatureValidityAndLengths() {
        XCTAssertTrue(TimeSignature().isValid)
        XCTAssertTrue(TimeSignature(numerator: 7, denominator: 8).isValid)
        XCTAssertFalse(TimeSignature(numerator: 0, denominator: 4).isValid)
        XCTAssertFalse(TimeSignature(numerator: 65, denominator: 4).isValid)
        XCTAssertFalse(TimeSignature(numerator: 4, denominator: 3).isValid)
        XCTAssertFalse(TimeSignature(numerator: 4, denominator: 0).isValid)

        XCTAssertEqual(TimeSignature().ticksPerBar, 3840)
        XCTAssertEqual(TimeSignature(numerator: 6, denominator: 8).ticksPerBeat, 480)
        XCTAssertEqual(TimeSignature(numerator: 6, denominator: 8).ticksPerBar, 2880)
        XCTAssertEqual(TimeSignature(numerator: 3, denominator: 4).ticksPerBar, 2880)
        // Invalid falls back to 4/4 instead of trapping.
        XCTAssertEqual(TimeSignature(numerator: 4, denominator: 0).ticksPerBeat, 960)
        XCTAssertEqual(TimeSignature(numerator: 0, denominator: 4).ticksPerBar, 3840)
    }

    func testPositionConversion() {
        let ts = TimeSignature()
        XCTAssertEqual(ts.position(at: 0), BarBeatTick(bar: 1, beat: 1, tick: 0))
        XCTAssertEqual(ts.position(at: 960 + 10), BarBeatTick(bar: 1, beat: 2, tick: 10))
        XCTAssertEqual(ts.position(at: 3840 * 2 + 960 * 3 + 959), BarBeatTick(bar: 3, beat: 4, tick: 959))
        XCTAssertEqual(ts.position(at: -1), BarBeatTick(bar: 0, beat: 4, tick: 959))

        let six8 = TimeSignature(numerator: 6, denominator: 8)
        XCTAssertEqual(six8.position(at: 2880 + 480 * 5), BarBeatTick(bar: 2, beat: 6, tick: 0))
    }

    func testPositionRoundTrip() {
        for ts in [TimeSignature(), TimeSignature(numerator: 3, denominator: 4), TimeSignature(numerator: 7, denominator: 8)] {
            for t: Tick in [0, 1, 479, 960, 3839, 3840, 100_000, -1, -3841] {
                XCTAssertEqual(ts.tick(at: ts.position(at: t)), t, "\(ts) \(t)")
            }
        }
        // Carry-over of out-of-range components.
        XCTAssertEqual(TimeSignature().tick(at: BarBeatTick(bar: 1, beat: 5)), 3840)
    }

    func testProjectForwarding() {
        var p = Project()
        p.timeSignature = TimeSignature(numerator: 3, denominator: 4)
        XCTAssertEqual(p.ticksPerBeat, 960)
        XCTAssertEqual(p.ticksPerBar, 2880)
        XCTAssertEqual(p.position(at: 2880), BarBeatTick(bar: 2))
        XCTAssertEqual(p.tick(at: BarBeatTick(bar: 2, beat: 2, tick: 5)), 2880 + 960 + 5)
    }

    func testBarBeatTickParsingAndDescription() {
        XCTAssertEqual(BarBeatTick("3"), BarBeatTick(bar: 3))
        XCTAssertEqual(BarBeatTick("3.2"), BarBeatTick(bar: 3, beat: 2))
        XCTAssertEqual(BarBeatTick(" 3.2.480 "), BarBeatTick(bar: 3, beat: 2, tick: 480))
        XCTAssertNil(BarBeatTick(""))
        XCTAssertNil(BarBeatTick("a.1"))
        XCTAssertNil(BarBeatTick("1.x"))
        XCTAssertNil(BarBeatTick("1.1.y"))
        XCTAssertNil(BarBeatTick("1.1.1.1"))
        XCTAssertNil(BarBeatTick("1..1"))
        XCTAssertEqual(BarBeatTick(bar: 3, beat: 2, tick: 480).description, "3.2.480")
    }

    func testBarBeatTickOrdering() {
        XCTAssertLessThan(BarBeatTick(bar: 1, beat: 4), BarBeatTick(bar: 2))
        XCTAssertLessThan(BarBeatTick(bar: 2, beat: 1, tick: 1), BarBeatTick(bar: 2, beat: 2))
        XCTAssertFalse(BarBeatTick(bar: 2) < BarBeatTick(bar: 2))
    }

    func testOverflowSaturatesInsteadOfTrapping() {
        let ts = TimeSignature()
        let huge = BarBeatTick("9223372036854775807.1")!
        XCTAssertEqual(ts.tick(at: huge), Tick.max)
        XCTAssertEqual(ts.tick(at: BarBeatTick(bar: Int.min, beat: Int.min, tick: Tick.min)), Tick.min)
        XCTAssertEqual(ts.position(at: Tick.max), ts.position(at: maxTimelineTick))
        XCTAssertEqual(ts.position(at: Tick.min), ts.position(at: -maxTimelineTick))
        XCTAssertEqual(snap(Tick.max, grid: .quarter, mode: .ceiling), Tick.max)
        XCTAssertEqual(snap(Tick.max - 1, grid: .quarter), Tick.max - 127)
        XCTAssertEqual(snap(Tick.min, grid: .whole, mode: .floor), Tick.min)
        XCTAssertEqual(Tick(5).saturatingAdding(-Tick.max), 5 - Tick.max)
        XCTAssertEqual(Tick.min.saturatingAdding(-1), Tick.min)
        XCTAssertEqual(Tick.max.saturatingMultiplied(by: -2), Tick.min)
        XCTAssertEqual(clampTimeline(-1), 0)
        XCTAssertEqual(clampTimeline(Tick.max), maxTimelineTick)
    }
}
