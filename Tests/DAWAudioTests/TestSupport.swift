import AVFoundation
import XCTest
import DAWCore
@testable import DAWAudio

/// Helpers shared by the offline-render tests.
enum Fixture {
    static let sampleRate = 48_000.0
    /// At 120 BPM one quarter note (960 ticks) is 0.5 s = 24 000 samples.
    static let samplesPerQuarter = 24_000

    static func sineTrack(pitch: UInt8 = 69, start: Tick = 0, length: Tick = ticksPerQuarter * 4,
                          velocity: UInt8 = 127, name: String = "Synth") -> Track {
        var track = Track(name: name, kind: .instrument)
        track.synth = SynthPatch(waveform: .sine, attack: 0.001, decay: 0.001, sustain: 1, release: 0.001, cutoff: 20_000)
        let note = MIDINote(pitch: pitch, velocity: velocity, start: 0, length: length)
        track.regions = [Region(name: "Notes", start: start, length: length, content: .midi(notes: [note]))]
        return track
    }

    static func project(_ tracks: [Track], tempo: Double = 120) -> Project {
        var project = Project(name: "Test", tempoBPM: tempo)
        project.tracks = tracks
        return project
    }

    static func render(_ project: Project, bundleURL: URL? = nil, from: Tick = 0, to: Tick,
                       settings: TransportSettings = TransportSettings()) throws -> AVAudioPCMBuffer {
        try OfflineRenderer(project: project, bundleURL: bundleURL).renderBuffer(from: from, to: to, settings: settings)
    }

    /// Creates `<tmp>/<uuid>.soridaw/audio/` and returns the bundle URL.
    static func makeBundle() throws -> URL {
        let bundle = FileManager.default.temporaryDirectory
            .appendingPathComponent("SoriDAWTests-\(UUID().uuidString).soridaw", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("audio"), withIntermediateDirectories: true)
        return bundle
    }

    /// Writes a mono float WAV whose samples are produced by `sample(frame)`.
    static func writeWAV(named name: String, in bundle: URL, frames: Int, sampleRate: Double = sampleRate,
                         sample: (Int) -> Float) throws {
        let url = bundle.appendingPathComponent("audio").appendingPathComponent(name)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate,
                                       AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
                                       AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for frame in 0..<frames { buffer.floatChannelData![0][frame] = sample(frame) }
        try file.write(from: buffer)
    }
}

extension AVAudioPCMBuffer {
    func samples(channel: Int = 0) -> [Float] {
        Array(UnsafeBufferPointer(start: floatChannelData![channel], count: Int(frameLength)))
    }
}

enum Analysis {
    static func firstIndex(above threshold: Float, in samples: [Float]) -> Int? {
        samples.firstIndex { abs($0) > threshold }
    }

    static func rms(_ samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    }

    static func peak(_ samples: ArraySlice<Float>) -> Float { samples.map(abs).max() ?? 0 }

    /// Frequency from rising zero crossings with linear interpolation.
    static func frequency(_ samples: ArraySlice<Float>, sampleRate: Double) -> Double {
        var crossings: [Double] = []
        var previous = samples.first ?? 0
        for (index, value) in zip(samples.indices.dropFirst(), samples.dropFirst()) {
            if previous < 0, value >= 0 {
                let fraction = Double(-previous / (value - previous))
                crossings.append(Double(index - 1) + fraction)
            }
            previous = value
        }
        guard let first = crossings.first, let last = crossings.last, crossings.count > 1 else { return 0 }
        return Double(crossings.count - 1) * sampleRate / (last - first)
    }

    /// Magnitude of one frequency component (Goertzel), normalised to sine amplitude.
    static func magnitude(of frequency: Double, in samples: ArraySlice<Float>, sampleRate: Double) -> Double {
        let coefficient = 2 * cos(2 * Double.pi * frequency / sampleRate)
        var s1 = 0.0, s2 = 0.0
        for value in samples {
            let s0 = Double(value) + coefficient * s1 - s2
            s2 = s1; s1 = s0
        }
        let power = s1 * s1 + s2 * s2 - coefficient * s1 * s2
        return 2 * power.squareRoot() / Double(samples.count)
    }
}

enum AVAudioFormatFactory {
    static let stereo = AVAudioFormat(standardFormatWithSampleRate: Fixture.sampleRate, channels: 2)!
}

enum AVAudioTimeHost {
    static func ticks(forSeconds seconds: Double) -> UInt64 { AVAudioTime.hostTime(forSeconds: seconds) }
}
