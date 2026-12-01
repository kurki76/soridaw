import AppKit
import SwiftUI

/// Vertical volume fader with a dB scale. Drag edits a local value; release commits once.
/// Double-click returns to 0 dB. ⌥-drag for fine control.
struct FaderView: View {
    let gain: Double
    let label: String
    let onCommit: (Double) -> Void

    @State private var dragStart: Double?
    @State private var dragPosition: Double?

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
            .onChanged { value in
                let start = dragStart ?? MixerMath.faderPosition(forGain: gain)
                if dragStart == nil { dragStart = start }
                let factor = NSEvent.modifierFlags.contains(.option) ? Self.fineFactor : 1
                let delta = -Double(value.translation.height / travel) * factor
                dragPosition = min(1, max(0, start + delta))
            }
            .onEnded { _ in
                if let p = dragPosition { onCommit(MixerMath.gain(forFaderPosition: p)) }
                dragStart = nil
                dragPosition = nil
            }
    }

    private func scale(height: CGFloat, travel: CGFloat) -> some View {
        Canvas { ctx, _ in
            for db in MixerMath.faderMarks {
                let y = Self.thumbHeight / 2 + CGFloat(1 - MixerMath.faderPosition(forDB: db)) * travel
                var tick = Path()
                tick.move(to: CGPoint(x: Self.scaleWidth - 4, y: y))
                tick.addLine(to: CGPoint(x: Self.scaleWidth, y: y))
                ctx.stroke(tick, with: .color(EditorStyle.secondaryText), lineWidth: 1)
                let text = db > 0 ? "+\(Int(db))" : "\(Int(db))"
                ctx.draw(Text(text).font(.system(size: 8).monospacedDigit())
                    .foregroundColor(db == 0 ? EditorStyle.text : EditorStyle.secondaryText),
                         at: CGPoint(x: Self.scaleWidth - 6, y: y), anchor: .trailing)
            }
        }
        .frame(width: Self.scaleWidth, height: height)
        .accessibilityHidden(true)
    }

    private func track(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(Color.black.opacity(0.45))
            .frame(width: 3, height: max(0, height - Self.thumbHeight))
            .offset(x: Self.scaleWidth + 2 + 12, y: Self.thumbHeight / 2)
    }

    private var thumb: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(Color(hex: 0x3A3F49))
            .overlay(Rectangle().fill(EditorStyle.text).frame(height: 1.5))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(dragPosition == nil ? EditorStyle.divider : EditorStyle.accent))
            .frame(width: 26, height: Self.thumbHeight)
    }
}

/// Compact horizontal pan control (-1...1). Release commits; double-click centres.
struct PanControl: View {
    let pan: Double
    let label: String
    let onCommit: (Double) -> Void

    @State private var dragValue: Double?
    @State private var dragStart: Double?

    private static let width: CGFloat = 64
    private var value: Double { dragValue ?? pan }

    var body: some View {
        VStack(spacing: 2) {
            Canvas { ctx, size in
                let mid = size.width / 2
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: size.height / 2 - 2, width: size.width, height: 4),
                              cornerRadius: 2), with: .color(Color.black.opacity(0.45)))
                let x = mid + CGFloat(value) * (mid - 3)
                let fill = CGRect(x: min(mid, x), y: size.height / 2 - 2, width: abs(x - mid), height: 4)
                ctx.fill(Path(fill), with: .color(EditorStyle.accent))
                ctx.fill(Path(CGRect(x: mid - 0.5, y: 1, width: 1, height: size.height - 2)),
                         with: .color(EditorStyle.secondaryText))
                ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: size.height / 2 - 4, width: 8, height: 8)),
                         with: .color(EditorStyle.text))
            }
            .frame(width: Self.width, height: 12)
            Text(MixerMath.formatPan(value))
                .font(EditorStyle.numberFont)
                .foregroundStyle(EditorStyle.secondaryText)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { v in
                    let start = dragStart ?? pan
                    if dragStart == nil { dragStart = start }
                    dragValue = min(1, max(-1, start + Double(v.translation.width / (Self.width / 2))))
                }
                .onEnded { _ in
                    if let v = dragValue { onCommit((v * 100).rounded() / 100) }
                    dragValue = nil
                    dragStart = nil
                }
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
