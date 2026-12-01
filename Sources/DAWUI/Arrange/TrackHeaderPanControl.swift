import DAWCore
import SwiftUI

/// Compact pan bar in the track header: drag sideways to pan, double-click to centre, arrow keys via
/// accessibility adjust. In touch/latch mode a drag writes pan automation at the playhead instead of
/// changing the static pan (same rules as the header volume slider).
struct TrackHeaderPanControl: View {
    let session: SoriSession
    let track: Track

    static let width: CGFloat = 40
    /// Horizontal drag (px) that swings the pan by its whole range (L100 → R100).
    static let dragSpan: CGFloat = 120
    /// Values this close to the centre snap to C.
    static let centreDetent = 0.03
    static let accessibilityStep = 0.1

    @State private var draft: Double?
    @State private var dragOrigin: Double?
    @State private var isWriting = false

    var body: some View {
        let pan = draft ?? track.pan
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(roundedRect: rect, cornerRadius: SoriRadius.small), with: .color(SoriColor.background))
            let mid = size.width / 2
            let x = mid + CGFloat(pan) * (size.width / 2 - 1)
            let ink = isWriting ? SoriColor.record : SoriColor.token(.automation)
            ctx.fill(Path(CGRect(x: min(mid, x), y: size.height - 3, width: max(1, abs(x - mid)), height: 2)), with: .color(ink))
            ctx.fill(Path(CGRect(x: mid - 0.5, y: 1, width: 1, height: size.height - 2)), with: .color(SoriColor.divider))
            ctx.fill(Path(CGRect(x: x - 1, y: 1, width: 2, height: size.height - 2)), with: .color(ink))
            ctx.draw(Text(Self.label(pan)).font(.system(size: 8, weight: .semibold).monospacedDigit())
                .foregroundColor(SoriColor.secondaryText), at: CGPoint(x: mid, y: size.height / 2 - 1))
        }
        .frame(width: Self.width, height: 16)
        .overlay(RoundedRectangle(cornerRadius: SoriRadius.small).strokeBorder(SoriColor.divider, lineWidth: 1))
        .contentShape(Rectangle())
        .gesture(TapGesture(count: 2).onEnded { setStaticPan(0) }.exclusively(before: drag))
        .help("팬 (드래그, 더블클릭: 가운데) — 터치/래치에서는 움직이는 동안 오토메이션 기록")
        .accessibilityElement()
        .accessibilityLabel("팬")
        .accessibilityValue(Self.label(pan))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? Self.accessibilityStep : -Self.accessibilityStep
            setStaticPan(track.pan + step)
        }
    }

    /// "C", "L35", "R100".
    static func label(_ pan: Double) -> String {
        AutomationTargets.format((pan + 1) / 2, target: .pan, effects: [])
    }

    /// Pan after dragging `dx` px from `origin`, clamped to -1...1 with a small centre detent.
    static func dragged(from origin: Double, dx: CGFloat) -> Double {
        let v = min(max(origin + Double(dx / dragSpan) * 2, -1), 1)
        return abs(v) < centreDetent ? 0 : v
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { v in
                if dragOrigin == nil {
                    dragOrigin = track.pan
                    isWriting = session.beginPanAutomationWrite(trackID: track.id)
                }
                let value = Self.dragged(from: dragOrigin ?? track.pan, dx: v.translation.width)
                draft = value
                if isWriting { session.writePanAutomation(trackID: track.id, pan: value) }
            }
            .onEnded { _ in
                defer { draft = nil; dragOrigin = nil }
                if isWriting {
                    // Touch/latch: the pass is the edit; the static pan stays as it was.
                    isWriting = false
                    session.releasePanAutomationWrite()
                    return
                }
                if let value = draft { setStaticPan(value) }
            }
    }

    private func setStaticPan(_ value: Double) {
        let v = min(max(value, -1), 1)
        guard v != track.pan else { return }
        session.store.updateTrack(id: track.id, actionName: "Track Pan") { $0.pan = v }
    }
}
