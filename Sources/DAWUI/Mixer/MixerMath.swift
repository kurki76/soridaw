import Foundation

/// Gain / dB / fader conversions used by the mixer. Pure functions only.
enum MixerMath {
    /// Bottom of the fader and meter scales. Below this is treated as silence.
    static let floorDB: Double = -60
    /// Track volume is linear 0...2, i.e. +6.02 dB at the top.
    static let maxGain: Double = 2
    static let maxDB: Double = 20 * log10(maxGain)
    /// Meters show a little headroom above 0 dBFS.
    static let meterTopDB: Double = 6
    static let faderMarks: [Double] = [6, 0, -6, -12, -24, -36, -48, -60]
    static let meterMarks: [Double] = [6, 0, -6, -12, -24, -36, -48]

    static func gainToDB(_ gain: Double) -> Double {
        guard gain > 0 else { return -.infinity }
        return 20 * log10(gain)
    }

    static func dbToGain(_ db: Double) -> Double {
        guard db.isFinite, db > floorDB else { return 0 }
        return pow(10, db / 20)
    }

    /// Fader position 0...1 is linear in dB between `floorDB` and `maxDB`; 0 means silence.
    static func faderPosition(forGain gain: Double) -> Double {
        let db = gainToDB(gain)
        guard db.isFinite, db > floorDB else { return 0 }
        return min(1, (db - floorDB) / (maxDB - floorDB))
    }

    static func gain(forFaderPosition position: Double) -> Double {
        let p = min(max(position, 0), 1)
        guard p > 0 else { return 0 }
        return min(maxGain, dbToGain(floorDB + p * (maxDB - floorDB)))
    }

    static func faderPosition(forDB db: Double) -> Double {
        min(1, max(0, (db - floorDB) / (maxDB - floorDB)))
    }

    /// Meter position 0...1 for a linear peak, scaled from `floorDB` to `meterTopDB`.
    static func meterPosition(forPeak peak: Float) -> Double {
        let db = gainToDB(Double(peak))
        guard db.isFinite else { return 0 }
        return min(1, max(0, (db - floorDB) / (meterTopDB - floorDB)))
    }

    static func meterPosition(forDB db: Double) -> Double {
        min(1, max(0, (db - floorDB) / (meterTopDB - floorDB)))
    }

    /// "-inf", "0.0", "+6.0", "-12.5" — always one decimal.
    static func formatDB(_ db: Double) -> String {
        guard db.isFinite, db > floorDB else { return "-inf" }
        let rounded = (db * 10).rounded() / 10
        let value = rounded == 0 ? 0 : rounded // avoid "-0.0"
        return value > 0 ? String(format: "+%.1f", value) : String(format: "%.1f", value)
    }

    static func formatGain(_ gain: Double) -> String { formatDB(gainToDB(gain)) }

    /// "C", "L25", "R100".
    static func formatPan(_ pan: Double) -> String {
        let percent = Int((min(max(pan, -1), 1) * 100).rounded())
        if percent == 0 { return "C" }
        return percent < 0 ? "L\(-percent)" : "R\(percent)"
    }
}

/// Peak-hold state for one meter channel. Holds the maximum for `holdTime`, then falls.
struct PeakHold: Equatable {
    static let holdTime: TimeInterval = 1.5
    static let fallPerSecond: Double = 0.5   // meter positions per second

    /// Peak that is currently being held (meter position 0...1).
    private(set) var heldPosition: Double = 0
    private(set) var heldAt: TimeInterval = 0
    /// True once anything reached 0 dBFS; cleared by `resetClip()`.
    private(set) var didClip = false

    /// Hold-marker position at `now`, accounting for the post-hold fall.
    func position(at now: TimeInterval) -> Double {
        let falling = max(0, now - heldAt - Self.holdTime)
        return max(0, heldPosition - falling * Self.fallPerSecond)
    }

    func updated(peak: Float, now: TimeInterval) -> PeakHold {
        var next = self
        let current = MixerMath.meterPosition(forPeak: peak)
        if peak >= 1 { next.didClip = true }
        if current >= position(at: now) {
            next.heldPosition = current
            next.heldAt = now
        }
        return next
    }

    func resetClip() -> PeakHold {
        var next = self
        next.didClip = false
        return next
    }
}
