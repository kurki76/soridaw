import DAWCore
import SwiftUI

/// Per-meter peak-hold memory. A plain reference so 30 Hz updates do not invalidate views.
@MainActor
final class MeterHoldState {
    var left = PeakHold()
    var right = PeakHold()

    func update(_ level: MeterLevel, now: TimeInterval) {
        left = left.updated(peak: level.peakLeft, now: now)
        right = right.updated(peak: level.peakRight, now: now)
    }

    func resetClip() {
        left = left.resetClip()
        right = right.resetClip()
    }
}

/// Stereo peak meter polled from the engine at ~30 Hz, with peak hold and a clip latch.
struct PolledMeter: View {
    let engine: any AudioEngineControlling
    /// nil = master bus.
    let trackID: UUID?
    let label: String

    @State private var hold = MeterHoldState()
    private static let refresh: TimeInterval = 1.0 / 30

    var body: some View {
        TimelineView(.animation(minimumInterval: Self.refresh)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            let level = engine.meter(for: trackID)
            let _ = hold.update(level, now: now)
            VStack(spacing: 2) {
                ClipIndicator(isClipped: hold.left.didClip || hold.right.didClip) { hold.resetClip() }
                MeterBars(left: MixerMath.meterPosition(forPeak: level.peakLeft),
                          right: MixerMath.meterPosition(forPeak: level.peakRight),
                          holdLeft: hold.left.position(at: now),
                          holdRight: hold.right.position(at: now))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label) 미터")
            .accessibilityValue(meterDescription(level))
            .accessibilityAddTraits(.updatesFrequently)
        }
    }

    private func meterDescription(_ level: MeterLevel) -> String {
        let peak = max(level.peakLeft, level.peakRight)
        return "피크 \(MixerMath.formatGain(Double(peak))) dB"
    }
}

private struct ClipIndicator: View {
    let isClipped: Bool
    let onReset: () -> Void

    var body: some View {
        Button(action: onReset) {
            Text("CLIP")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(isClipped ? SoriColor.text : SoriColor.secondaryText.opacity(0.5))
                .frame(maxWidth: .infinity, minHeight: 12)
                .background(isClipped ? SoriColor.record : SoriColor.divider,
                            in: RoundedRectangle(cornerRadius: 2))
        }
        .buttonStyle(.plain)
        .help("클리핑 표시 (클릭해 지우기)")
        .accessibilityLabel(isClipped ? "클리핑 발생, 지우기" : "클리핑 없음")
    }
}

/// Two vertical bars (L/R) with hold markers. Positions are 0...1 of the meter scale.
struct MeterBars: View {
    let left: Double
    let right: Double
    let holdLeft: Double
    let holdRight: Double

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = ThemePalette(scheme)
        return Canvas { ctx, size in
            let gap: CGFloat = 2
            let barWidth = (size.width - gap) / 2
            drawBar(ctx, palette: palette, x: 0, width: barWidth, height: size.height, level: left, hold: holdLeft)
            drawBar(ctx, palette: palette, x: barWidth + gap, width: barWidth, height: size.height, level: right, hold: holdRight)
        }
        .frame(width: 10)
    }

    private func drawBar(_ ctx: GraphicsContext, palette: ThemePalette, x: CGFloat, width: CGFloat, height: CGFloat,
                         level: Double, hold: Double) {
        ctx.fill(Path(CGRect(x: x, y: 0, width: width, height: height)), with: .color(palette.well))
        let zeroY = height * (1 - MixerMath.meterPosition(forDB: 0))
        let warnY = height * (1 - MixerMath.meterPosition(forDB: -6))
        let top = height * (1 - level)
        // Segment colours: positive below -6 dB, accent to 0 dB, record colour above 0 dB.
        let segments: [(from: CGFloat, to: CGFloat, color: Color)] = [
            (max(top, warnY), height, palette.positive),
            (max(top, zeroY), warnY, palette.accent),
            (top, zeroY, palette.record),
        ]
        for s in segments where s.to > s.from {
            ctx.fill(Path(CGRect(x: x, y: s.from, width: width, height: s.to - s.from)), with: .color(s.color))
        }
        if hold > 0 {
            let y = height * (1 - hold)
            let color = y < zeroY ? palette.record : palette.text
            ctx.fill(Path(CGRect(x: x, y: y, width: width, height: 1.5)), with: .color(color))
        }
    }
}
