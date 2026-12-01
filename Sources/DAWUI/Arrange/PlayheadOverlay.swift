import DAWCore
import SwiftUI

/// Playhead line and cycle shading over the timeline, polled from the engine at 30 Hz.
/// Kept separate from the region canvas so playback never forces a full redraw.
struct PlayheadOverlay: View {
    let engine: any AudioEngineControlling
    let ui: ArrangeViewState

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            PlayheadLayer(transport: engine.transport, ui: ui)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PlayheadLayer: View {
    let transport: TransportState
    let ui: ArrangeViewState
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = ThemePalette(scheme)
        let scrollX = ui.scrollX
        let scale = ui.scale
        Canvas { ctx, size in
            if transport.isCycleEnabled {
                let x0 = scale.x(transport.cycleStart) - scrollX
                let x1 = scale.x(transport.cycleEnd) - scrollX
                ctx.fill(Path(CGRect(x: x0, y: 0, width: max(0, x1 - x0), height: size.height)),
                         with: .color(palette.accent.opacity(0.05)))
            }
            let x = (scale.x(transport.position) - scrollX).rounded()
            guard x >= -1, x <= size.width + 1 else { return }
            let color = transport.isRecording ? palette.record : palette.accent
            ctx.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1.5, height: size.height)), with: .color(color))
        }
        .onChange(of: transport.position) { _, tick in
            if transport.isPlaying { ui.follow(tick: tick) }
        }
    }
}
