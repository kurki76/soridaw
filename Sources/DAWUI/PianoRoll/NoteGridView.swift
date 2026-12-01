import AppKit
import DAWCore
import SwiftUI

/// The note grid viewport. `visibleRect` is the content rect being shown; drawing and
/// hit-testing translate by its origin, so long regions stay cheap to draw.
struct NoteGridView: View {
    let notes: [MIDINote]
    @Binding var preview: [MIDINote]?
    @Binding var selection: Set<UUID>
    let layout: PianoRollLayout
    let regionLength: Tick
    let signature: TimeSignature
    let grid: NoteGrid
    let tool: PianoRollTool
    let color: Color
    let visibleRect: CGRect
    let onCommit: ([MIDINote]) -> Void
    let onAudition: (MIDINote) -> Void
    let onFocus: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var session: NoteDragSession?
    @State private var marquee: (start: CGPoint, end: CGPoint)?
    @State private var lastClick: (time: Date, location: CGPoint)?
    @State private var pressLocation: CGPoint = .zero
    /// Max pointer travel (pt) between the two clicks of a double-click.
    private static let doubleClickSlop: CGFloat = 4
    /// Set when a double-click consumed the gesture; the rest of the drag is ignored.
    @State private var isConsumed = false
    @State private var priorSelection: Set<UUID> = []

    var body: some View {
        let palette = ThemePalette(scheme)
        return Canvas { ctx, _ in
            ctx.translateBy(x: -visibleRect.minX, y: -visibleRect.minY)
            PianoRollDrawing.drawBackground(ctx, palette: palette, layout: layout, visible: visibleRect)
            PianoRollDrawing.drawTimeGrid(ctx, palette: palette, layout: layout, visible: visibleRect, signature: signature,
                                          grid: grid.ticks)
            PianoRollDrawing.drawRegionEnd(ctx, palette: palette, layout: layout, visible: visibleRect, regionLength: regionLength)
            PianoRollDrawing.drawNotes(ctx, palette: palette, notes: preview ?? notes, selection: selection, layout: layout,
                                       visible: visibleRect, color: color)
            if let marquee { PianoRollDrawing.drawMarquee(ctx, palette: palette, from: marquee.start, to: marquee.end) }
        }
        .frame(width: visibleRect.width, height: visibleRect.height)
        .contentShape(Rectangle())
        .gesture(dragGesture)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("노트 그리드")
        .accessibilityValue("노트 \(notes.count)개, 선택 \(selection.count)개")
        .accessibilityHint("빈 곳을 더블클릭하거나 그리기 도구로 노트를 만듭니다. 노트를 끌어 이동하고 오른쪽 끝을 끌어 길이를 바꿉니다.")
    }

    // MARK: Gesture

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = contentPoint(value.startLocation)
                let location = contentPoint(value.location)
                if session == nil, !isConsumed { begin(at: start) }
                guard !isConsumed, var current = session else { return }
                current.update(to: gridPoint(location), grid: snapGrid)
                session = current
                preview = current.notes
                selection = current.selection
                if case .marquee = current.mode { marquee = (start, location) }
            }
            .onEnded { _ in end() }
    }

    /// Grid step honouring the ⌘ "free" modifier (DESIGN.md: ⌘ disables snap).
    private var snapGrid: Tick? {
        NSEvent.modifierFlags.contains(.command) ? nil : grid.ticks
    }

    /// Viewport point → content point.
    private func contentPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x + visibleRect.minX, y: p.y + visibleRect.minY)
    }

    private func gridPoint(_ p: CGPoint) -> GridPoint {
        GridPoint(tick: max(0, layout.tick(atX: p.x)), pitch: layout.pitch(atY: p.y))
    }

    private func begin(at location: CGPoint) {
        onFocus()
        let point = gridPoint(location)
        let hit = NoteEditing.hit(notes, tick: point.tick, pitch: point.pitch)
        pressLocation = location

        // The pencil creates on single click, so double-click handling is pointer-tool only.
        if tool == .pointer, let last = lastClick,
           Date().timeIntervalSince(last.time) < NSEvent.doubleClickInterval,
           hypot(last.location.x - location.x, last.location.y - location.y) <= Self.doubleClickSlop {
            lastClick = nil
            isConsumed = true
            handleDoubleClick(at: point, hit: hit)
            return
        }

        let onEdge = hit.map { note in
            let r = layout.rect(for: note)
            // Handle shrinks on short notes so they stay movable as well as resizable.
            return location.x >= r.maxX - min(PianoRollLayout.resizeHandleWidth, r.width / 3)
        } ?? false
        let step = grid.ticks ?? ticksPerQuarter / 4
        let template = MIDINote(pitch: UInt8(point.pitch), velocity: 100,
                                start: NoteEditing.snapDown(point.tick, grid: snapGrid), length: step)
        let additive = NSEvent.modifierFlags.contains(.shift)
        priorSelection = selection
        let newSession = NoteDragSession(notes: notes, selection: selection.intersection(Set(notes.map(\.id))),
                                         at: point, hit: hit, onResizeEdge: onEdge, additive: additive,
                                         tool: tool, newNote: template)
        session = newSession
        if let hit { onAudition(hit) }
        if case .create = newSession.mode { onAudition(template) }
    }

    private func handleDoubleClick(at point: GridPoint, hit: MIDINote?) {
        if let hit {
            onCommit(NoteEditing.delete(notes, ids: [hit.id]))
            selection.remove(hit.id)
            return
        }
        let note = MIDINote(pitch: UInt8(point.pitch), velocity: 100,
                            start: NoteEditing.snapDown(point.tick, grid: snapGrid),
                            length: grid.ticks ?? ticksPerQuarter / 4)
        onCommit(notes + [note])
        selection = [note.id]
        onAudition(note)
    }

    private func end() {
        defer {
            session = nil
            preview = nil
            marquee = nil
            priorSelection = []
            isConsumed = false
        }
        guard !isConsumed, let finished = session else { return }
        lastClick = finished.isClick ? (Date(), pressLocation) : nil
        if let changed = finished.changedNotes { onCommit(changed) }
        var final = finished.selection
        // ⇧-click on a note that was already selected toggles it off.
        if finished.isClick, case let .move(anchor) = finished.mode,
           NSEvent.modifierFlags.contains(.shift), priorSelection.contains(anchor.id) {
            final.remove(anchor.id)
        }
        selection = final
    }
}
