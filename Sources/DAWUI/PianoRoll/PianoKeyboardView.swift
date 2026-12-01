import SwiftUI

/// Vertical keyboard on the left of the grid. Pressing a key auditions it via the engine.
struct PianoKeyboardView: View {
    let layout: PianoRollLayout
    /// Content y at the top of the viewport (follows the grid's vertical scroll).
    let originY: CGFloat
    /// Pitches of the selected notes, drawn with a marker.
    let highlighted: Set<Int>
    let onNoteOn: (Int) -> Void
    let onNoteOff: (Int) -> Void

    @State private var pressed: Int?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            ctx.translateBy(x: 0, y: -originY)
            let visible = CGRect(x: 0, y: originY, width: size.width, height: size.height)
            draw(ctx, visible: visible)
        }
        .frame(width: PianoRollLayout.keyboardWidth)
        .clipped()
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let pitch = layout.pitch(atY: value.location.y + originY)
                    guard pitch != pressed else { return }
                    if let old = pressed { onNoteOff(old) }
                    onNoteOn(pitch)
                    pressed = pitch
                }
                .onEnded { _ in
                    if let old = pressed { onNoteOff(old) }
                    pressed = nil
                }
        )
        .onDisappear {
            // Never leave a note hanging if the dock switches mid-press.
            if let held = pressed { onNoteOff(held) }
            pressed = nil
        }
        .accessibilityElement()
        .accessibilityLabel("건반")
        .accessibilityHint("누르면 음을 미리 듣습니다")
        .accessibilityAddTraits(.allowsDirectInteraction)
    }

    private func draw(_ ctx: GraphicsContext, visible: CGRect) {
        let palette = ThemePalette(scheme)
        let width = PianoRollLayout.keyboardWidth
        for pitch in layout.pitches(inY: visible.minY, visible.maxY) {
            let isBlack = PianoRollLayout.isBlackKey(pitch)
            let y = layout.y(pitch: pitch)
            let keyWidth = isBlack ? width * 0.62 : width
            let rect = CGRect(x: 0, y: y, width: keyWidth, height: layout.keyHeight)
            let fill: Color
            if pitch == pressed { fill = palette.accent }
            else { fill = isBlack ? palette.blackKey : palette.whiteKey }
            if isBlack {
                ctx.fill(Path(CGRect(x: 0, y: y, width: width, height: layout.keyHeight)),
                         with: .color(palette.whiteKey))
            }
            ctx.fill(Path(rect.insetBy(dx: 0, dy: 0.5)), with: .color(fill))
            if highlighted.contains(pitch) {
                let marker = CGRect(x: width - 4, y: y + 1, width: 3, height: layout.keyHeight - 2)
                ctx.fill(Path(marker), with: .color(palette.accent))
            }
            if pitch % 12 == 0, layout.keyHeight >= 10 {
                let label = Text(PianoRollLayout.noteName(pitch))
                    .font(.system(size: 9, weight: .medium)).foregroundColor(palette.keyLabel)
                ctx.draw(label, at: CGPoint(x: width - 6, y: y + layout.keyHeight / 2), anchor: .trailing)
            }
        }
        var edge = Path()
        edge.move(to: CGPoint(x: width - 0.5, y: visible.minY))
        edge.addLine(to: CGPoint(x: width - 0.5, y: visible.maxY))
        ctx.stroke(edge, with: .color(palette.divider), lineWidth: 1)
    }
}
