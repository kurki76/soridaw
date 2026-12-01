import DAWCore
import Foundation

/// How a normalised 0...1 effect parameter maps to a displayed unit.
/// Ranges, curves and defaults follow the effect table in docs/ARCHITECTURE.md.
struct EffectParameterSpec: Identifiable, Equatable {
    enum Unit: Equatable { case decibels, hertz, milliseconds, ratio, percent }
    enum Curve: Equatable { case linear, logarithmic }

    let key: String
    let label: String
    let unit: Unit
    let range: ClosedRange<Double>
    let curve: Curve
    let defaultValue: Double   // normalised

    var id: String { key }

    /// Normalised 0...1 → value in `unit`.
    func value(forNormalized n: Double) -> Double {
        let t = min(max(n, 0), 1)
        switch curve {
        case .linear:
            return range.lowerBound + t * (range.upperBound - range.lowerBound)
        case .logarithmic:
            return range.lowerBound * pow(range.upperBound / range.lowerBound, t)
        }
    }

    /// Value in `unit` → normalised 0...1 (clamped).
    func normalized(forValue v: Double) -> Double {
        let clamped = min(max(v, range.lowerBound), range.upperBound)
        switch curve {
        case .linear:
            return (clamped - range.lowerBound) / (range.upperBound - range.lowerBound)
        case .logarithmic:
            return log(clamped / range.lowerBound) / log(range.upperBound / range.lowerBound)
        }
    }

    func format(normalized n: Double) -> String {
        Self.format(value(forNormalized: n), unit: unit)
    }

    static func format(_ v: Double, unit: Unit) -> String {
        switch unit {
        case .decibels:
            let r = (v * 10).rounded() / 10
            let value = r == 0 ? 0 : r
            return value > 0 ? String(format: "+%.1f dB", value) : String(format: "%.1f dB", value)
        case .hertz:
            // Sub-10 Hz values (chorus rate) need decimals, audio-band values do not.
            return v >= 1000 ? String(format: "%.2f kHz", v / 1000)
                : v < 10 ? String(format: "%.2f Hz", v) : String(format: "%.0f Hz", v)
        case .milliseconds:
            return v >= 1000 ? String(format: "%.2f s", v / 1000)
                : v < 10 ? String(format: "%.1f ms", v) : String(format: "%.0f ms", v)
        case .ratio:
            return String(format: "%.1f:1", v)
        case .percent:
            return String(format: "%.0f%%", v * 100)
        }
    }
}

