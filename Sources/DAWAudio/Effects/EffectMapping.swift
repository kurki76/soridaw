import AVFoundation
import AudioToolbox
import DAWCore

/// Maps normalised 0...1 effect parameters (docs/ARCHITECTURE.md) onto Apple audio units.
enum EffectMapping {
    /// Default normalised value for every documented parameter.
    static let defaults: [EffectKind: [String: Double]] = [
        .eq: ["lowGain": 0.5, "midGain": 0.5, "midFreq": 0.5, "highGain": 0.5],
        .compressor: ["threshold": 0.6, "ratio": 0.4, "attack": 0.2, "release": 0.3, "makeup": 0],
        .delay: ["time": 0.25, "feedback": 0.3, "mix": 0.3],
        .reverb: ["size": 0.5, "mix": 0.3],
    ]

    // EQ
    static let eqGainRangeDB = 12.0
    static let eqLowFrequency: Float = 100
    static let eqHighFrequency: Float = 8_000
    static let eqMidFrequencyRange = (min: 200.0, max: 8_000.0)
    static let eqMidBandwidthOctaves: Float = 1
    // Compressor (AUDynamicsProcessor)
    static let thresholdRangeDB = (min: -40.0, max: 0.0)
    static let headRoomRangeDB = (min: 0.5, max: 30.0)
    static let attackRangeSeconds = (min: 0.0005, max: 0.2)
    static let releaseRangeSeconds = (min: 0.01, max: 2.0)
    static let makeupMaxDB = 24.0
    // Delay
    static let delayTimeRangeSeconds = (min: 0.01, max: 2.0)
    static let delayMaxFeedbackPercent = 95.0
    // Reverb
    static let reverbPresets: [AVAudioUnitReverbPreset] = [.smallRoom, .mediumRoom, .largeRoom, .mediumHall, .largeHall, .cathedral]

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
            // TODO(M2, audio-engine): drive/tone/mix/output per docs/ARCHITECTURE.md. Lead stub: dry pass-through.
            node = AVAudioUnitDistortion()
        }
        apply(slot)
    }

    /// Applies bypass and parameters in place (safe while running).
    func apply(_ slot: EffectSlot) {
        (node as? AVAudioUnitEffect)?.bypass = slot.isBypassed
        let v = { (name: String) in EffectMapping.value(name, in: slot) }
        switch node {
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
        case let distortion as AVAudioUnitDistortion:
            distortion.wetDryMix = 0 // TODO(M2, audio-engine): lead stub
        default:
            applyDynamics(v)
        }
    }

    private func applyDynamics(_ v: (String) -> Double) {
        guard let tree = node.auAudioUnit.parameterTree else { return }
        let settings: [(AudioUnitParameterID, Double)] = [
            (AudioUnitParameterID(kDynamicsProcessorParam_Threshold), EffectMapping.lerp(v("threshold"), EffectMapping.thresholdRangeDB)),
            // Lower head room compresses harder, so a higher "ratio" means less head room.
            (AudioUnitParameterID(kDynamicsProcessorParam_HeadRoom), EffectMapping.logLerp(1 - v("ratio"), EffectMapping.headRoomRangeDB)),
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
