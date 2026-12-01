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
        .chorus: ["rate": 0.4, "depth": 0.5, "mix": 0.5],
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
        case .distortion:
            node = DistortionAudioUnit.makeNode()
        case .chorus, .limiter, .gate:
            // TODO(M3, audio-engine): real units per docs/ARCHITECTURE.md. Lead stub: bypassed 1-band EQ (pass-through).
            let passThrough = AVAudioUnitEQ(numberOfBands: 1)
            passThrough.bands[0].bypass = true
            node = passThrough
        }
        apply(slot)
    }

    /// Applies bypass and parameters in place (safe while running).
    func apply(_ slot: EffectSlot) {
        (node as? AVAudioUnitEffect)?.bypass = slot.isBypassed
        let v = { (name: String) in EffectMapping.value(name, in: slot) }
        switch node {
        case _ where [.chorus, .limiter, .gate].contains(kind):
            break // TODO(M3, audio-engine): lead stub
        case _ where kind == .distortion:
            (node.auAudioUnit as? DistortionAudioUnit)?.settings.apply(
                driveDB: EffectMapping.lerp(v("drive"), EffectMapping.driveRangeDB),
                toneHz: EffectMapping.logLerp(v("tone"), EffectMapping.toneRangeHz),
                mix: v("mix"),
                outputDB: EffectMapping.lerp(v("output"), EffectMapping.outputRangeDB))
        case let eq as AVAudioUnitEQ:
            eq.bands[0].gain = EffectMapping.eqGain(v("lowGain"))
            eq.bands[1].gain = EffectMapping.eqGain(v("midGain"))
            eq.bands[1].frequency = Float(EffectMapping.logLerp(v("midFreq"), EffectMapping.eqMidFrequencyRange))
            eq.bands[2].gain = EffectMapping.eqGain(v("highGain"))
        case let delay as AVAudioUnitDelay:
            delay.delayTime = EffectMapping.logLerp(v("time"), EffectMapping.delayTimeRangeSeconds)
            delay.feedback = Float(v("feedback") * EffectMapping.delayMaxFeedbackPercent)
            delay.wetDryMix = Float(v("mix") * 100)
        case let reverb as AVAudioUnitReverb:
            let preset = EffectMapping.reverbPreset(size: v("size"))
            if preset != appliedReverbPreset {
                reverb.loadFactoryPreset(preset)
                appliedReverbPreset = preset
            }
            reverb.wetDryMix = Float(v("mix") * 100)
        default:
            applyDynamics(v)
        }
    }

    private func applyDynamics(_ v: (String) -> Double) {
        guard let tree = node.auAudioUnit.parameterTree else { return }
        let settings: [(AudioUnitParameterID, Double)] = [
            (AudioUnitParameterID(kDynamicsProcessorParam_Threshold), EffectMapping.lerp(v("threshold"), EffectMapping.thresholdRangeDB)),
            (AudioUnitParameterID(kDynamicsProcessorParam_HeadRoom), EffectMapping.headRoom(forRatio: EffectMapping.compressorRatio(v("ratio")))),
            (AudioUnitParameterID(kDynamicsProcessorParam_AttackTime), EffectMapping.logLerp(v("attack"), EffectMapping.attackRangeSeconds)),
            (AudioUnitParameterID(kDynamicsProcessorParam_ReleaseTime), EffectMapping.logLerp(v("release"), EffectMapping.releaseRangeSeconds)),
            (AudioUnitParameterID(kDynamicsProcessorParam_OverallGain), v("makeup") * EffectMapping.makeupMaxDB),
        ]
        for (id, value) in settings {
            guard let parameter = tree.parameter(withAddress: AUParameterAddress(id)) else { continue }
            parameter.value = AUValue(min(max(Float(value), parameter.minValue), parameter.maxValue))
        }
    }

    /// Value of a dynamics-processor parameter (for tests and diagnostics).
    func dynamicsParameter(_ id: AudioUnitParameterID) -> Float? {
        node.auAudioUnit.parameterTree?.parameter(withAddress: AUParameterAddress(id))?.value
    }
}
