import AVFoundation
import AudioToolbox
import XCTest
import DAWCore
@testable import DAWAudio

/// Buses, sends and automation, rendered offline through the real graph.
final class BusAndAutomationTests: XCTestCase {
    private var bundle: URL!
    private let q = Fixture.samplesPerQuarter

    override func setUpWithError() throws {
        bundle = try Fixture.makeBundle()
        try Fixture.writeWAV(named: "dc.wav", in: bundle, frames: 48_000 * 4) { _ in 0.5 }
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: bundle) }

    /// An audio track playing a constant 0.5 for four beats.
    private func dcTrack(name: String = "DC") -> Track {
        var track = Track(name: name, kind: .audio)
        track.regions = [Region(name: "R", start: 0, length: ticksPerQuarter * 4, content: .audio(file: "dc.wav", offsetSeconds: 0))]
        return track
    }

    private func render(_ project: Project, beats: Int = 3) throws -> [Float] {
        try Fixture.render(project, bundleURL: bundle, to: ticksPerQuarter * Tick(beats)).samples()
    }

    private func project(_ tracks: [Track], buses: [Bus] = []) -> Project {
        var project = Fixture.project(tracks)
        project.buses = buses
        return project
    }

    // MARK: - Buses and sends

    func testTrackOutputThroughBus() throws {
        var bus = Bus(name: "Group")
        bus.volume = 0.5
        var track = dcTrack()
        track.outputBusID = bus.id
        XCTAssertEqual(try render(project([track], buses: [bus]))[1_000], 0.25, accuracy: 1e-5, "bus volume applies")
        bus.isMuted = true
        XCTAssertEqual(try render(project([track], buses: [bus]))[1_000], 0, "bus mute applies")
        track.outputBusID = UUID()
        XCTAssertEqual(try render(project([track], buses: [bus]))[1_000], 0.5, accuracy: 1e-5, "missing bus = master")
    }

    func testBusEffectsAndPan() throws {
        var bus = Bus(name: "FX")
        bus.effects = [EffectSlot(kind: .distortion, parameters: ["drive": 0, "mix": 0, "output": 0])] // -24 dB
        bus.pan = -1
        var track = dcTrack()
        track.outputBusID = bus.id
        let buffer = try Fixture.render(project([track], buses: [bus]), bundleURL: bundle, to: ticksPerQuarter)
        XCTAssertEqual(buffer.samples(channel: 0)[2_000], 0.5 * Float(pow(10, -24.0 / 20)), accuracy: 1e-4)
        XCTAssertEqual(buffer.samples(channel: 1)[2_000], 0, accuracy: 1e-6)
    }

    func testPostFaderSendFollowsFaderAndLevel() throws {
        let bus = Bus(name: "Verb")
        var track = dcTrack()
        track.sends = [Send(busID: bus.id, level: 0.5, isPreFader: false)]
        XCTAssertEqual(try render(project([track], buses: [bus]))[1_000], 0.75, accuracy: 1e-5, "dry 0.5 + send 0.25")
        track.volume = 0.5
        XCTAssertEqual(try render(project([track], buses: [bus]))[1_000], 0.375, accuracy: 1e-5, "send is after the fader")
        track.isMuted = true
        XCTAssertEqual(try render(project([track], buses: [bus]))[1_000], 0)
    }

    func testPreFaderSendIgnoresFaderButNotMute() throws {
        let bus = Bus(name: "Cue")
        var track = dcTrack()
        track.volume = 0
        track.sends = [Send(busID: bus.id, level: 2, isPreFader: true)]
        XCTAssertEqual(try render(project([track], buses: [bus]))[1_000], 1, accuracy: 1e-5, "fader at 0, send at 2")
        track.isMuted = true
        XCTAssertEqual(try render(project([track], buses: [bus]))[1_000], 0, "mute silences pre-fader sends")
        track.isMuted = false
        var other = dcTrack(name: "Other")
        other.isSoloed = true
        other.volume = 0
        XCTAssertEqual(try render(project([track, other], buses: [bus]))[1_000], 0, "solo elsewhere silences them")
    }

    func testTwoTracksShareABus() throws {
        var bus = Bus(name: "Group")
        bus.volume = 2
        var a = dcTrack(name: "A"), b = dcTrack(name: "B")
        a.outputBusID = bus.id
        b.outputBusID = bus.id
        b.volume = 0.5
        XCTAssertEqual(try render(project([a, b], buses: [bus]))[1_000], 1.5, accuracy: 1e-5)
    }

    // MARK: - Automation

    private func lane(_ target: AutomationTarget, _ points: [(Tick, Double, AutomationCurve)]) -> AutomationLane {
        AutomationLane(target: target, points: points.map { AutomationPoint(tick: $0.0, value: $0.1, curve: $0.2) })
    }

    func testVolumeAutomationRampsLinearly() throws {
        var track = dcTrack()
        track.volume = 2 // ignored while a volume lane plays
        track.automation = [lane(.volume, [(0, 0, .linear), (ticksPerQuarter * 2, 0.5, .linear)])]
        let samples = try render(project([track]))
        XCTAssertEqual(samples[q / 2], 0.5 * 0.25 * 2 * 0.5, accuracy: 1e-3, "quarter way: gain 0.25")
        XCTAssertEqual(samples[q], 0.25, accuracy: 1e-3, "half way: gain 0.5")
        XCTAssertEqual(samples[2 * q + 1_000], 0.5, accuracy: 1e-4, "after the last point: unity")
    }

    func testHoldStepLandsWithinOneSubBlock() throws {
        var track = dcTrack()
        track.automation = [lane(.volume, [(0, 0.5, .hold), (ticksPerQuarter, 0.25, .hold)])]
        let samples = try render(project([track]))
        XCTAssertEqual(samples[q - 300], 0.5, accuracy: 1e-5)
        XCTAssertEqual(samples[q + GainKernel.subBlockFrames], 0.25, accuracy: 1e-5)
    }

    func testAutomationModeOffAndDisabledLanesAreIgnored() throws {
        var track = dcTrack()
        track.automation = [lane(.volume, [(0, 0, .hold)])]
        track.automationMode = .off
        XCTAssertEqual(try render(project([track]))[1_000], 0.5, accuracy: 1e-5)
        track.automationMode = .touch
        XCTAssertEqual(try render(project([track]))[1_000], 0, accuracy: 1e-6, "touch plays lanes")
        track.automation[0].isEnabled = false
        XCTAssertEqual(try render(project([track]))[1_000], 0.5, accuracy: 1e-5)
    }

    func testPanAndMuteAutomation() throws {
        var track = dcTrack()
        track.automation = [lane(.pan, [(0, 0, .hold)]),
                            lane(.mute, [(0, 0, .hold), (ticksPerQuarter, 1, .hold)])]
        let buffer = try Fixture.render(project([track]), bundleURL: bundle, to: ticksPerQuarter * 2)
        XCTAssertEqual(buffer.samples(channel: 0)[1_000], 0.5, accuracy: 1e-5)
        XCTAssertEqual(buffer.samples(channel: 1)[1_000], 0, accuracy: 1e-6, "pan lane hard left")
        XCTAssertEqual(buffer.samples(channel: 0)[q + 1_000], 0, "mute lane from beat 1")
    }

    func testSendLevelAutomation() throws {
        let bus = Bus(name: "Verb")
        var track = dcTrack()
        track.volume = 0
        let send = Send(busID: bus.id, level: 1, isPreFader: true)
        track.sends = [send]
        track.automation = [lane(.sendLevel(send.id), [(0, 0.25, .hold), (ticksPerQuarter, 0, .hold)])]
        let samples = try render(project([track], buses: [bus]))
        XCTAssertEqual(samples[1_000], 0.25, accuracy: 1e-5, "0.25 ↔ level 0.5")
        XCTAssertEqual(samples[q + 1_000], 0)
    }

    func testBusAndMasterVolumeAutomation() throws {
        var bus = Bus(name: "Group")
        bus.automation = [lane(.volume, [(0, 0.25, .hold)])]
        var track = dcTrack()
        track.outputBusID = bus.id
        var project = project([track], buses: [bus])
        project.masterAutomation = [lane(.volume, [(0, 0.5, .hold), (ticksPerQuarter, 1, .hold)])]
        let samples = try render(project)
        XCTAssertEqual(samples[1_000], 0.25, accuracy: 1e-5)
        XCTAssertEqual(samples[q + 1_000], 0.5, accuracy: 1e-5, "master lane 1 ↔ gain 2")
    }

    func testKernelEffectParameterAutomation() throws {
        var track = dcTrack()
        let slot = EffectSlot(kind: .distortion, parameters: ["drive": 0, "mix": 0, "output": 0.8])
        track.effects = [slot]
        track.automation = [lane(.effect(slot.id, "output"), [(0, 0.8, .hold), (ticksPerQuarter, 0, .hold)])]
        let samples = try render(project([track]))
        XCTAssertEqual(samples[q - 1_000], 0.5, accuracy: 1e-3, "0 dB before the step")
        XCTAssertEqual(samples[q + 4_800], 0.5 * Float(pow(10, -24.0 / 20)), accuracy: 1e-3, "-24 dB after it")
    }

    func testAudioUnitEffectParameterAutomation() throws {
        var track = dcTrack()
        track.regions[0].content = .audio(file: "quiet.wav", offsetSeconds: 0)
        try Fixture.writeWAV(named: "quiet.wav", in: bundle, frames: 48_000 * 4) {
            Float(sin(2 * Double.pi * 440 * Double($0) / 48_000)) * 0.05
        }
        let slot = EffectSlot(kind: .compressor, parameters: ["threshold": 1, "makeup": 0])
        track.effects = [slot]
        track.automation = [lane(.effect(slot.id, "makeup"), [(0, 0, .hold), (ticksPerQuarter, 0.5, .hold)])]
        let samples = try render(project([track]))
        let before = Analysis.rms(samples[(q - 6_000)..<(q - 1_000)])
        let after = Analysis.rms(samples[(q + 6_000)..<(q + 11_000)])
        XCTAssertEqual(Double(after / before), pow(10, 12.0 / 20), accuracy: 0.4, "+12 dB makeup from beat 1")
    }

    func testBounceAppliesAutomation() throws {
        var track = dcTrack()
        track.automation = [lane(.volume, [(0, 0.5, .hold), (ticksPerQuarter, 0, .hold)])]
        let url = bundle.appendingPathComponent("bounce.wav")
        try OfflineRenderer.bounce(project: project([track]), bundleURL: bundle, to: url, from: 0, to: ticksPerQuarter * 2)
        let file = try AVAudioFile(forReading: url)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        XCTAssertEqual(buffer.samples()[1_000], 0.5, accuracy: 1e-4)
        XCTAssertEqual(buffer.samples()[q + 1_000], 0, accuracy: 1e-6)
    }

    func testCurvesMatchLaneValuesAcrossTempoChanges() {
        var project = Fixture.project([])
        project.tempoChanges = [TempoChange(tick: 1_000, bpm: 70), TempoChange(tick: 2_500, bpm: 180)]
        let tempo = TempoMap(project: project)
        let automation = lane(.volume, [(0, 0.1, .linear), (3_000, 0.9, .hold), (4_000, 0.3, .linear), (5_000, 0.6, .linear)])
        var builder = CurveBuilder()
        let range = builder.add(automation, tempo: tempo)
        let curves = builder.build()
        defer { curves.deallocate() }
        for tick in stride(from: Tick(0), through: 6_000, by: 50) {
            let sample = tempo.samples(at: tick)
            XCTAssertEqual(curves.value(range, at: sample), automation.value(at: tick)!, accuracy: 2e-4, "tick \(tick)")
        }
    }
}
