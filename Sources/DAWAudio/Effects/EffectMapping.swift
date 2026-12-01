import AVFoundation
import AudioToolbox
import DAWCore

/// Maps normalised 0...1 effect parameters (docs/ARCHITECTURE.md) onto Apple audio units.
enum EffectMapping {
    /// Default normalised value for every documented parameter (docs/ARCHITECTURE.md, contract v2).
    static let defaults: [EffectKind: [String: Double]] = [
        .eq: ["lowGain": 0.5, "midGain": 0.5, "midFreq": 0.5, "highGain": 0.5],
        .compressor: ["threshold": 0.5, "ratio": 0.37, "attack": 0.5, "release": 0.5, "makeup": 0],
        .delay: ["time": 0.8, "feedback": 0.4, "mix": 0.3],
        .reverb: ["size": 0.5, "mix": 0.3],
        .distortion: ["drive": 0.3, "tone": 0.5, "mix": 1, "output": 0.8],
        .chorus: ["rate": 0.4, "depth": 0.5, "mix": 0.5], // v3
        .limiter: ["ceiling": 0.9, "release": 0.3],
        .gate: ["threshold": 0.4, "attack": 0.3, "release": 0.4],
    ]

    // EQ
    static let eqGainRangeDB = 12.0
    static let eqLowFrequency: Float = 100
    static let eqHighFrequency: Float = 8_000
    static let eqMidFrequencyRange = (min: 200.0, max: 8_000.0)
    static let eqMidBandwidthOctaves: Float = 1
    // Compressor (AUDynamicsProcessor)
    static let thresholdRangeDB = (min: -40.0, max: 0.0)
    static let ratioRange = (min: 1.0, max: 20.0)
    /// Head room used to approximate a ratio: `maximum / ratio`, clamped to `minimum`.
    static let headRoomRangeDB = (min: 0.5, max: 30.0)
    static let attackRangeSeconds = (min: 0.0001, max: 0.2)
    static let releaseRangeSeconds = (min: 0.01, max: 3.0)
    static let makeupMaxDB = 24.0
    // Delay
    static let delayTimeRangeSeconds = (min: 0.001, max: 2.0)
    static let delayMaxFeedbackPercent = 95.0
    // Reverb
    static let reverbPresets: [AVAudioUnitReverbPreset] = [.smallRoom, .mediumRoom, .largeRoom, .mediumHall, .largeHall, .cathedral]
    // Distortion
    static let driveRangeDB = (min: 0.0, max: 40.0)
    static let toneRangeHz = (min: 1_000.0, max: 12_000.0)
    static let outputRangeDB = (min: -24.0, max: 6.0)
    // Chorus, limiter, gate (contract v3)
    static let chorusRateRangeHz = (min: 0.05, max: 5.0)
    static let limiterCeilingRangeDB = (min: -12.0, max: 0.0)
    static let limiterReleaseRangeSeconds = (min: 0.01, max: 1.0)
    static let gateThresholdRangeDB = (min: -80.0, max: 0.0)
    static let gateAttackRangeSeconds = (min: 0.0001, max: 0.05)
    static let gateReleaseRangeSeconds = (min: 0.01, max: 2.0)

    /// Parameters that can be automated, per kind, in the order used by `native(_:key:_:)`.
    /// For the in-process kinds this is also the kernel's parameter order.
    /// (Reverb `size` switches factory presets, which is not real-time safe: not automatable.)
    static let automatableKeys: [EffectKind: [String]] = [
        .eq: ["lowGain", "midGain", "midFreq", "highGain"],
        .compressor: ["threshold", "ratio", "attack", "release", "makeup"],
        .delay: ["time", "feedback", "mix"],
        .reverb: ["mix"],
        .distortion: ["drive", "tone", "mix", "output"],
        .chorus: ["rate", "depth", "mix"],
        .limiter: ["ceiling", "release"],
        .gate: ["threshold", "attack", "release"],
    ]

    /// Kinds rendered by in-process kernels (`KernelAudioUnit`).
    static func kernelKind(_ kind: EffectKind) -> KernelAudioUnit.Kind? {
        switch kind {
        case .distortion: .distortion
        case .chorus: .chorus
        case .limiter: .limiter
        case .gate: .gate
        default: nil
        }
    }

