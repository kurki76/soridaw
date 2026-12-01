import XCTest
@testable import DAWCore

final class MeterMapTests: XCTestCase {
    private let threeFour = TimeSignature(numerator: 3, denominator: 4)
    private let sevenEight = TimeSignature(numerator: 7, denominator: 8)

    /// 4/4 for bars 0–1, 3/4 from bar 2, 7/8 from bar 4.
    private var map: MeterMap {
        MeterMap(initial: TimeSignature(), changes: [
            MeterChange(bar: 4, timeSignature: sevenEight),
            MeterChange(bar: 2, timeSignature: threeFour),
        ])
    }

    func testSegmentsStartAtAccumulatedBarLengths() {
        XCTAssertEqual(map.segments.map(\.firstBar), [0, 2, 4])
        XCTAssertEqual(map.segments.map(\.startTick), [0, 7680, 7680 + 2 * 2880])
    }

    func testBarStartsAndIndices() {
        XCTAssertEqual(map.startTick(ofBar: 0), 0)
        XCTAssertEqual(map.startTick(ofBar: 2), 7680)
        XCTAssertEqual(map.startTick(ofBar: 3), 10_560)
        XCTAssertEqual(map.startTick(ofBar: 5), 13_440 + 3360)
        XCTAssertEqual(map.barIndex(at: 7679), 1)
        XCTAssertEqual(map.barIndex(at: 7680), 2)
        XCTAssertEqual(map.barIndex(at: 13_440 + 3359), 4)
        XCTAssertEqual(map.barIndex(at: -1), -1)
        XCTAssertEqual(map.signature(at: 8000), threeFour)
        XCTAssertEqual(map.signature(ofBar: 9), sevenEight)
    }

    func testPositionRoundTripAcrossChanges() {
        XCTAssertEqual(map.position(at: 7680), BarBeatTick(bar: 3, beat: 1, tick: 0))
        XCTAssertEqual(map.position(at: 13_440 + 480 * 3 + 7), BarBeatTick(bar: 5, beat: 4, tick: 7))
        for tick: Tick in [0, 1, 3839, 7680, 9000, 13_440, 20_000, 1_000_000] {
            XCTAssertEqual(map.tick(at: map.position(at: tick)), tick, "round trip \(tick)")
        }
    }

    func testChangeAtBarZeroAndInvalidSignatures() {
        let m = MeterMap(initial: TimeSignature(), changes: [
            MeterChange(bar: 0, timeSignature: threeFour),
            MeterChange(bar: 3, timeSignature: TimeSignature(numerator: 0, denominator: 4)),
        ])
        XCTAssertEqual(m.segments.count, 1)
        XCTAssertEqual(m.signature(at: 100_000), threeFour)
    }

    func testBarsInRange() {
        let bars = map.bars(in: 7000..<13_441)
        XCTAssertEqual(bars.map(\.index), [1, 2, 3, 4])
        XCTAssertEqual(bars.map(\.startTick), [3840, 7680, 10_560, 13_440])
        XCTAssertEqual(bars.last?.endTick, 13_440 + 3360)
        XCTAssertEqual(map.bars(in: 5..<5), [])
    }

    func testSnapToBarAndBeat() {
        XCTAssertEqual(map.snapToBar(9000), 7680)
        XCTAssertEqual(map.snapToBar(9200), 10_560)
        XCTAssertEqual(map.snapToBar(9000, mode: .ceiling), 10_560)
        XCTAssertEqual(map.snapToBar(7680, mode: .ceiling), 7680)
        // 7/8: beats are eighths (480 ticks).
        XCTAssertEqual(map.snapToBeat(13_440 + 500), 13_440 + 480)
        XCTAssertEqual(map.snapToBeat(13_440 + 500, mode: .ceiling), 13_440 + 960)
    }

    func testGridSnapRestartsAtBarLines() {
        // In 7/8 a quarter grid has lines at 0, 960, 1920, 2880 and the next bar line at 3360.
        let barStart: Tick = 13_440
        XCTAssertEqual(map.snap(barStart + 3200, grid: .quarter), barStart + 3360)
        XCTAssertEqual(map.snap(barStart + 3000, grid: .quarter), barStart + 2880)
        XCTAssertEqual(map.snap(barStart + 3000, grid: .quarter, mode: .ceiling), barStart + 3360)
        XCTAssertEqual(map.snap(barStart + 3000, grid: .quarter, mode: .floor), barStart + 2880)
        // In 4/4 it matches the global snap.
        for t: Tick in [0, 100, 479, 480, 2000, 3839] {
            XCTAssertEqual(map.snap(t, grid: .eighth), snap(t, grid: .eighth))
        }
    }

    func testProjectForwardingFollowsMeterChanges() {
        var p = Project()
        p.meterChanges = [MeterChange(bar: 1, timeSignature: threeFour)]
        XCTAssertEqual(p.position(at: 3840 + 2880), BarBeatTick(bar: 3))
        XCTAssertEqual(p.tick(at: BarBeatTick(bar: 3, beat: 2)), 3840 + 2880 + 960)
        XCTAssertEqual(p.timeSignature(at: 4000), threeFour)
        XCTAssertEqual(p.snap(3840 + 2800, grid: .whole), 3840 + 2880, "whole grid capped at the 3/4 bar line")
        XCTAssertEqual(p.ticksPerBar, 3840, "initial signature")
    }

    func testExtremeValuesSaturate() {
        XCTAssertEqual(map.tick(at: BarBeatTick(bar: .max, beat: .max, tick: .max)), .max)
        XCTAssertGreaterThanOrEqual(map.startTick(ofBar: .max), map.startTick(ofBar: 10))
        _ = map.position(at: .min)
        _ = map.position(at: .max)
        let far = MeterMap(initial: TimeSignature(), changes: [MeterChange(bar: .max, timeSignature: threeFour)])
        XCTAssertEqual(far.segments.last?.startTick, maxTimelineTick)
    }
}
