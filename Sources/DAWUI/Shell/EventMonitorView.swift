import AppKit
import SwiftUI

/// Invisible AppKit bridge that observes scroll-wheel, pinch and key events for the region it covers.
/// It never takes part in hit-testing, so SwiftUI gestures underneath keep working.
/// Handlers return `true` to consume the event.
struct EventMonitorView: NSViewRepresentable {
    var onScroll: ((NSEvent, CGPoint) -> Bool)?
    var onMagnify: ((NSEvent, CGPoint) -> Bool)?
    /// Receives key-downs for this window while no text field is being edited.
    var onKeyDown: ((NSEvent) -> Bool)?

    func makeNSView(context: Context) -> MonitorView {
        let v = MonitorView()
        update(v)
        return v
    }

    func updateNSView(_ nsView: MonitorView, context: Context) { update(nsView) }

    static func dismantleNSView(_ nsView: MonitorView, coordinator: ()) { nsView.removeMonitor() }

    private func update(_ v: MonitorView) {
        v.onScroll = onScroll
        v.onMagnify = onMagnify
        v.onKeyDown = onKeyDown
    }

    final class MonitorView: NSView {
        var onScroll: ((NSEvent, CGPoint) -> Bool)?
        var onMagnify: ((NSEvent, CGPoint) -> Bool)?
        var onKeyDown: ((NSEvent) -> Bool)?
        private var monitor: Any?

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .keyDown]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event) ? nil : event
            }
        }

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, !isHiddenOrHasHiddenAncestor else { return false }
            switch event.type {
            case .keyDown:
                guard let onKeyDown, window.isKeyWindow, !Self.isEditingText(in: window) else { return false }
                return onKeyDown(event)
            case .scrollWheel, .magnify:
                let p = convert(event.locationInWindow, from: nil)
                guard bounds.contains(p) else { return false }
                return (event.type == .scrollWheel ? onScroll : onMagnify)?(event, p) ?? false
            default:
                return false
            }
        }

        /// True while a text field / text view has keyboard focus.
        static func isEditingText(in window: NSWindow) -> Bool {
            window.firstResponder is NSText
        }
    }
}
