import DAWCore
import Foundation

/// Choices of the export dialog. Pure so the range and format logic can be tested.
public struct ExportSettings: Equatable, Sendable {
    public enum FormatChoice: String, CaseIterable, Identifiable, Sendable {
        case wav16, wav24, wav32f, aiff16, aiff24, caf, m4a

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .wav16: "WAV 16비트"
            case .wav24: "WAV 24비트"
            case .wav32f: "WAV 32비트 부동소수점"
            case .aiff16: "AIFF 16비트"
            case .aiff24: "AIFF 24비트"
            case .caf: "CAF 32비트 부동소수점"
            case .m4a: "M4A (AAC 256 kbps)"
            }
        }

        public var format: ExportFormat {
            switch self {
            case .wav16: .wav(bitDepth: 16)
            case .wav24: .wav(bitDepth: 24)
            case .wav32f: .wav(bitDepth: 32)
            case .aiff16: .aiff(bitDepth: 16)
            case .aiff24: .aiff(bitDepth: 24)
            case .caf: .caf
            case .m4a: .m4a(kilobitsPerSecond: 256)
            }
        }
    }

    public enum RangeChoice: String, CaseIterable, Identifiable, Sendable {
        case song, cycle, punch, bars
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .song: "곡 전체"
            case .cycle: "사이클 구간"
            case .punch: "펀치 구간"
            case .bars: "마디 지정"
            }
        }
    }

    public var format: FormatChoice = .wav24
    public var range: RangeChoice = .song
    /// 1-based bars for `.bars` (end is exclusive: 1…5 = four bars).
    public var fromBar = 1
    public var toBar = 9
    public var normalize = false
    public var stems = false
    public var stemTrackIDs: Set<UUID> = []

    public init() {}

    /// Default range: the cycle when it is on, otherwise the whole song; all tracks selected for stems.
    public init(project: Project, transport: TransportState) {
        range = transport.isCycleEnabled && transport.cycleEnd > transport.cycleStart ? .cycle : .song
        stemTrackIDs = Set(project.tracks.map(\.id))
        let lastBar = project.meterMap.barIndex(at: max(0, project.endTick - 1)) + 2
        toBar = max(2, lastBar)
    }

    /// Tick range to render, or nil when it is empty.
    public func ticks(project: Project, transport: TransportState, punch: PunchRange) -> (start: Tick, end: Tick)? {
        let r: (Tick, Tick)
        switch range {
        case .song: r = (0, project.endTick)
        case .cycle: r = (transport.cycleStart, transport.cycleEnd)
        case .punch: r = (punch.start, punch.end)
        case .bars:
            let map = project.meterMap
            r = (map.startTick(ofBar: max(0, fromBar - 1)), map.startTick(ofBar: max(0, toBar - 1)))
        }
        return r.1 > r.0 && r.0 >= 0 ? (r.0, r.1) : nil
    }

    /// Stems: only the chosen tracks, in project order. Normalize is not offered for stems.
    public func stemTracks(in project: Project) -> [UUID] {
        project.tracks.map(\.id).filter { stemTrackIDs.contains($0) }
    }

    /// Why the export cannot start, or nil when it can.
    public func problem(project: Project, transport: TransportState, punch: PunchRange) -> String? {
        if ticks(project: project, transport: transport, punch: punch) == nil {
            return "내보낼 구간이 비어 있습니다. 리전을 추가하거나 구간을 다시 정해 주세요."
        }
        if stems, stemTracks(in: project).isEmpty { return "스템으로 내보낼 트랙을 하나 이상 고르세요." }
        return nil
    }
}
