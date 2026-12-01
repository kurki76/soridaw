import DAWCore
import Observation
import SwiftUI

/// View-only state of the arrange area: zoom, scroll, snap and panel visibility.
/// Project data lives in `ProjectStore`; nothing here is saved with the project.
@MainActor
@Observable
public final class ArrangeViewState {
    public static let minTrackHeight: CGFloat = 36
    public static let maxTrackHeight: CGFloat = 180
    /// Empty space kept to the right of the last region.
    static let trailingBars: Tick = 16
    /// Minimum timeline length when the project is short.
    static let minimumBars: Tick = 64

    public var scale = TimelineScale(pixelsPerQuarter: 32)
    public var trackHeight: CGFloat = 64
    /// Scroll offsets in content pixels.
    public var scrollX: CGFloat = 0
    public var scrollY: CGFloat = 0
    /// Size of the timeline viewport (excludes headers and ruler).
    public var viewportSize: CGSize = .zero

    public var snap: SnapGrid = .sixteenth
    public var showsClockTime = false
    public var followsPlayhead = true

    public var isDockVisible = true
    public var dockHeight: CGFloat = SoriLayout.dockDefaultHeight
    public var isInspectorVisible = true

    /// Region the dock should show in its piano roll (set on region double-click).
    public var pianoRollRegionID: UUID?

    /// True while the arrange area (timeline, ruler, marker lane) has keyboard focus.
    /// Region shortcuts (Delete, ⌘X/⌘C/⌘V/⌘D/⌘A) only act then, so they never steal keys from the piano roll.
    public var isArrangeFocused = false

    /// Regions captured by ⌘C / ⌘X (a value; not the system pasteboard).
    public var regionClipboard = RegionClipboard()

    /// Marker picked in the marker lane (rename/delete target).
    public var selectedMarkerID: UUID?

    /// Tracks whose automation lanes are shown under them.
    public var automationTrackIDs: Set<UUID> = []
    /// Regions whose takes are expanded into rows under their track.
    public var expandedTakeRegionIDs: Set<UUID> = []
    /// Selected automation point or time range (Delete erases it).
    public var automationSelection: AutomationSelection?
    /// Owner whose header control is writing automation (a latch pass stays open until the transport stops).
    var automationWriteOwner: AutomationOwner?
    /// True while a latch pass is held open after its control was released during playback. It closes on
    /// stop — the user's, or the transport stopping by itself (`SoriSession.closeLatchPassIfStopped`).
    var isLatchPassHeld = false
    /// The "버스·마스터" automation section under the tracks is expanded.
    public var isBusAutomationExpanded = false
    /// Export dialog visibility.
    public var isExportPresented = false

    /// Waveform envelopes fetched from the engine, keyed by audio file name.
    let waveforms = WaveformCache()

    /// User-facing error to present in an alert.
    public var errorMessage: String?
    public var isBouncing = false

    public init() {}

    // MARK: Content extents

    public func contentWidth(for project: Project) -> CGFloat {
        let bar = MusicalGrid.barTicks(project.timeSignature)
        let end = max(project.endTick + bar * Self.trailingBars, bar * Self.minimumBars)
        return scale.x(end)
    }

    /// Height including expanded takes and automation lanes, plus one spare lane.
    func contentHeight(for project: Project) -> CGFloat {
        lanes(for: project).contentHeight + trackHeight
    }

    public func contentHeight(trackCount: Int) -> CGFloat {
        // One spare lane so the last track is never glued to the bottom edge.
        CGFloat(trackCount + 1) * trackHeight
    }

    public func clampScroll(contentWidth: CGFloat, contentHeight: CGFloat) {
        scrollX = min(max(0, scrollX), max(0, contentWidth - viewportSize.width))
        scrollY = min(max(0, scrollY), max(0, contentHeight - viewportSize.height))
    }

    // MARK: Zoom

    /// Horizontal zoom keeping the tick under `anchorX` (viewport x) fixed.
    public func zoomHorizontally(by factor: Double, anchorX: CGFloat) {
        guard factor.isFinite, factor > 0 else { return }
        let anchorTick = scale.tick(scrollX + anchorX)
        scale = TimelineScale(pixelsPerQuarter: scale.pixelsPerQuarter * factor)
        scrollX = max(0, scale.x(anchorTick) - anchorX)
    }

    /// Vertical zoom keeping the content under `anchorY` (viewport y) fixed.
    public func zoomVertically(by factor: Double, anchorY: CGFloat) {
        guard factor.isFinite, factor > 0 else { return }
        let ratio = (scrollY + anchorY) / max(trackHeight, 1)
        trackHeight = min(max(trackHeight * factor, Self.minTrackHeight), Self.maxTrackHeight)
        scrollY = max(0, ratio * trackHeight - anchorY)
    }

    /// Pages the view so `tick` stays visible while playing.
    public func follow(tick: Tick) {
        guard followsPlayhead, viewportSize.width > 0 else { return }
        let x = scale.x(tick)
        if x < scrollX || x > scrollX + viewportSize.width - 24 {
            scrollX = max(0, x - 24)
        }
    }

    public func present(_ error: Error) {
        errorMessage = Self.message(for: error)
    }

    static func message(for error: Error) -> String {
        switch error {
        case EngineError.microphonePermissionDenied:
            return "마이크 접근 권한이 없습니다. 시스템 설정 › 개인정보 보호 및 보안 › 마이크에서 허용해 주세요."
        case EngineError.noArmedTrack:
            return "녹음 대기(R) 상태인 트랙이 없습니다. 녹음할 트랙의 R 버튼을 켜 주세요."
        case let EngineError.audioFileUnreadable(name):
            return "오디오 파일을 읽을 수 없습니다: \(name)"
        case let EngineError.inputDeviceUnavailable(name):
            return "입력 장치를 사용할 수 없습니다: \(name). 연결을 확인하거나 다른 장치를 선택해 주세요."
        case let EngineError.renderFailed(reason):
            return "렌더링에 실패했습니다: \(reason)"
        default:
            return error.localizedDescription
        }
    }
}
