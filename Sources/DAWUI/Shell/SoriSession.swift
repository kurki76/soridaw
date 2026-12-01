import AppKit
import DAWCore
import Foundation

/// Everything one window needs to act on: the document, the engine and view state.
/// Shared by keyboard handling, menu commands (`SoriCommands`) and the transport bar.
@MainActor
public struct SoriSession {
    public let store: ProjectStore
    public let engine: any AudioEngineControlling
    public let ui: ArrangeViewState

    public init(store: ProjectStore, engine: any AudioEngineControlling, ui: ArrangeViewState) {
        self.store = store; self.engine = engine; self.ui = ui
    }

    var transport: TransportState { engine.transport }

    // MARK: Transport

    public func togglePlay() {
        if transport.isPlaying { finishAutomationWrite() }
        if transport.isRecording { finishRecording() } else if transport.isPlaying { engine.stop() } else { engine.play() }
    }

    /// Stops; when already stopped, returns to the start.
    public func stop() {
        finishAutomationWrite()
        if transport.isRecording { finishRecording() } else if transport.isPlaying { engine.stop() } else { engine.seek(to: 0) }
    }

    public func returnToStart() { engine.seek(to: 0) }

    public func toggleRecord() {
        if transport.isRecording { finishRecording(); return }
        do { try engine.startRecording() } catch { ui.present(error) }
    }

    public func toggleCycle() {
        let t = transport
        engine.setCycle(enabled: !t.isCycleEnabled, start: t.cycleStart, end: t.cycleEnd)
    }

    public func toggleMetronome() { engine.setMetronome(!transport.isMetronomeOn) }

    /// Stops recording and inserts the captured regions as one undo step.
    private func finishRecording() {
        let captured = engine.stopRecording()
        guard !captured.isEmpty else { return }
        store.apply("Record") { p in
            for (trackID, region) in captured {
                guard let i = p.tracks.firstIndex(where: { $0.id == trackID }) else { continue }
                p.tracks[i].regions.append(region)
            }
        }
        store.selection.regionIDs = Set(captured.values.map(\.id))
    }

    // MARK: Editing

    /// Splits the selected regions at the playhead; with nothing selected, splits whatever
    /// crosses the playhead on the selected track.
    public func splitAtPlayhead() {
        let tick = transport.position
        var ids = Array(store.selection.regionIDs)
        if ids.isEmpty, let tid = store.selection.trackID, let track = store.track(id: tid) {
            ids = RegionEdits.regionsCrossing(tick, in: track)
        }
        guard !ids.isEmpty else { return }
        // One undo step for the whole split, however many regions it touches.
        store.beginGesture("Split Region")
        for id in ids { store.splitRegion(id: id, at: tick) }
        store.endGesture()
    }

    public func deleteSelection() {
        let ids = store.selection.regionIDs
        guard !ids.isEmpty else { return }
        store.deleteRegions(ids: ids)
    }

    public func selectAllRegions() {
        store.selection.regionIDs = Set(store.project.tracks.flatMap { $0.regions.map(\.id) })
    }

    public var canUndo: Bool { store.undoManager.canUndo }
    public var canRedo: Bool { store.undoManager.canRedo }

    public func undo() {
        guard store.undoManager.canUndo else { return }
        store.undoManager.undo()
        pruneSelection()
    }

    public func redo() {
        guard store.undoManager.canRedo else { return }
        store.undoManager.redo()
        pruneSelection()
    }

    private func pruneSelection() {
        let ids = store.selection.regionIDs.filter { store.region(id: $0) != nil }
        if ids != store.selection.regionIDs { store.selection.regionIDs = ids }
        if let tid = store.selection.trackID, store.track(id: tid) == nil { store.selection.trackID = nil }
    }

    public func addTrack(_ kind: TrackKind) { store.addTrack(kind: kind) }

    /// Shows the region in the dock's piano roll (MIDI regions) and notifies listeners.
    public func openRegion(_ id: UUID) {
        store.selection.regionIDs = [id]
        if case .midi = store.region(id: id)?.region.content {
            ui.pianoRollRegionID = id
            ui.isDockVisible = true
            // The dock (editors-ui) listens for this one directly.
            NotificationCenter.default.post(name: DockView.openPianoRoll, object: id)
        }
        NotificationCenter.default.post(name: .soriOpenPianoRoll, object: store,
                                        userInfo: [SoriNotificationKey.regionID: id])
    }

    // MARK: Files

    public func save() {
        guard let url = store.bundleURL else { saveAs(); return }
        write(to: url)
    }

    public func saveAs() {
        guard let url = ProjectFilePanels.chooseSaveLocation(defaultName: store.project.name) else { return }
        write(to: url)
    }

    private func write(to url: URL) {
        do {
            try store.save(to: url)
            engine.load(project: store.project, bundleURL: url)
        } catch {
            ui.errorMessage = "저장하지 못했습니다: \(error.localizedDescription)"
        }
    }