extension EffectParameterSpec {
    /// Parameter table per effect kind, in display order (names from docs/ARCHITECTURE.md).
    static func specs(for kind: EffectKind) -> [EffectParameterSpec] {
        switch kind {
        case .eq:
            return [
                .init(key: "lowGain", label: "저역", unit: .decibels, range: -12...12, curve: .linear, defaultValue: 0.5),
                .init(key: "midGain", label: "중역", unit: .decibels, range: -12...12, curve: .linear, defaultValue: 0.5),
                .init(key: "midFreq", label: "중역 주파수", unit: .hertz, range: 200...8000, curve: .logarithmic,
                      defaultValue: 0.5),
                .init(key: "highGain", label: "고역", unit: .decibels, range: -12...12, curve: .linear, defaultValue: 0.5),
            ]
        case .compressor:
            return [
                .init(key: "threshold", label: "스레숄드", unit: .decibels, range: -40...0, curve: .linear,
                      defaultValue: 0.5),
                .init(key: "ratio", label: "비율", unit: .ratio, range: 1...20, curve: .logarithmic, defaultValue: 0.37),
                .init(key: "attack", label: "어택", unit: .milliseconds, range: 0.1...200, curve: .logarithmic,
                      defaultValue: 0.5),
                .init(key: "release", label: "릴리스", unit: .milliseconds, range: 10...3000, curve: .logarithmic,
                      defaultValue: 0.5),
                .init(key: "makeup", label: "메이크업", unit: .decibels, range: 0...24, curve: .linear, defaultValue: 0),
            ]
        case .delay:
            return [
                .init(key: "time", label: "시간", unit: .milliseconds, range: 1...2000, curve: .logarithmic,
                      defaultValue: 0.8),
                .init(key: "feedback", label: "피드백", unit: .percent, range: 0...0.95, curve: .linear, defaultValue: 0.4),
                .init(key: "mix", label: "믹스", unit: .percent, range: 0...1, curve: .linear, defaultValue: 0.3),
            ]
        case .reverb:
            return [
                .init(key: "size", label: "크기", unit: .percent, range: 0...1, curve: .linear, defaultValue: 0.5),
                .init(key: "mix", label: "믹스", unit: .percent, range: 0...1, curve: .linear, defaultValue: 0.3),
            ]
        case .distortion:
            // Contract v2 rows: drive is input gain, tone is the output low-pass corner.
            return [
                .init(key: "drive", label: "드라이브", unit: .decibels, range: 0...40, curve: .linear, defaultValue: 0.3),
                .init(key: "tone", label: "톤 (고역 차단)", unit: .hertz, range: 1000...12000, curve: .logarithmic, defaultValue: 0.5),
                .init(key: "mix", label: "믹스", unit: .percent, range: 0...1, curve: .linear, defaultValue: 1),
                .init(key: "output", label: "출력", unit: .decibels, range: -24...6, curve: .linear, defaultValue: 0.8),
            ]
        case .chorus:
            // Contract v3 rows (docs/ARCHITECTURE.md effect table).
            return [
                .init(key: "rate", label: "속도", unit: .hertz, range: 0.05...5, curve: .logarithmic, defaultValue: 0.4),
                .init(key: "depth", label: "깊이", unit: .percent, range: 0...1, curve: .linear, defaultValue: 0.5),
                .init(key: "mix", label: "믹스", unit: .percent, range: 0...1, curve: .linear, defaultValue: 0.5),
            ]
        case .limiter:
            return [
                .init(key: "ceiling", label: "최대 레벨 (실링)", unit: .decibels, range: -12...0, curve: .linear, defaultValue: 0.9),
                .init(key: "release", label: "릴리스", unit: .milliseconds, range: 10...1000, curve: .logarithmic,
                      defaultValue: 0.3),
            ]
        case .gate:
            return [
                .init(key: "threshold", label: "열림 레벨 (스레숄드)", unit: .decibels, range: -80...0, curve: .linear, defaultValue: 0.4),
                .init(key: "attack", label: "어택", unit: .milliseconds, range: 0.1...50, curve: .logarithmic,
                      defaultValue: 0.3),
                .init(key: "release", label: "릴리스", unit: .milliseconds, range: 10...2000, curve: .logarithmic,
                      defaultValue: 0.4),
            ]
        }
    }

    /// Stored value, or the spec default when the key is missing.
    static func normalized(_ slot: EffectSlot, key: String) -> Double {
        if let v = slot.parameters[key] { return min(max(v, 0), 1) }
        return specs(for: slot.kind).first { $0.key == key }?.defaultValue ?? 0
    }

    /// A new slot with every parameter populated with its default.
    static func defaultSlot(kind: EffectKind) -> EffectSlot {
        let params = Dictionary(uniqueKeysWithValues: specs(for: kind).map { ($0.key, $0.defaultValue) })
        return EffectSlot(kind: kind, parameters: params)
    }
}

extension EffectKind {
    var displayName: String {
        switch self {
        case .eq: return "EQ"
        case .compressor: return "컴프레서"
        case .delay: return "딜레이"
        case .reverb: return "리버브"
        case .distortion: return "디스토션"
        case .chorus: return "코러스"
        case .limiter: return "리미터"
        case .gate: return "게이트"
        }
    }

    var symbolName: String {
        switch self {
        case .eq: return "slider.vertical.3"
        case .compressor: return "arrow.down.right.and.arrow.up.left"
        case .delay: return "repeat"
        case .reverb: return "dot.radiowaves.left.and.right"
        case .distortion: return "flame"
        case .chorus: return "water.waves"
        case .limiter: return "rectangle.compress.vertical"
        case .gate: return "door.left.hand.closed"
        }
    }
}
