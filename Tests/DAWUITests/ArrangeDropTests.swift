import XCTest
import DAWCore
@testable import DAWUI

/// Finder drag & drop of audio files onto the timeline.
@MainActor
final class ArrangeDropTests: XCTestCase {
    private let scale = TimelineScale(pixelsPerQuarter: 40)

    private func project() -> Project {
        var p = Project(tempoBPM: 120)
        p.tracks = [Track(name: "Keys", kind: .instrument), Track(name: "Vox", kind: .audio)]
        return p
    }

    private var lanes: LaneLayout { LaneLayout(trackHeight: 64, trackCount: 2) }

    func testDropOnAudioLaneSnapsToGrid() {
        // x 103 px → 2472 ticks → nearest 1/16 (240) = 2400; y 100 → track 1 (audio).
        let t = AudioDrop.target(at: CGPoint(x: 103, y: 100), in: project(), scale: scale, lanes: lanes, snap: .sixteenth)
        XCTAssertEqual(t, AudioDrop.Target(trackIndex: 1, newTrackIndex: 2, tick: 2400))
        let exact = AudioDrop.target(at: CGPoint(x: 103, y: 100), in: project(), scale: scale, lanes: lanes,
                                     snap: .sixteenth, bypassSnap: true)
        XCTAssertEqual(exact.tick, 2472)
    }

    func testDropOnInstrumentLaneOrEmptyAreaNeedsNewTrack() {
        let onKeys = AudioDrop.target(at: CGPoint(x: 0, y: 10), in: project(), scale: scale, lanes: lanes, snap: .bar)
        XCTAssertEqual(onKeys, AudioDrop.Target(trackIndex: nil, newTrackIndex: 1, tick: 0))
        let below = AudioDrop.target(at: CGPoint(x: -20, y: 500), in: project(), scale: scale, lanes: lanes, snap: .bar)
        XCTAssertEqual(below, AudioDrop.Target(trackIndex: nil, newTrackIndex: 2, tick: 0))
    }

    func testPerformCreatesAudioTrackBelowInstrumentLaneAsOneUndoStep() throws {
        let store = ProjectStore(project: project())
        let wav = try makeWAV(seconds: 1)
        let failures = AudioDrop.perform([wav, wav], at: AudioDrop.Target(trackIndex: nil, newTrackIndex: 1, tick: 960),
                                         store: store, engine: SilentEngine())
        XCTAssertEqual(failures, [])
        let tracks = store.project.tracks
        XCTAssertEqual(tracks.map(\.kind), [.instrument, .audio, .audio])
        XCTAssertEqual(tracks[1].regions.map(\.start), [960, 2880], "second file follows the first (1 s = 1920 ticks)")
        XCTAssertEqual(store.selection.regionIDs, Set(tracks[1].regions.map(\.id)))
        store.undo()
        XCTAssertEqual(store.project.tracks.count, 2, "track creation and imports undo together")
    }

    func testUnreadableFileUsesEngineDurationOrReportsFailure() throws {
        let store = ProjectStore(project: project())
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let m4a = dir.appendingPathComponent("song.m4a")
        try Data([0, 1, 2, 3]).write(to: m4a)

        // Default engine: duration throws → nothing changes, failure reported.
        let failures = AudioDrop.perform([m4a], at: AudioDrop.Target(trackIndex: nil, newTrackIndex: 2, tick: 0),
                                         store: store, engine: SilentEngine())
        XCTAssertEqual(failures.count, 1)
        XCTAssertEqual(store.project.tracks.count, 2, "failed drop leaves no empty track behind")
        XCTAssertFalse(store.canUndo)

        let engine = PeaksEngine()
        engine.durations["song.m4a"] = 0.5
        XCTAssertEqual(AudioDrop.perform([m4a], at: AudioDrop.Target(trackIndex: 1, newTrackIndex: 2, tick: 0),
                                         store: store, engine: engine), [])
        XCTAssertEqual(store.project.tracks[1].regions.first?.length, 960)
    }

    /// 16-bit mono PCM WAV of silence.
    private func makeWAV(seconds: Double, rate: UInt32 = 8000) throws -> URL {
        let frames = UInt32(Double(rate) * seconds)
        let dataSize = frames * 2
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataSize); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataSize); d.append(Data(count: Int(dataSize)))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("drop-\(UUID().uuidString).wav")
        try d.write(to: url)
        return url
    }
}
