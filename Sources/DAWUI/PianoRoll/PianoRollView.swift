import DAWCore
import SwiftUI

/// MIDI region editor. Drags edit a local preview; each gesture commits once via `setNotes`.
public struct PianoRollView: View {
    let store: ProjectStore
    let engine: any AudioEngineControlling
    let regionID: UUID

    @State private var selection: Set<UUID> = []
    @State private var preview: [MIDINote]?
    @State private var grid: NoteGrid = .on(.sixteenth)
    @State private var tool: PianoRollTool = .pointer
    @State private var lowerLane: PianoRollLane = .velocity
    @State private var layout = PianoRollLayout()
    @State private var scrollOrigin: CGPoint = .zero
    @State private var viewport: CGSize = .zero
    @State private var pinchBase: PianoRollLayout?
    @State private var auditions: [UInt8: Task<Void, Never>] = [:]
    /// Notes sounding from note clicks (short previews) and from the keyboard, each with its track.
    @State private var auditionNotes = HeldNotes()
    @State private var keyboardNotes = HeldNotes()
    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) private var scheme

    private static let auditionDuration: Duration = .milliseconds(180)
    private static let keyboardVelocity: UInt8 = 100

    public init(store: ProjectStore, engine: any AudioEngineControlling, regionID: UUID) {
        self.store = store
        self.engine = engine
        self.regionID = regionID
    }

    struct Context {
        let track: Track
        let region: Region
        let notes: [MIDINote]
        var controllers: [MIDIControlEvent] { region.midiControllers }
    }

    private var context: Context? {
        guard let found = store.region(id: regionID), let track = store.track(id: found.trackID),
              case let .midi(notes) = found.region.content else { return nil }
        return Context(track: track, region: found.region, notes: notes)
    }

    public var body: some View {
        if let context {
            editor(context)
                .onChange(of: regionID) { _, _ in
                    selection = []
                    preview = nil
                }
        } else {
            EditorPlaceholder(symbol: "pianokeys", message: "편집할 MIDI 리전을 선택하세요")
        }
    }

    // MARK: Layout

    private func editor(_ c: Context) -> some View {
        let color = TrackPalette.color(c.track.colorIndex, scheme: scheme)
        let liveSelection = selection.intersection(Set(c.notes.map(\.id)))
        return VStack(spacing: 0) {
            PianoRollToolbar(title: "\(c.track.name) · \(c.region.name)", selectionCount: liveSelection.count,
                             canPaste: !NoteClipboard.notes.isEmpty, tool: $tool, grid: $grid, layout: $layout,
                             actions: actions(c))
            HStack(spacing: 0) {
                SoriColor.panel.frame(width: PianoRollLayout.keyboardWidth, height: PianoRollLayout.rulerHeight)
                PianoRollRuler(layout: layout, originX: scrollOrigin.x, regionStart: c.region.start,
                               signature: store.project.timeSignature) { engine.seek(to: $0) }
            }
            HStack(spacing: 0) {
                PianoKeyboardView(layout: layout, originY: scrollOrigin.y,
                                  highlighted: Set(c.notes.filter { liveSelection.contains($0.id) }.map { Int($0.pitch) }),
                                  onNoteOn: { keyDown(UInt8($0), trackID: c.track.id) },
                                  onNoteOff: { keyUp(UInt8($0)) })
                gridViewport(c, color: color)
            }
            HStack(spacing: 0) {
                PianoRollLaneMenu(lane: $lowerLane, usedKinds: ControllerLane.usedKinds(in: c.controllers))
                    .frame(width: PianoRollLayout.keyboardWidth, height: PianoRollLayout.velocityLaneHeight)
                    .background(SoriColor.panel)
                lowerLaneView(c, selection: liveSelection, color: color)
            }
        }
        .background(SoriColor.background)
        .onScrollWheel { handleWheel($0, c) }
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    let base = pinchBase ?? layout
                    if pinchBase == nil { pinchBase = base }
                    zoom(by: base.pixelsPerQuarter * value.magnification / layout.pixelsPerQuarter, c)
                }
                .onEnded { _ in pinchBase = nil }
        )
        .onChange(of: layout) { _, _ in scrollOrigin = clamped(scrollOrigin, c) }
        .onChange(of: contentSize(c)) { _, _ in scrollOrigin = clamped(scrollOrigin, c) }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(phases: .down) { handleKey($0, c) }
        .onDisappear(perform: stopAuditions)
        .onDeleteCommand { actions(c).delete() }
        .onCopyCommand { actions(c).copy(); return [] }
        .onCutCommand { actions(c).cut(); return [] }
    }

    @ViewBuilder
    private func lowerLaneView(_ c: Context, selection liveSelection: Set<UUID>, color: Color) -> some View {
        switch lowerLane {
        case .velocity:
            VelocityLaneView(notes: c.notes, selection: liveSelection, layout: layout, originX: scrollOrigin.x,
                             color: color, preview: $preview, onCommit: commit)
        case let .controller(kind):
            ControllerLaneView(events: c.controllers, kind: kind, layout: layout, originX: scrollOrigin.x,
                               regionLength: c.region.length, color: color) { edited in
                store.setControllers(edited, inRegion: regionID, kind: kind)
            }
            .id(regionID)
        }
    }

    private func gridViewport(_ c: Context, color: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                NoteGridView(notes: c.notes, preview: $preview, selection: $selection, layout: layout,
                             regionLength: c.region.length, signature: store.project.timeSignature,
                             grid: grid, tool: tool, color: color,
                             visibleRect: CGRect(origin: scrollOrigin, size: geo.size),
                             onCommit: commit, onAudition: { audition($0, trackID: c.track.id) },
                             onFocus: { isFocused = true })
                    .id(regionID) // drop in-flight gesture / double-click state on region switch
                    .accessibilityActions { gridAccessibilityActions(c) }
                playhead(regionStart: c.region.start, height: geo.size.height)
            }
            .clipped()
            .onAppear { viewport = geo.size; scrollToNotes(c) }
            .onChange(of: geo.size) { _, size in
                viewport = size
                scrollOrigin = clamped(scrollOrigin, c)
            }
            .onChange(of: regionID) { _, _ in scrollToNotes(context ?? c) }
        }
    }

    /// VoiceOver equivalents of the pointer edits, acting on the current selection.
    @ViewBuilder
    private func gridAccessibilityActions(_ c: Context) -> some View {
        let selected = selection.intersection(Set(c.notes.map(\.id)))
        Button("모든 노트 선택") { actions(c).selectAll() }
        Button("선택 노트 반음 올리기") { commit(NoteEditing.move(c.notes, ids: selected, byTicks: 0, bySemitones: 1)) }
        Button("선택 노트 반음 내리기") { commit(NoteEditing.move(c.notes, ids: selected, byTicks: 0, bySemitones: -1)) }
        Button("선택 노트 세기 높이기") { nudgeVelocity(c, ids: selected, by: 10) }
        Button("선택 노트 세기 낮추기") { nudgeVelocity(c, ids: selected, by: -10) }
        Button("선택 노트 양자화") { actions(c).quantize() }
        Button("선택 노트 삭제") { actions(c).delete() }
    }

    private func nudgeVelocity(_ c: Context, ids: Set<UUID>, by delta: Int) {
        let changed = c.notes.map { note -> MIDINote in
            guard ids.contains(note.id) else { return note }
            var n = note
            n.velocity = NoteEditing.clampVelocity(Int(note.velocity) + delta)
            return n
        }
        commit(changed)
    }

    private func contentSize(_ c: Context) -> CGSize {
        CGSize(width: layout.contentWidth(regionLength: c.region.length, signature: store.project.timeSignature),
               height: layout.contentHeight)
    }

    private func clamped(_ origin: CGPoint, _ c: Context) -> CGPoint {
        PianoRollLayout.clamp(origin: origin, viewport: viewport, content: contentSize(c))
    }

    /// Centres the notes vertically and returns to the region start.
    private func scrollToNotes(_ c: Context) {
        let y = layout.originY(centering: Self.centerPitch(c.notes), viewportHeight: viewport.height)
        scrollOrigin = clamped(CGPoint(x: 0, y: y), c)
    }

    private func handleWheel(_ delta: ScrollWheelDelta, _ c: Context) {
        if delta.isZoom {
            zoom(by: 1 + delta.dy / 200, c)
            return
        }
        scrollOrigin = clamped(CGPoint(x: scrollOrigin.x - delta.dx, y: scrollOrigin.y - delta.dy), c)
    }

    /// Horizontal zoom anchored at the viewport centre.
    private func zoom(by factor: CGFloat, _ c: Context) {
        guard factor.isFinite, factor > 0 else { return }
        let result = layout.zoomed(by: factor, originX: scrollOrigin.x, anchorX: viewport.width / 2)
        layout = result.layout
        scrollOrigin = clamped(CGPoint(x: result.originX, y: scrollOrigin.y), c)
    }

    private func playhead(regionStart: Tick, height: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let x = layout.x(engine.transport.position - regionStart) - scrollOrigin.x
            Rectangle()
                .fill(SoriColor.accent)
                .frame(width: 1.5, height: height)
                .offset(x: x)
                .opacity(x >= 0 ? 1 : 0)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func centerPitch(_ notes: [MIDINote]) -> Int {
        guard !notes.isEmpty else { return 60 }
        return notes.map { Int($0.pitch) }.reduce(0, +) / notes.count
    }

    // MARK: Editing

    private func commit(_ notes: [MIDINote]) {
        store.setNotes(notes, inRegion: regionID)
    }

    /// Plays a short preview. A re-audition of the same pitch ends the previous one first,
    /// so a pending noteOff never cuts the new note short. Skipped while recording, where the
    /// engine would record the preview into the take. Note-offs go to the track the note started
    /// on, and our own on/off calls stay paired, so a MIDI keyboard playing the same pitch on the
    /// same track never ends up with a stuck voice.
    private func audition(_ note: MIDINote, trackID: UUID) {
        guard !engine.transport.isRecording else { return }
        let engine = engine
        let pitch = note.pitch
        auditions.removeValue(forKey: pitch)?.cancel()
        if let previous = auditionNotes.press(pitch: pitch, trackID: trackID) {
            engine.noteOff(trackID: previous.trackID, pitch: previous.pitch)
        }
        engine.noteOn(trackID: trackID, pitch: pitch, velocity: note.velocity)
        auditions[pitch] = Task { @MainActor in
            try? await Task.sleep(for: Self.auditionDuration)
            guard !Task.isCancelled else { return }
            auditions[pitch] = nil
            if let held = auditionNotes.release(pitch: pitch) {
                engine.noteOff(trackID: held.trackID, pitch: held.pitch)
            }
        }
    }

    private func stopAuditions() {
        auditions.values.forEach { $0.cancel() }
        auditions = [:]
        for note in auditionNotes.releaseAll() + keyboardNotes.releaseAll() {
            engine.noteOff(trackID: note.trackID, pitch: note.pitch)
        }
    }

    /// Keyboard key pressed (live input: recorded like a MIDI keyboard while recording).
    private func keyDown(_ pitch: UInt8, trackID: UUID) {
        if let previous = keyboardNotes.press(pitch: pitch, trackID: trackID) {
            engine.noteOff(trackID: previous.trackID, pitch: previous.pitch)
        }
        engine.noteOn(trackID: trackID, pitch: pitch, velocity: Self.keyboardVelocity)
    }

    private func keyUp(_ pitch: UInt8) {
        guard let held = keyboardNotes.release(pitch: pitch) else { return }
        engine.noteOff(trackID: held.trackID, pitch: held.pitch)
    }

    private func actions(_ c: Context) -> PianoRollActions {
        let selected = selection.intersection(Set(c.notes.map(\.id)))
        let copy = {
            // Copy with nothing selected keeps the existing clipboard.
            guard !selected.isEmpty else { return }
            NoteClipboard.notes = c.notes.filter { selected.contains($0.id) }
        }
        let delete = {
            guard !selected.isEmpty else { return }
            commit(NoteEditing.delete(c.notes, ids: selected))
            selection = []
        }
        return PianoRollActions(
            quantize: { commit(NoteEditing.quantize(c.notes, ids: selected, grid: grid.ticks)) },
            copy: copy,
            cut: { copy(); delete() },
            paste: { paste(c) },
            delete: delete,
            selectAll: { selection = Set(c.notes.map(\.id)) }
        )
    }

    /// Pastes at the playhead when it is inside the region, otherwise right after the copied span.
    private func paste(_ c: Context) {
        let clip = NoteClipboard.notes
        guard let first = clip.map(\.start).min(), let end = clip.map({ $0.start + $0.length }).max() else { return }
        let playhead = engine.transport.position - c.region.start
        let target = (0..<c.region.length).contains(playhead)
            ? NoteEditing.snap(playhead, grid: grid.ticks)
            : first + (end - first)
        let pasted = NoteEditing.paste(clip, at: target)
        commit(c.notes + pasted)
        selection = Set(pasted.map(\.id))
    }

    private func duplicate(_ c: Context) {
        let selected = c.notes.filter { selection.contains($0.id) }
        guard let first = selected.map(\.start).min(),
              let end = selected.map({ $0.start + $0.length }).max() else { return }
        let span = NoteEditing.snapUp(end - first, grid: grid.ticks)
        let copies = NoteEditing.paste(selected, at: first + max(span, grid.ticks ?? 1))
        commit(c.notes + copies)
        selection = Set(copies.map(\.id))
    }

    private func handleKey(_ press: KeyPress, _ c: Context) -> KeyPress.Result {
        let a = actions(c)
        let command = press.modifiers.contains(.command)
        let shift = press.modifiers.contains(.shift)
        let selected = selection.intersection(Set(c.notes.map(\.id)))
        let step = grid.ticks ?? ticksPerQuarter / 4

        switch press.key {
        case .delete, .deleteForward: a.delete(); return .handled
        case .escape: selection = []; return .handled
        case .upArrow, .downArrow:
            guard !selected.isEmpty else { return .ignored }
            let semis = (shift ? 12 : 1) * (press.key == .upArrow ? 1 : -1)
            commit(NoteEditing.move(c.notes, ids: selected, byTicks: 0, bySemitones: semis))
            return .handled
        case .leftArrow, .rightArrow:
            guard !selected.isEmpty else { return .ignored }
            let dt = press.key == .rightArrow ? step : -step
            commit(shift ? NoteEditing.resize(c.notes, ids: selected, byTicks: dt)
                         : NoteEditing.move(c.notes, ids: selected, byTicks: dt, bySemitones: 0))
            return .handled
        default: break
        }

        switch (press.characters.lowercased(), command) {
        case ("c", true): a.copy()
        case ("x", true): a.cut()
        case ("v", true): a.paste()
        case ("a", true): a.selectAll()
        case ("d", true): duplicate(c)
        case ("q", false): a.quantize()
        case ("1", false): tool = .pointer
        case ("2", false): tool = .pencil
        default: return .ignored
        }
        return .handled
    }
}

#Preview("피아노롤") {
    let store = EditorPreviewData.store()
    return PianoRollView(store: store, engine: SilentEngine(), regionID: EditorPreviewData.midiRegionID(in: store))
        .frame(width: 900, height: 480)
}