    /// Native value (the unit's own scale) of the `key`-th automatable parameter for a
    /// normalised value. Pure and allocation free (used on the render thread).
    static func native(_ kind: EffectKind, key: Int, _ t: Double) -> Double {
        switch (kind, key) {
        case (.eq, 2): logLerp(t, eqMidFrequencyRange)
        case (.eq, _): Double(eqGain(t))
        case (.compressor, 0): lerp(t, thresholdRangeDB)
        case (.compressor, 1): headRoom(forRatio: compressorRatio(t))
        case (.compressor, 2): logLerp(t, attackRangeSeconds)
        case (.compressor, 3): logLerp(t, releaseRangeSeconds)
        case (.compressor, _): t * makeupMaxDB
        case (.delay, 0): logLerp(t, delayTimeRangeSeconds)
        case (.delay, 1): t * delayMaxFeedbackPercent
        case (.delay, _): t * 100
        case (.reverb, _): t * 100
        case (.distortion, 0): decibelsToGain(lerp(t, driveRangeDB))
        case (.distortion, 1): logLerp(t, toneRangeHz)
        case (.distortion, 2): t
        case (.distortion, _): decibelsToGain(lerp(t, outputRangeDB))
        case (.chorus, 0): logLerp(t, chorusRateRangeHz)
        case (.chorus, _): t
        case (.limiter, 0): decibelsToGain(lerp(t, limiterCeilingRangeDB))
        case (.limiter, _): logLerp(t, limiterReleaseRangeSeconds)
        case (.gate, 0): decibelsToGain(lerp(t, gateThresholdRangeDB))
        case (.gate, 1): logLerp(t, gateAttackRangeSeconds)
        case (.gate, _): logLerp(t, gateReleaseRangeSeconds)
        }
    }

    /// Audio unit parameter (global scope) behind the `key`-th automatable parameter of an Apple unit.
    static func audioUnitParameter(_ kind: EffectKind, key: Int) -> AudioUnitParameterID? {
        switch kind {
        case .eq:
            let band = AudioUnitParameterID([0, 1, 1, 2][key])
            return key == 2 ? AudioUnitParameterID(kAUNBandEQParam_Frequency) + band
                : AudioUnitParameterID(kAUNBandEQParam_Gain) + band
        case .compressor:
            return [kDynamicsProcessorParam_Threshold, kDynamicsProcessorParam_HeadRoom, kDynamicsProcessorParam_AttackTime,
                    kDynamicsProcessorParam_ReleaseTime, kDynamicsProcessorParam_OverallGain].map(AudioUnitParameterID.init)[key]
        case .delay:
            return [kDelayParam_DelayTime, kDelayParam_Feedback, kDelayParam_WetDryMix].map(AudioUnitParameterID.init)[key]
        case .reverb:
            return AudioUnitParameterID(kReverb2Param_DryWetMix)
        default:
            return nil
        }
    }

    static func value(_ name: String, in slot: EffectSlot) -> Double {
        let raw = slot.parameters[name] ?? defaults[slot.kind]?[name] ?? 0.5
        return raw.isFinite ? min(max(raw, 0), 1) : 0.5
    }

    static func lerp(_ t: Double, _ range: (min: Double, max: Double)) -> Double {
        range.min + (range.max - range.min) * t
    }

    static func logLerp(_ t: Double, _ range: (min: Double, max: Double)) -> Double {
        range.min * pow(range.max / range.min, t)
    }

    /// -12 dB at 0, 0 dB at 0.5, +12 dB at 1.
    static func eqGain(_ t: Double) -> Float { Float((t * 2 - 1) * eqGainRangeDB) }

    /// Target compression ratio (n:1) for a normalised value.
    static func compressorRatio(_ t: Double) -> Double { logLerp(t, ratioRange) }

    /// AUDynamicsProcessor has no ratio: lower head room compresses harder.
    static func headRoom(forRatio ratio: Double) -> Double {
        min(max(headRoomRangeDB.max / max(ratio, 1), headRoomRangeDB.min), headRoomRangeDB.max)
    }

    static func decibelsToGain(_ dB: Double) -> Double { pow(10, dB / 20) }

    static func reverbPreset(size: Double) -> AVAudioUnitReverbPreset {
        let index = min(Int(size * Double(reverbPresets.count)), reverbPresets.count - 1)
        return reverbPresets[index]
    }

    static let dynamicsDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_DynamicsProcessor,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0, componentFlagsMask: 0)
}

/// One effect slot's audio unit plus the last settings applied to it.
final class EffectUnit {
    let slotID: UUID
    let kind: EffectKind
    let node: AVAudioUnit
    private var appliedReverbPreset: AVAudioUnitReverbPreset?

