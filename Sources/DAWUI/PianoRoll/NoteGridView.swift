import AppKit
import DAWCore
import SwiftUI

/// The scrollable note grid. Full content size for scrolling and gestures; the Canvas itself
/// is viewport-sized and pinned to `visibleRect` so long regions stay cheap to draw.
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

    @State private var session: NoteDragSession?
    @State private var marquee: (start: CGPoint, end: CGPoint)?
    @State private var lastClick: (time: Date, point: GridPoint)?
    /// Set when a double-click consumed the gesture; the rest of the drag is ignored.
    @State private var isConsumed = false
    @State private var priorSelection: Set<UUID> = []

    private var contentWidth: CGFloat { layout.contentWidth(regionLength: regionLength, signature: signature) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                ctx.translateBy(x: -visibleRect.minX, y: -visibleRect.minY)
                PianoRollDrawing.drawBackground(ctx, layout: layout, visible: visibleRect)
                PianoRollDrawing.drawTimeGrid(ctx, layout: layout, visible: visibleRect, signature: signature,
                                              grid: grid.ticks)
                PianoRollDrawing.drawRegionEnd(ctx, layout: layout, visible: visibleRect, regionLength: regionLength)
                PianoRollDrawing.drawNotes(ctx, notes: preview ?? notes, selection: selection, layout: layout,
                                           visible: visibleRect, color: color)
                if let marquee { PianoRollDrawing.drawMarquee(ctx, from: marquee.start, to: marquee.end) }
            }
            .frame(width: visibleRect.width, height: visibleRect.height)
            .offset(x: visibleRect.minX, y: visibleRect.minY)
            .allowsHitTesting(false)
        }
        .frame(width: contentWidth, height: layout.contentHeight, alignment: .topLeading)
        .background(EditorStyle.background)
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
                if session == nil, !isConsumed { begin(at: value.startLocation) }
                guard !isConsumed, var current = session else { return }
                current.update(to: gridPoint(value.location), grid: snapGrid)
                session = current
                preview = current.notes
                selection = current.selection
                if case .marquee = current.mode { marquee = (value.startLocation, value.location) }
            }
            .onEnded { _ in end() }
    }

    /// Grid step honouring the ⌘ "free" modifier (DESIGN.md: ⌘ disables snap).
    private var snapGrid: Tick? {
        NSEvent.modifierFlags.contains(.command) ? nil : grid.ticks
    }

    private func gridPoint(_ p: CGPoint) -> GridPoint {
        GridPoint(tick: max(0, layout.tick(atX: p.x)), pitch: layout.pitch(atY: p.y))
    }

    private func begin(at location: CGPoint) {
        onFocus()
        let point = gridPoint(location)
        let hit = NoteEditing.hit(notes, tick: point.tick, pitch: point.pitch)

        if let last = lastClick, Date().timeIntervalSince(last.time) < NSEvent.doubleClickInterval,
           last.point == point {
            lastClick = nil
            isConsumed = true
            handleDoubleClick(at: point, hit: hit)
            return
        }

        let onEdge = hit.map { note in
            let r = layout.rect(for: note)
            return r.width > PianoRollLayout.resizeHandleWidth * 2
                && location.x >= r.maxX - PianoRollLayout.resizeHandleWidth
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
        lastClick = finished.isClick ? (Date(), finished.origin) : nil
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