    /// Opens the export dialog (replaces the old one-step bounce; kept for existing callers).
    public func bounce() { presentExport() }

    public func presentExport() {
        guard !ui.isBouncing else { return }
        ui.isExportPresented = true
    }

    /// Asks for a destination and renders `settings` (a file, or one file per track for stems).
    /// Errors (including formats the engine does not support yet) surface in the window's alert.
    public func export(_ settings: ExportSettings) {
        guard !ui.isBouncing else { return }
        if let problem = settings.problem(project: store.project, transport: transport, punch: ui.punch) {
            ui.errorMessage = problem
            return
        }
        guard let range = settings.ticks(project: store.project, transport: transport, punch: ui.punch) else { return }
        let format = settings.format.format
        let destination = settings.stems
            ? ProjectFilePanels.chooseStemFolder()
            : ProjectFilePanels.chooseExportFile(defaultName: store.project.name, format: format)
        guard let url = destination else { return }
        let engine = engine, ui = ui
        let stemIDs = settings.stems ? settings.stemTracks(in: store.project) : nil
        ui.isBouncing = true
        Task { @MainActor in
            defer { ui.isBouncing = false }
            do {
                try await Self.render(engine: engine, to: url, range: range, format: format,
                                      normalize: settings.normalize, stems: stemIDs)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                ui.present(error)
            }
        }
    }

    /// The engine call for one export (separate so tests can drive it without panels).
    static func render(engine: any AudioEngineControlling, to url: URL, range: (start: Tick, end: Tick),
                       format: ExportFormat, normalize: Bool, stems: [UUID]?) async throws {
        if let stems {
            _ = try await engine.bounceStems(to: url, trackIDs: stems, from: range.start, to: range.end, format: format)
        } else {
            try await engine.bounce(to: url, from: range.start, to: range.end, format: format, normalize: normalize)
        }
    }

    // MARK: Keyboard (handled before menus; text fields are excluded by the caller)

    enum KeyCode {
        static let space: UInt16 = 49, delete: UInt16 = 51, forwardDelete: UInt16 = 117, home: UInt16 = 115
        static let r: UInt16 = 15, c: UInt16 = 8, k: UInt16 = 40
        static let a: UInt16 = 0, d: UInt16 = 2, x: UInt16 = 7, v: UInt16 = 9
    }

    /// Keyboard commands. Transport keys work anywhere in the window; region keys only while the
    /// arrange area has focus, so the piano roll keeps Delete and ⌘X/⌘C/⌘V/⌘D/⌘A for its notes.
    enum KeyCommand: Equatable {
        case togglePlay, toggleRecord, toggleCycle, toggleMetronome, returnToStart
        case delete, cut, copy, paste, duplicate, selectAll
    }

    /// Maps a key code + modifiers to a command. Uses key codes so it works with any input source.
    static func keyCommand(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, isArrangeFocused: Bool) -> KeyCommand? {
        let mods = modifiers.intersection([.command, .control, .option, .shift])
        if mods == [.command] {
            guard isArrangeFocused else { return nil }
            switch keyCode {
            case KeyCode.x: return .cut
            case KeyCode.c: return .copy
            case KeyCode.v: return .paste
            case KeyCode.d: return .duplicate
            case KeyCode.a: return .selectAll
            default: return nil
            }
        }
        guard mods.isEmpty else { return nil }
        switch keyCode {
        case KeyCode.space: return .togglePlay
        case KeyCode.r: return .toggleRecord
        case KeyCode.c: return .toggleCycle
        case KeyCode.k: return .toggleMetronome
        case KeyCode.home: return .returnToStart
        case KeyCode.delete, KeyCode.forwardDelete: return isArrangeFocused ? .delete : nil
        default: return nil
        }
    }

    func handleKey(_ event: NSEvent) -> Bool {
        guard let command = Self.keyCommand(keyCode: event.keyCode, modifiers: event.modifierFlags,
                                            isArrangeFocused: ui.isArrangeFocused) else { return false }
        perform(command)
        return true
    }

    func perform(_ command: KeyCommand) {
        switch command {
        case .togglePlay: togglePlay()
        case .toggleRecord: toggleRecord()
        case .toggleCycle: toggleCycle()
        case .toggleMetronome: toggleMetronome()
        case .returnToStart: returnToStart()
        case .delete: deleteSelectionOrMarker()
        case .cut: cutSelection()
        case .copy: copySelection()
        case .paste: paste()
        case .duplicate: duplicateSelection()
        case .selectAll: selectAllRegions()
        }
    }

    /// Delete removes the selected regions; with none selected, the selected marker.
    func deleteSelectionOrMarker() {
        if !store.selection.regionIDs.isEmpty { deleteSelection(); return }
        if eraseAutomationSelection() { return }
        removeSelectedMarker()
    }
}