    init(slot: EffectSlot) {
        slotID = slot.id
        kind = slot.kind
        switch slot.kind {
        case .eq:
            let eq = AVAudioUnitEQ(numberOfBands: 3)
            eq.bands[0].filterType = .lowShelf
            eq.bands[0].frequency = EffectMapping.eqLowFrequency
            eq.bands[1].filterType = .parametric
            eq.bands[1].bandwidth = EffectMapping.eqMidBandwidthOctaves
            eq.bands[2].filterType = .highShelf
            eq.bands[2].frequency = EffectMapping.eqHighFrequency
            eq.bands.forEach { $0.bypass = false }
            node = eq
        case .compressor:
            node = AVAudioUnitEffect(audioComponentDescription: EffectMapping.dynamicsDescription)
        case .delay:
            node = AVAudioUnitDelay()
        case .reverb:
            node = AVAudioUnitReverb()
        case .distortion, .chorus, .limiter, .gate:
            node = KernelAudioUnit.makeNode(EffectMapping.kernelKind(slot.kind)!)
        }
        apply(slot)
    }

    /// The in-process kernel's parameters (distortion, chorus, limiter, gate).
    var kernelParameters: AtomicDoubleArray? { (KernelAudioUnit.kernel(of: node) as? ParameterizedKernel)?.parameters }

    /// Applies bypass and parameters in place (safe while running). Keys in `automated` are
    /// left to the render thread's automation.
    func apply(_ slot: EffectSlot, automated: Set<String> = []) {
        (node as? AVAudioUnitEffect)?.bypass = slot.isBypassed
        let v = { (name: String) in EffectMapping.value(name, in: slot) }
        if let parameters = kernelParameters {
            for (index, key) in (EffectMapping.automatableKeys[kind] ?? []).enumerated() where !automated.contains(key) {
                parameters[index] = EffectMapping.native(kind, key: index, v(key))
            }
            return
        }
        let keep = { (key: String) in !automated.contains(key) }
        switch node {
        case let eq as AVAudioUnitEQ:
            if keep("lowGain") { eq.bands[0].gain = EffectMapping.eqGain(v("lowGain")) }
            if keep("midGain") { eq.bands[1].gain = EffectMapping.eqGain(v("midGain")) }
            if keep("midFreq") { eq.bands[1].frequency = Float(EffectMapping.logLerp(v("midFreq"), EffectMapping.eqMidFrequencyRange)) }
            if keep("highGain") { eq.bands[2].gain = EffectMapping.eqGain(v("highGain")) }
        case let delay as AVAudioUnitDelay:
            if keep("time") { delay.delayTime = EffectMapping.logLerp(v("time"), EffectMapping.delayTimeRangeSeconds) }
            if keep("feedback") { delay.feedback = Float(v("feedback") * EffectMapping.delayMaxFeedbackPercent) }
            if keep("mix") { delay.wetDryMix = Float(v("mix") * 100) }
        case let reverb as AVAudioUnitReverb:
            let preset = EffectMapping.reverbPreset(size: v("size"))
            if preset != appliedReverbPreset {
                reverb.loadFactoryPreset(preset)
                appliedReverbPreset = preset
                // Loading a preset resets the mix.
                reverb.wetDryMix = Float(v("mix") * 100)
            }
            if keep("mix") { reverb.wetDryMix = Float(v("mix") * 100) }
        default:
            applyDynamics(v, keep: keep)
        }
    }

    private func applyDynamics(_ v: (String) -> Double, keep: (String) -> Bool) {
        guard let tree = node.auAudioUnit.parameterTree else { return }
        for (index, key) in (EffectMapping.automatableKeys[.compressor] ?? []).enumerated() where keep(key) {
            guard let id = EffectMapping.audioUnitParameter(.compressor, key: index),
                  let parameter = tree.parameter(withAddress: AUParameterAddress(id)) else { continue }
            let value = EffectMapping.native(.compressor, key: index, v(key))
            parameter.value = AUValue(min(max(Float(value), parameter.minValue), parameter.maxValue))
        }
    }

    /// Value of a dynamics-processor parameter (for tests and diagnostics).
    func dynamicsParameter(_ id: AudioUnitParameterID) -> Float? {
        node.auAudioUnit.parameterTree?.parameter(withAddress: AUParameterAddress(id))?.value
    }

    /// Valid range of an Apple unit parameter (main thread), used to clamp automation.
    func parameterRange(_ id: AudioUnitParameterID) -> (min: Float, max: Float) {
        if let parameter = node.auAudioUnit.parameterTree?.parameter(withAddress: AUParameterAddress(id)) {
            return (parameter.minValue, parameter.maxValue)
        }
        return (-.greatestFiniteMagnitude, .greatestFiniteMagnitude)
    }
}
