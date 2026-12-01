import SwiftUI

/// Thin draggable scroll indicator for the custom-scrolled timeline.
struct ScrollerBar: View {
    let axis: Axis
    let contentLength: CGFloat
    let viewportLength: CGFloat
    let offset: CGFloat
    let onScroll: (CGFloat) -> Void

    @State private var dragStartOffset: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let track = axis == .horizontal ? geo.size.width : geo.size.height
            let scrollable = max(0, contentLength - viewportLength)
            let thumb = max(24, track * min(1, viewportLength / max(contentLength, 1)))
            let travel = max(1, track - thumb)
            let pos = scrollable > 0 ? offset / scrollable * travel : 0

            ZStack(alignment: .topLeading) {
                Color.clear
                if scrollable > 0 {
                    Capsule()
                        .fill(SoriColor.secondaryText.opacity(dragStartOffset == nil ? 0.35 : 0.6))
                        .frame(width: axis == .horizontal ? thumb : SoriLayout.scrollerThickness - 3,
                               height: axis == .horizontal ? SoriLayout.scrollerThickness - 3 : thumb)
                        .offset(x: axis == .horizontal ? pos : 1.5, y: axis == .horizontal ? 1.5 : pos)
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                let start = dragStartOffset ?? offset
                                dragStartOffset = start
                                let d = axis == .horizontal ? v.translation.width : v.translation.height
                                onScroll(min(max(0, start + d / travel * scrollable), scrollable))
                            }
                            .onEnded { _ in dragStartOffset = nil })
                }
            }
        }
        .frame(width: axis == .vertical ? SoriLayout.scrollerThickness : nil,
               height: axis == .horizontal ? SoriLayout.scrollerThickness : nil)
        .accessibilityElement()
        .accessibilityLabel(axis == .horizontal ? "가로 스크롤" : "세로 스크롤")
        .accessibilityValue(contentLength > viewportLength
            ? "\(Int((offset / max(1, contentLength - viewportLength) * 100).rounded()))%" : "전체 표시")
        .accessibilityAdjustableAction { direction in
            let stepSize = viewportLength * 0.8
            let next = direction == .increment ? offset + stepSize : offset - stepSize
            onScroll(min(max(0, next), max(0, contentLength - viewportLength)))
        }
    }
}
