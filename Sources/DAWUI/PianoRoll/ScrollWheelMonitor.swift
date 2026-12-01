import AppKit
import SwiftUI

/// Scroll-wheel / trackpad delta in points (positive = content moves toward the start).
struct ScrollWheelDelta {
    var dx: CGFloat
    var dy: CGFloat
    var isZoom: Bool
}

/// Delivers scroll-wheel events to `handler` while the pointer hovers the modified view.
/// Used instead of `ScrollView` so the piano roll can keep its canvases viewport-sized.
private struct ScrollWheelModifier: ViewModifier {
    let handler: (ScrollWheelDelta) -> Void

    @State private var monitor = WheelMonitor()
    @State private var isHovering = false

    private static let lineScale: CGFloat = 12

    func body(content: Content) -> some View {
        // Refresh every render so the monitor never calls a stale closure (e.g. after a region switch).
        monitor.handler = handler
        return content
            .onHover { isHovering = $0 }
            .onAppear {
                monitor.start { [monitor] event in
                    guard isHovering else { return false }
                    let scale = event.hasPreciseScrollingDeltas ? 1 : Self.lineScale
                    var dx = event.scrollingDeltaX * scale
                    var dy = event.scrollingDeltaY * scale
                    // Plain mouse wheels scroll horizontally with ⇧.
                    if event.modifierFlags.contains(.shift), dx == 0 { swap(&dx, &dy) }
                    monitor.handler?(ScrollWheelDelta(dx: dx, dy: dy, isZoom: event.modifierFlags.contains(.command)))
                    return true
                }
            }
            .onDisappear { monitor.stop() }
    }
}

@MainActor
private final class WheelMonitor {
    private var token: Any?
    var handler: ((ScrollWheelDelta) -> Void)?

    func start(_ handle: @escaping @MainActor (NSEvent) -> Bool) {
        stop()
        // Local monitors run on the main thread.
        token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            nonisolated(unsafe) let e = event
            let consumed = MainActor.assumeIsolated { handle(e) }
            return consumed ? nil : event
        }
    }

    func stop() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
    }
}

extension View {
    func onScrollWheel(_ handler: @escaping (ScrollWheelDelta) -> Void) -> some View {
        modifier(ScrollWheelModifier(handler: handler))
    }
}
