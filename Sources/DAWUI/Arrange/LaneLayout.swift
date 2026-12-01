import CoreGraphics
import DAWCore
import Foundation

/// A row shown under a track's main lane: one take of an expanded region, or one automation lane.
public enum LaneRow: Hashable, Sendable {
    /// Row `index` of the expanded regions' takes (take `index` of each expanded region on the track).
    case take(index: Int)
    case automation(laneID: UUID)

    public var height: CGFloat {
        switch self {
        case .take: SoriLayout.takeRowHeight
        case .automation: SoriLayout.automationLaneHeight
        }
    }
}

/// Vertical layout of track blocks. Each block is the track's main lane (`trackHeight`) followed by its
/// sub-rows (takes, then automation lanes). Without sub-rows every block is `trackHeight` tall.
public struct LaneLayout: Equatable, Sendable {
    public var trackHeight: CGFloat
    public var trackCount: Int
    /// Sub-rows per track index (missing = none).
    public private(set) var subRows: [Int: [LaneRow]]
    /// Top of each block, plus the bottom of the last one (`trackCount + 1` entries).
    private var tops: [CGFloat]

    public init(trackHeight: CGFloat, trackCount: Int, subRows: [Int: [LaneRow]] = [:]) {
        self.trackHeight = trackHeight
        self.trackCount = max(0, trackCount)
        self.subRows = subRows.filter { !$0.value.isEmpty }
        var tops: [CGFloat] = [0]
        tops.reserveCapacity(self.trackCount + 1)
        var y: CGFloat = 0
        for i in 0..<self.trackCount {
            y += trackHeight + (self.subRows[i]?.reduce(0) { $0 + $1.height } ?? 0)
            tops.append(y)
        }
        self.tops = tops
    }

    public var contentHeight: CGFloat { tops[trackCount] }

    /// Top of track `index`'s block (its main lane).
    public func y(ofTrack index: Int) -> CGFloat { tops[min(max(0, index), trackCount)] }

    /// Height of the whole block (main lane + sub-rows).
    public func blockHeight(ofTrack index: Int) -> CGFloat {
        guard index >= 0, index < trackCount else { return 0 }
        return tops[index + 1] - tops[index]
    }

    public func rows(ofTrack index: Int) -> [LaneRow] { subRows[index] ?? [] }

    /// Track whose block contains content-space `y`, or nil outside all blocks.
    public func trackIndex(atY y: CGFloat) -> Int? {
        guard y >= 0, trackCount > 0, y < contentHeight else { return nil }
        // Last block top ≤ y.
        var low = 0, high = trackCount - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if tops[mid] <= y { low = mid } else { high = mid - 1 }
        }
        return low
    }

    /// Track and sub-row under `y` (row nil = the track's main lane).
    public func row(atY y: CGFloat) -> (track: Int, row: LaneRow?)? {
        guard let ti = trackIndex(atY: y) else { return nil }
        var top = tops[ti] + trackHeight
        if y < top { return (ti, nil) }
        for row in rows(ofTrack: ti) {
            if y < top + row.height { return (ti, row) }
            top += row.height
        }
        return (ti, nil)
    }

    /// Content-space frame (top, height) of a sub-row, or nil when the track does not show it.
    public func frame(of row: LaneRow, track index: Int) -> (y: CGFloat, height: CGFloat)? {
        var top = y(ofTrack: index) + trackHeight
        for r in rows(ofTrack: index) {
            if r == row { return (top, r.height) }
            top += r.height
        }
        return nil
    }

    /// Range of track indices whose blocks intersect the vertical window [top, top+height).
    public func visibleTracks(top: CGFloat, height: CGFloat) -> Range<Int> {
        guard trackCount > 0, trackHeight > 0, height > 0 else { return 0..<0 }
        let first = trackIndex(atY: max(0, top)) ?? (top < 0 ? 0 : trackCount)
        let bottom = top + height
        var last = first
        while last < trackCount, tops[last] < bottom { last += 1 }
        return first < last ? first..<last : 0..<0
    }
}

extension ArrangeViewState {
    /// Lane layout for `project` with the currently expanded takes and shown automation lanes.
    func lanes(for project: Project) -> LaneLayout {
        var subRows: [Int: [LaneRow]] = [:]
        let needsScan = !expandedTakeRegionIDs.isEmpty || !automationTrackIDs.isEmpty
        if needsScan {
            for (i, t) in project.tracks.enumerated() {
                var rows: [LaneRow] = []
                if !expandedTakeRegionIDs.isEmpty {
                    let takeRows = t.regions.lazy.filter { self.expandedTakeRegionIDs.contains($0.id) }.map(\.takes.count).max() ?? 0
                    rows += (0..<takeRows).map { LaneRow.take(index: $0) }
                }
                if automationTrackIDs.contains(t.id) {
                    rows += t.automation.map { LaneRow.automation(laneID: $0.id) }
                }
                if !rows.isEmpty { subRows[i] = rows }
            }
        }
        return LaneLayout(trackHeight: trackHeight, trackCount: project.tracks.count, subRows: subRows)
    }
}
