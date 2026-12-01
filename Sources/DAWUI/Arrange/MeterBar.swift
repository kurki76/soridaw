import DAWCore
import SwiftUI

/// Horizontal stereo peak meter (−60 dB … +6 dB), polled from the engine at 30 Hz.
struct MeterBar: View {
    let engine: any AudioEngineControlling
    let trackID: UUID?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            MeterBarShape(level: engine.meter(for: trackID))
        }
        .accessibilityHidden(true)
    }
}

struct MeterBarShape: View {
    let level: MeterLevel
    @Environment(\.colorScheme) private var scheme

    static let floorDB: Float = -60
    static let ceilingDB: Float = 6

    /// Linear peak → 0...1 position on the meter scale.
    static func position(_ peak: Float) -> CGFloat {
        guard peak > 0 else { return 0 }
        let db = 20 * log10(peak)
        return CGFloat(min(max((db - floorDB) / (ceilingDB - floorDB), 0), 1))
    }

    var body: some View {
        let palette = ThemePalette(scheme)
        Canvas { ctx, size in
            let gap: CGFloat = 1
            let h = (size.height - gap) / 2
            let warn = Self.position(pow(10, -12 / 20)) * size.width
            let clip = Self.position(1) * size.width
            for (row, peak) in [level.peakLeft, level.peakRight].enumerated() {
                let y = CGFloat(row) * (h + gap)
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: h)), with: .color(palette.divider))
                let w = Self.position(peak) * size.width
                let segments: [(CGFloat, CGFloat, Color)] = [
                    (0, min(w, warn), palette.positive),
                    (warn, min(w, clip), palette.accent),
                    (clip, w, palette.record),
                ]
                for (x0, x1, color) in segments where x1 > x0 {
                    ctx.fill(Path(CGRect(x: x0, y: y, width: x1 - x0, height: h)), with: .color(color))
                }
            }
        }
    }
}
