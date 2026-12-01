import Foundation
import DAWCore

/// Per-block synth parameters derived from a `SynthPatch` (no allocation).
struct SynthParameters {
    var waveform: SynthPatch.Waveform
    var attackStep: Float
    var decayStep: Float
    var sustain: Float
    var releaseSamples: Float
    // TPT state-variable low-pass coefficients.
    var filterA1: Float
    var filterA2: Float
    var filterA3: Float

    static let minimumEnvelopeSeconds = 0.001
    static let filterDamping = 1.414_213_5 // 1/Q, Q = 0.707 (Butterworth)
    /// CC1 at full opens the cutoff by this many octaves.
    static let modulationOctaves = 4.0
    /// Pitch bend range either way.
    static let bendSemitones = 2.0

    /// Frequency ratio for a pitch-bend value (-1...1).
    @inline(__always)
    static func pitchScale(bend: Float) -> Double { pow(2, Double(bend) * bendSemitones / 12) }

    init(patch: SynthPatch, sampleRate: Double, modulation: Float = 0) {
        waveform = patch.waveform
        let attack = max(patch.attack, Self.minimumEnvelopeSeconds) * sampleRate
        let decay = max(patch.decay, Self.minimumEnvelopeSeconds) * sampleRate
        sustain = Float(min(max(patch.sustain, 0), 1))
        attackStep = Float(1.0 / attack)
        decayStep = Float((1.0 - Double(sustain)) / decay)
        releaseSamples = Float(max(patch.release, Self.minimumEnvelopeSeconds) * sampleRate)
        let modulated = patch.cutoff * pow(2, Double(min(max(modulation, 0), 1)) * Self.modulationOctaves)
        let cutoff = min(max(modulated, 20), sampleRate * 0.45)
        let g = tan(Double.pi * cutoff / sampleRate)
        let a1 = 1.0 / (1.0 + g * (g + Self.filterDamping))
        filterA1 = Float(a1)
        filterA2 = Float(g * a1)
        filterA3 = Float(g * g * a1)
    }
}

enum EnvelopeStage: UInt8 { case attack, decay, sustain, release }

/// One synth voice. A trivial (POD) type so voices live in preallocated memory.
struct SynthVoice {
    static let outputScale: Float = 0.25

    var isActive = false
    var isSequenced = false
    /// Note-off arrived while the sustain pedal was down: released when the pedal lifts.
    var isSustained = false
    var pitch: UInt8 = 0
    var gain: Float = 0
    var phase: Double = 0
    var increment: Double = 0
    var stage: EnvelopeStage = .attack
    var level: Float = 0
    var releaseStep: Float = 0
    var startOrder: Int64 = 0
    var filterState1: Float = 0
    var filterState2: Float = 0

    var isReleased: Bool { stage == .release }

    mutating func start(pitch: UInt8, velocity: UInt8, sequenced: Bool, order: Int64, sampleRate: Double) {
        self = SynthVoice()
        isActive = true
        isSequenced = sequenced
        self.pitch = pitch
        gain = Float(velocity) / 127 * Self.outputScale
        increment = Self.frequency(of: pitch) / sampleRate
        startOrder = order
    }

    mutating func release(params: SynthParameters) {
        isSustained = false
        guard isActive, stage != .release else { return }
        stage = .release
        releaseStep = max(level, 1e-6) / max(params.releaseSamples, 1)
    }

    static func frequency(of pitch: UInt8) -> Double { 440.0 * pow(2.0, (Double(pitch) - 69.0) / 12.0) }

    /// Renders and adds `count` samples into `out`.
    @inline(__always)
    mutating func render(into out: UnsafeMutablePointer<Float>, count: Int, params: SynthParameters, pitchScale: Double = 1) {
        guard isActive else { return }
        let step = increment * pitchScale
        for i in 0..<count {
            advanceEnvelope(params)
            if !isActive { return }
            let raw = oscillator(params.waveform, step)
            phase += step
            if phase >= 1 { phase -= 1 }
            // State-variable low-pass (topology-preserving transform).
            let v3 = raw - filterState2
            let v1 = params.filterA1 * filterState1 + params.filterA2 * v3
            let v2 = filterState2 + params.filterA2 * filterState1 + params.filterA3 * v3
            filterState1 = 2 * v1 - filterState1
            filterState2 = 2 * v2 - filterState2
            out[i] += v2 * level * gain
        }
    }

    @inline(__always)
    private mutating func advanceEnvelope(_ params: SynthParameters) {
        switch stage {
        case .attack:
            level += params.attackStep
            if level >= 1 { level = 1; stage = .decay }
        case .decay:
            level -= params.decayStep
            if level <= params.sustain { level = params.sustain; stage = .sustain }
        case .sustain:
            level = params.sustain
        case .release:
            level -= releaseStep
            if level <= 0 { level = 0; isActive = false }
        }
    }

    @inline(__always)
    private func oscillator(_ waveform: SynthPatch.Waveform, _ increment: Double) -> Float {
        let p = phase
        switch waveform {
        case .sine:
            return Float(sin(2 * Double.pi * p))
        case .saw:
            return Float(2 * p - 1 - Self.polyBLEP(p, increment))
        case .square:
            var value: Double = p < 0.5 ? 1 : -1
            value += Self.polyBLEP(p, increment)
            let shifted = p + 0.5
            value -= Self.polyBLEP(shifted >= 1 ? shifted - 1 : shifted, increment)
            return Float(value)
        case .triangle:
            return Float(4 * abs(p - 0.5) - 1)
        }
    }

    /// Polynomial band-limited step correction for saw/square discontinuities.
    @inline(__always)
    private static func polyBLEP(_ t: Double, _ dt: Double) -> Double {
        guard dt > 0 else { return 0 }
        if t < dt {
            let x = t / dt
            return x + x - x * x - 1
        }
        if t > 1 - dt {
            let x = (t - 1) / dt
            return x * x + x + x + 1
        }
        return 0
    }
}
