import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

/// Sustain, modulation and pitch bend in the synth (sequenced and live).
final class MIDIControllerTests: XCTestCase {
    private let q = Fixture.samplesPerQuarter

    private func track(noteLength: Tick = ticksPerQuarter * 4, regionLength: Tick = ticksPerQuarter * 4,
                       waveform: SynthPatch.Waveform = .sine, cutoff: Double = 20_000,
                       controllers: [MIDIControlEvent]) -> Track {
        var track = Fixture.sineTrack(length: regionLength)
        track.synth?.waveform = waveform
        track.synth?.cutoff = cutoff
        track.synth?.release = 0.01
        track.regions[0].content = .midi(notes: [MIDINote(pitch: 69, velocity: 127, start: 0, length: noteLength)])
        track.regions[0].midiControllers = controllers
        return track
    }

    func testPitchBendRaisesTwoSemitones() throws {
        let bent = track(controllers: [MIDIControlEvent(tick: ticksPerQuarter, kind: .pitchBend, value: 1)])
        let samples = try Fixture.render(Fixture.project([bent]), to: ticksPerQuarter * 3).samples()
        XCTAssertEqual(Analysis.frequency(samples[2_000..<22_000], sampleRate: 48_000), 440, accuracy: 0.5)
        XCTAssertEqual(Analysis.frequency(samples[(q + 2_000)..<(q + 22_000)], sampleRate: 48_000),
                       440 * pow(2, 2.0 / 12), accuracy: 0.5)
        let down = track(controllers: [MIDIControlEvent(tick: 0, kind: .pitchBend, value: -0.5)])
        let lowered = try Fixture.render(Fixture.project([down]), to: ticksPerQuarter).samples()
        XCTAssertEqual(Analysis.frequency(lowered[2_000..<22_000], sampleRate: 48_000), 440 * pow(2, -1.0 / 12), accuracy: 0.5)
    }

    func testSustainHoldsNotesUntilPedalUp() throws {
        let pedal = track(noteLength: ticksPerQuarter, controllers: [
            MIDIControlEvent(tick: 0, kind: .controlChange(64), value: 1),
            MIDIControlEvent(tick: ticksPerQuarter * 2, kind: .controlChange(64), value: 0),
        ])
        let samples = try Fixture.render(Fixture.project([pedal]), to: ticksPerQuarter * 3).samples()
        XCTAssertGreaterThan(Analysis.peak(samples[(q + 1_000)..<(2 * q - 1_000)]), 0.2, "held past the note-off")
        XCTAssertEqual(Analysis.peak(samples[(2 * q + 1_000)...]), 0, accuracy: 1e-4, "released at pedal up")
    }

    func testRegionEndLiftsAHeldPedal() throws {
        let pedal = track(noteLength: ticksPerQuarter / 2, regionLength: ticksPerQuarter,
                          controllers: [MIDIControlEvent(tick: 0, kind: .controlChange(64), value: 1)])
        let samples = try Fixture.render(Fixture.project([pedal]), to: ticksPerQuarter * 2).samples()
        XCTAssertGreaterThan(Analysis.peak(samples[(q / 2 + 1_000)..<(q - 1_000)]), 0.2)
        XCTAssertEqual(Analysis.peak(samples[(q + 1_000)...]), 0, accuracy: 1e-4)
    }

    func testModulationOpensTheFilter() throws {
        let harmonic = 440.0 * 7
        func level(_ controllers: [MIDIControlEvent]) throws -> Double {
            let saw = track(waveform: .saw, cutoff: 500, controllers: controllers)
            let samples = try Fixture.render(Fixture.project([saw]), to: ticksPerQuarter).samples()
            return Analysis.magnitude(of: harmonic, in: samples[4_800..<20_000], sampleRate: 48_000)
        }
        let closed = try level([])
        let open = try level([MIDIControlEvent(tick: 0, kind: .controlChange(1), value: 1)])
        XCTAssertGreaterThan(open, closed * 4, "4 octaves up: the 7th harmonic passes")
    }

    func testControllersAreChasedWhenStartingMidRegion() throws {
        let bent = track(controllers: [MIDIControlEvent(tick: 0, kind: .pitchBend, value: 1)])
        let samples = try Fixture.render(Fixture.project([bent]), from: ticksPerQuarter, to: ticksPerQuarter * 2).samples()
        XCTAssertEqual(Analysis.frequency(samples[2_000..<22_000], sampleRate: 48_000), 440 * pow(2, 2.0 / 12), accuracy: 0.5)
    }

    func testLiveControllersReachLiveVoices() throws {
        var live = Fixture.sineTrack()
        live.regions = []
        let renderer = try OfflineRenderer(project: Fixture.project([live]), bundleURL: nil)
        let synth = try XCTUnwrap(renderer.graph.strips[live.id]?.synth)
        synth.liveNotes.push(LiveNote(pitch: 0, velocity: 0, isOn: false, controller: .pitchBend, value: 1))
        synth.liveNotes.push(LiveNote(pitch: 69, velocity: 127, isOn: true))
        let samples = try renderer.renderBuffer(from: 0, to: ticksPerQuarter).samples()
        XCTAssertEqual(Analysis.frequency(samples[2_000..<22_000], sampleRate: 48_000), 440 * pow(2, 2.0 / 12), accuracy: 0.5)
    }

    func testOnlyVoicedControllersAreSequenced() {
        var region = Region(name: "R", start: 0, length: 960, content: .midi(notes: []))
        region.midiControllers = [MIDIControlEvent(tick: 10, kind: .controlChange(7), value: 1),
                                  MIDIControlEvent(tick: 20, kind: .channelPressure, value: 1),
                                  MIDIControlEvent(tick: 30, kind: .controlChange(64), value: 1),
                                  MIDIControlEvent(tick: 2_000, kind: .controlChange(1), value: 1)] // past the end
        let events = NoteSequenceBuilder.controllerEvents(for: region, tempo: TempoMap(sampleRate: 48_000, tempoBPM: 120))
        XCTAssertEqual(events.map(\.controller), [.sustain, .sustain])
        XCTAssertEqual(events.map(\.value), [1, 0], "pedal lifted at the region end")
        XCTAssertEqual(events.last?.time, 24_000)
    }
}
