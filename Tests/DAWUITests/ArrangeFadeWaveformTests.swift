import XCTest
import DAWCore
@testable import DAWUI

/// Fade handles, fade geometry and waveform sampling.
@MainActor
final class ArrangeFadeWaveformTests: XCTestCase {
    /// 120 BPM, 40 px per quarter → 0.5 s per quarter, 80 px per second.
    private func make(fadeIn: Double = 0, fadeOut: Double = 0) -> (ProjectStore, ArrangeViewState, TimelineInteraction, UUID) {
        var p = Project(tempoBPM: 120)
        var t = Track(name: "Vox", kind: .audio)
        var r = Region(name: "take", start: 960, length: 960 * 8, content: .audio(file: "a.wav", offsetSeconds: 0))
        r.fadeInSeconds = fadeIn
        r.fadeOutSeconds = fadeOut
        t.regions = [r]
        p.tracks = [t]
        let ui = ArrangeViewState()
        ui.scale = TimelineScale(pixelsPerQuarter: 40)
        ui.trackHeight = 64
        return (ProjectStore(project: p), ui, TimelineInteraction(), r.id)
    }

    func testFadeInHandleDragSetsFadeInSeconds() {
        let (store, ui, it, id) = make()
        // Region spans x 40...360 (4 s). Fade-in handle sits at the top-left corner.
        let start = CGPoint(x: 44, y: 3)
        let end = CGPoint(x: 124, y: 3)     // +80 px = +1 s
        it.changed(start: start, current: end, store: store, ui: ui)
        XCTAssertEqual(it.preview, .fade(id: id, fadeIn: 1, fadeOut: 0))
        XCTAssertEqual(store.region(id: id)?.region.fadeInSeconds, 0, "store untouched while dragging")
        it.ended(start: start, current: end, store: store, ui: ui)
        XCTAssertEqual(store.region(id: id)?.region.fadeInSeconds ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(store.region(id: id)?.region.length, 960 * 8, "fade drag never resizes")
        store.undo()
        XCTAssertEqual(store.region(id: id)?.region.fadeInSeconds, 0)
    }

    func testFadeOutHandleDragIsClampedByFadeIn() {
        let (store, ui, it, id) = make(fadeIn: 3)
        // Fade-out handle at the top-right corner (x ≈ 356); drag far left.
        let start = CGPoint(x: 356, y: 2)
        let end = CGPoint(x: 0, y: 2)
        it.changed(start: start, current: end, store: store, ui: ui)
        it.ended(start: start, current: end, store: store, ui: ui)
        let r = store.region(id: id)?.region
        XCTAssertEqual(r?.fadeInSeconds, 3)
        XCTAssertEqual(r?.fadeOutSeconds ?? 0, 1, accuracy: 1e-9, "fade-out limited to duration − fade-in")
    }

    func testBelowHandleStripStillResizesEdge() {
        let (store, ui, it, id) = make()
        let start = CGPoint(x: 359, y: 40)
        let end = CGPoint(x: 399, y: 40)
        it.changed(start: start, current: end, store: store, ui: ui)
        it.ended(start: start, current: end, store: store, ui: ui)
        XCTAssertEqual(store.region(id: id)?.region.length, 960 * 9)
    }

    func testFadeGeometryGainAndDragPure() {
        var r = Region(name: "r", start: 0, length: 960 * 4, content: .audio(file: "a", offsetSeconds: 0))
        r.fadeInSeconds = 0.5
        r.fadeOutSeconds = 0.5
        let g = FadeGeometry(region: r, project: Project(tempoBPM: 120), scale: TimelineScale(pixelsPerQuarter: 40))
        XCTAssertEqual(g.durationSeconds, 2)
        XCTAssertEqual(g.fadeInWidth, 40, accuracy: 1e-9)
        XCTAssertEqual(g.gain(atSeconds: 0.25), 0.5, accuracy: 1e-9)
        XCTAssertEqual(g.gain(atSeconds: 1), 1)
        XCTAssertEqual(g.gain(atSeconds: 1.75), 0.5, accuracy: 1e-9)
        XCTAssertEqual(g.dragged(.fadeIn, dx: -1000).fadeIn, 0)
        XCTAssertEqual(g.dragged(.fadeIn, dx: 1000).fadeIn, 1.5, accuracy: 1e-9)
        XCTAssertEqual(g.dragged(.body, dx: 10).fadeIn, 0.5)
    }

    func testMIDIRegionHasNoFadeHandles() {
        var p = Project()
        var t = Track(name: "Keys", kind: .instrument)
        t.regions = [Region(name: "m", start: 0, length: 960 * 4, content: .midi(notes: []))]
        p.tracks = [t]
        let geo = TimelineGeometry(scale: TimelineScale(pixelsPerQuarter: 40), lanes: LaneLayout(trackHeight: 64, trackCount: 1))
        XCTAssertEqual(geo.hit(CGPoint(x: 3, y: 3), in: p), .region(trackIndex: 0, regionID: t.regions[0].id, zone: .leftEdge))
    }

    func testWaveformSamplerRanges() {
        let peaks = WaveformPeaks(sampleRate: 100, framesPerBucket: 10,
                                  minimum: [-0.1, -0.5, -0.2, -0.9], maximum: [0.2, 0.4, 0.8, 0.3])
        let s = WaveformSampler(peaks: peaks)       // 10 buckets per second
        XCTAssertEqual(s.range(from: 0, to: 0.1)?.max, 0.2)
        let all = s.range(from: 0, to: 0.4)
        XCTAssertEqual(all?.min, -0.9)
        XCTAssertEqual(all?.max, 0.8)
        XCTAssertNil(s.range(from: 1, to: 2), "past the end of the file")
        XCTAssertNil(s.range(from: 0.2, to: 0.2))
    }

    func testWaveformCacheCollectsAudioFilesOnly() {
        var p = Project()
        var a = Track(name: "A", kind: .audio)
        a.regions = [Region(name: "1", start: 0, length: 10, content: .audio(file: "x.wav", offsetSeconds: 0)),
                     Region(name: "2", start: 20, length: 10, content: .audio(file: "x.wav", offsetSeconds: 1))]
        var m = Track(name: "M", kind: .instrument)
        m.regions = [Region(name: "3", start: 0, length: 10, content: .midi(notes: []))]
        p.tracks = [a, m]
        XCTAssertEqual(WaveformCache.audioFiles(in: p), ["x.wav"])
    }

    func testWaveformCacheStoresEnginePeaks() async {
        let engine = PeaksEngine()
        let cache = WaveformCache()
        cache.request(["a.wav", "missing.wav"], from: engine)
        for _ in 0..<50 where cache.peaks["a.wav"] == nil { await Task.yield() }
        XCTAssertNotNil(cache.peaks["a.wav"])
        XCTAssertNil(cache.peaks["missing.wav"])
        cache.reset()
        XCTAssertTrue(cache.peaks.isEmpty)
    }
}

/// Silent engine that has peaks for "a.wav" only.
@MainActor
final class PeaksEngine: AudioEngineControlling {
    var transport = TransportState()
    func load(project: Project, bundleURL: URL?) {}
    func play() {}
    func stop() {}
    func seek(to tick: Tick) { transport.position = tick }
    func setCycle(enabled: Bool, start: Tick, end: Tick) {}
    func setMetronome(_ on: Bool) {}
    func startRecording() throws {}
    func stopRecording() -> [UUID: Region] { [:] }
    func noteOn(trackID: UUID, pitch: UInt8, velocity: UInt8) {}
    func noteOff(trackID: UUID, pitch: UInt8) {}
    func meter(for trackID: UUID?) -> MeterLevel { MeterLevel() }
    func bounce(to url: URL, from start: Tick, to end: Tick) async throws {}
    // Lead: contract v2 defaults were removed after M2 merge; explicit no-op input devices.
    var inputDevices: [AudioInputDevice] { [] }
    var selectedInputDeviceID: String? { nil }
    func selectInputDevice(id: String?) throws {}
    func waveformPeaks(file: String) async -> WaveformPeaks? {
        file == "a.wav" ? WaveformPeaks(sampleRate: 48_000, framesPerBucket: 256, minimum: [-0.5], maximum: [0.5]) : nil
    }
    var durations: [String: Double] = [:]
    func audioFileDuration(at url: URL) throws -> Double {
        guard let d = durations[url.lastPathComponent] else { throw EngineError.audioFileUnreadable(url.lastPathComponent) }
        return d
    }
    func setPunch(enabled: Bool, start: Tick, end: Tick) {}
    // Lead: v3 members (temporary contract defaults removed after M3 merge).
    func controlChange(trackID: UUID, kind: MIDIControlEvent.Kind, value: Double) {}
    func bounce(to url: URL, from start: Tick, to end: Tick, format: ExportFormat, normalize: Bool) async throws {}
    func bounceStems(to folder: URL, trackIDs: [UUID], from start: Tick, to end: Tick,
                     format: ExportFormat) async throws -> [UUID: URL] { [:] }
}
