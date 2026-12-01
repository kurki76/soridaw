import DAWCore
import SwiftUI

/// Velocity stems under the grid. Dragging paints velocity onto the notes under the pointer
/// (only selected notes when there is a selection). Preview is local; committed on release.
struct VelocityLaneView: View {
    let notes: [MIDINote]
    let selection: Set<UUID>
    let layout: PianoRollLayout
    let originX: CGFloat
    let color: Color
    @Binding var preview: [MIDINote]?
    let onCommit: ([MIDINote]) -> Void

    @Environment(\.colorScheme) private var scheme

    private static let hitSlop: CGFloat = 5
    private static let topPadding: CGFloat = 6

    var body: some View {
        Canvas { ctx, size in
            ctx.translateBy(x: -originX, y: 0)
            let visible = CGRect(x: originX, y: 0, width: size.width, height: size.height)
            draw(ctx, visible: visible)
        }
        .frame(height: PianoRollLayout.velocityLaneHeight)
        .clipped()
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in paint(at: value.location) }
                .onEnded { _ in
                    if let edited = preview, edited != notes { onCommit(edited) }
                    preview = nil
                }
        )
        .accessibilityElement()
        .accessibilityLabel("벨로시티 레인")
        .accessibilityHint("노트 위치에서 위아래로 끌어 세기를 바꿉니다")
    }

    private func velocity(atY y: CGFloat) -> Int {
        let usable = PianoRollLayout.velocityLaneHeight - Self.topPadding
        let fraction = 1 - (y - Self.topPadding) / usable
        return Int((fraction * 127).rounded())
    }

    private func paint(at location: CGPoint) {
        let base = preview ?? notes
        let x = location.x + originX
        let targets = Set(base.filter { note in
            (selection.isEmpty || selection.contains(note.id)) && abs(layout.x(note.start) - x) <= Self.hitSlop
        }.map(\.id))
        guard !targets.isEmpty else { return }
        preview = NoteEditing.setVelocity(base, ids: targets, to: velocity(atY: location.y))
    }

    private func draw(_ ctx: GraphicsContext, visible: CGRect) {
        let palette = ThemePalette(scheme)
        ctx.fill(Path(visible), with: .color(palette.panel))
        let usable = visible.height - Self.topPadding
        for fraction in [0.25, 0.5, 0.75] {
            let y = Self.topPadding + usable * (1 - fraction)
            var line = Path()
            line.move(to: CGPoint(x: visible.minX, y: y))
            line.addLine(to: CGPoint(x: visible.maxX, y: y))
            ctx.stroke(line, with: .color(palette.divider.opacity(0.6)), lineWidth: 1)
        }
        for note in preview ?? notes {
            let x = layout.x(note.start)
            guard x >= visible.minX - 4, x <= visible.maxX + 4 else { continue }
            let h = usable * CGFloat(note.velocity) / 127
            let isSelected = selection.contains(note.id)
            let stemColor = isSelected ? palette.accent : color
            ctx.fill(Path(CGRect(x: x, y: visible.height - h, width: 2, height: h)), with: .color(stemColor))
            ctx.fill(Path(ellipseIn: CGRect(x: x - 3, y: visible.height - h - 3, width: 7, height: 7)),
                     with: .color(stemColor))
        }
        var top = Path()
        top.move(to: CGPoint(x: visible.minX, y: 0.5))
        top.addLine(to: CGPoint(x: visible.maxX, y: 0.5))
        ctx.stroke(top, with: .color(palette.divider), lineWidth: 1)
    }
}
