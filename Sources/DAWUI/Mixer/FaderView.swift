import AppKit
import SwiftUI

/// Vertical volume fader with a dB scale. Drag edits a local value; release commits once.
/// Double-click returns to 0 dB. ⌥-drag for fine control.
struct FaderView: View {
    let gain: Double
    let label: String
    let onCommit: (Double) -> Void

    /// Live position while dragging; resets automatically if the gesture is cancelled.
    @GestureState private var dragPosition: Double?
    @Environment(\.colorScheme) private var scheme

    private static let thumbHeight: CGFloat = 22
    private static let scaleWidth: CGFloat = 22
    private static let fineFactor: Double = 0.25

    private var position: Double { dragPosition ?? MixerMath.faderPosition(forGain: gain) }

    var body: some View {
        GeometryReader { geo in
            let travel = max(1, geo.size.height - Self.thumbHeight)
            ZStack(alignment: .topLeading) {
                scale(height: geo.size.height, travel: travel)
                track(height: geo.size.height)
                thumb
                    .offset(x: Self.scaleWidth + 2, y: CGFloat(1 - position) * travel)
            }
            // Children are positioned with offsets, so size the hit area explicitly.
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(drag(travel: travel))
            .onTapGesture(count: 2) { onCommit(1) }
        }
        .frame(width: Self.scaleWidth + 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(MixerMath.formatGain(gain)) dB")
        .accessibilityAdjustableAction { direction in
            let db = MixerMath.gainToDB(gain)
            let base = db.isFinite ? db : MixerMath.floorDB
            let next = base + (direction == .increment ? 1 : -1)
            onCommit(min(MixerMath.maxGain, MixerMath.dbToGain(next)))
        }
        .help("볼륨 \(MixerMath.formatGain(gain)) dB · 더블클릭하면 0 dB")
    }

    private func drag(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .updating($dragPosition) { value, state, _ in
                state = position(after: value, travel: travel)
            }
            .onEnded { value in
                onCommit(MixerMath.gain(forFaderPosition: position(after: value, travel: travel)))
            }
    }

    /// The store value does not change during a drag (commit on release), so it is the drag origin.
    private func position(after value: DragGesture.Value, travel: CGFloat) -> Double {
        let factor = NSEvent.modifierFlags.contains(.option) ? Self.fineFactor : 1
        let delta = -Double(value.translation.height / travel) * factor
        return min(1, max(0, MixerMath.faderPosition(forGain: gain) + delta))
    }

    private func scale(height: CGFloat, travel: CGFloat) -> some View {
        let palette = ThemePalette(scheme)
        return Canvas { ctx, _ in
            for db in MixerMath.faderMarks {
                let y = Self.thumbHeight / 2 + CGFloat(1 - MixerMath.faderPosition(forDB: db)) * travel
                var tick = Path()
                tick.move(to: CGPoint(x: Self.scaleWidth - 4, y: y))
                tick.addLine(to: CGPoint(x: Self.scaleWidth, y: y))
                ctx.stroke(tick, with: .color(palette.secondaryText), lineWidth: 1)
                let text = db > 0 ? "+\(Int(db))" : "\(Int(db))"
                ctx.draw(Text(text).font(.system(size: 8).monospacedDigit())
                    .foregroundColor(db == 0 ? palette.text : palette.secondaryText),
                         at: CGPoint(x: Self.scaleWidth - 6, y: y), anchor: .trailing)
            }
        }
        .frame(width: Self.scaleWidth, height: height)
        .accessibilityHidden(true)
    }

    private func track(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(ThemePalette(scheme).well)
            .frame(width: 3, height: max(0, height - Self.thumbHeight))
            .offset(x: Self.scaleWidth + 2 + 12, y: Self.thumbHeight / 2)
    }

    private var thumb: some View {
        RoundedRectangle(cornerRadius: SoriRadius.small)
            .fill(ThemePalette(scheme).faderThumb)
            .overlay(Rectangle().fill(SoriColor.text).frame(height: 1.5))
            .overlay(RoundedRectangle(cornerRadius: SoriRadius.small).stroke(dragPosition == nil ? SoriColor.divider : SoriColor.accent))
            .frame(width: 26, height: Self.thumbHeight)
    }
}

/// Compact horizontal pan control (-1...1). Release commits; double-click centres.
struct PanControl: View {
    let pan: Double
    let label: String
    let onCommit: (Double) -> Void

    @GestureState private var dragValue: Double?
    @Environment(\.colorScheme) private var scheme

    private static let width: CGFloat = 64
    private var value: Double { dragValue ?? pan }

    private func panValue(after v: DragGesture.Value) -> Double {
        min(1, max(-1, pan + Double(v.translation.width / (Self.width / 2))))
    }

    var body: some View {
        VStack(spacing: 2) {
            let palette = ThemePalette(scheme)
            Canvas { ctx, size in
                let mid = size.width / 2
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: size.height / 2 - 2, width: size.width, height: 4),
                              cornerRadius: 2), with: .color(palette.well))
                let x = mid + CGFloat(value) * (mid - 3)
                let fill = CGRect(x: min(mid, x), y: size.height / 2 - 2, width: abs(x - mid), height: 4)
                ctx.fill(Path(fill), with: .color(palette.accent))
                ctx.fill(Path(CGRect(x: mid - 0.5, y: 1, width: 1, height: size.height - 2)),
                         with: .color(palette.secondaryText))
                ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: size.height / 2 - 4, width: 8, height: 8)),
                         with: .color(palette.text))
            }
            .frame(width: Self.width, height: 12)
            Text(MixerMath.formatPan(value))
                .font(SoriFont.captionNumber)
                .foregroundStyle(SoriColor.secondaryText)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .updating($dragValue) { v, state, _ in state = panValue(after: v) }
                .onEnded { v in onCommit((panValue(after: v) * 100).rounded() / 100) }
        )
        .onTapGesture(count: 2) { onCommit(0) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(MixerMath.formatPan(pan))
        .accessibilityAdjustableAction { direction in
            onCommit(min(1, max(-1, pan + (direction == .increment ? 0.05 : -0.05))))
        }
        .help("팬 \(MixerMath.formatPan(pan)) · 더블클릭하면 가운데")
    }
}
