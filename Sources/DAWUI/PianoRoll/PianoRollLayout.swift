import CoreGraphics
import DAWCore
import Foundation

/// Maps ticks ⇄ x and pitches ⇄ y for the piano roll content (pitch 127 at the top).
struct PianoRollLayout: Equatable {
    static let pitchCount = 128
    static let keyboardWidth: CGFloat = 56
    static let rulerHeight: CGFloat = 22
    static let velocityLaneHeight: CGFloat = 72
    static let resizeHandleWidth: CGFloat = 6
    static let zoomRange: ClosedRange<CGFloat> = 16...480
    static let keyHeightRange: ClosedRange<CGFloat> = 8...24
    /// Extra room after the region end so notes can be drawn past it.
    static let trailingBars: Tick = 2

    var pixelsPerQuarter: CGFloat = 96
    var keyHeight: CGFloat = 14

    var pixelsPerTick: CGFloat { pixelsPerQuarter / CGFloat(ticksPerQuarter) }
    var contentHeight: CGFloat { CGFloat(Self.pitchCount) * keyHeight }

    func x(_ tick: Tick) -> CGFloat { CGFloat(tick) * pixelsPerTick }
    func tick(atX x: CGFloat) -> Tick { Tick((x / pixelsPerTick).rounded(.down)) }
    func y(pitch: Int) -> CGFloat { CGFloat(127 - pitch) * keyHeight }

    func pitch(atY y: CGFloat) -> Int {
        let row = Int((y / keyHeight).rounded(.down))
        return min(max(127 - row, 0), 127)
    }

    func contentWidth(regionLength: Tick, signature: TimeSignature) -> CGFloat {
        x(regionLength + Self.trailingBars * BarBeatTick.ticksPerBar(signature))
    }

    func rect(for note: MIDINote) -> CGRect {
        CGRect(x: x(note.start), y: y(pitch: Int(note.pitch)),
               width: max(2, x(note.length)), height: keyHeight)
    }

    /// Pitch rows visible in a vertical span, clamped to 0...127.
    func pitches(inY minY: CGFloat, _ maxY: CGFloat) -> ClosedRange<Int> {
        pitch(atY: maxY)...pitch(atY: minY)
    }

    static func isBlackKey(_ pitch: Int) -> Bool {
        [1, 3, 6, 8, 10].contains(((pitch % 12) + 12) % 12)
    }

    /// "C4" for 60 (middle C = C4).
    static func noteName(_ pitch: Int) -> String {
        let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        return "\(names[((pitch % 12) + 12) % 12])\(pitch / 12 - 1)"
    }

    // MARK: Scrolling (the piano roll scrolls itself; see ScrollWheelMonitor)

    /// Keeps the viewport inside the content.
    static func clamp(origin: CGPoint, viewport: CGSize, content: CGSize) -> CGPoint {
        CGPoint(x: min(max(0, origin.x), max(0, content.width - viewport.width)),
                y: min(max(0, origin.y), max(0, content.height - viewport.height)))
    }

    /// Horizontal zoom by `factor`, keeping the tick under viewport x `anchorX` in place.
    func zoomed(by factor: CGFloat, originX: CGFloat, anchorX: CGFloat) -> (layout: PianoRollLayout, originX: CGFloat) {
        var next = self
        next.pixelsPerQuarter = min(max(pixelsPerQuarter * factor, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        let anchorTicks = (originX + anchorX) / pixelsPerTick
        return (next, anchorTicks * next.pixelsPerTick - anchorX)
    }

    /// Vertical origin that centres `pitch` in a viewport of `height`.
    func originY(centering pitch: Int, viewportHeight: CGFloat) -> CGFloat {
        y(pitch: pitch) + keyHeight / 2 - viewportHeight / 2
    }
}
