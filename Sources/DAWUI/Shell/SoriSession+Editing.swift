import DAWCore
import Foundation

// Clipboard, duplicate and marker commands shared by the keyboard handler, menus and context menus.

extension SoriSession {
    // MARK: Clipboard

    public var canPaste: Bool { !ui.regionClipboard.isEmpty && pasteTrackID != nil }

    public func copySelection() {
        let ids = store.selection.regionIDs
        guard !ids.isEmpty else { return }
        ui.regionClipboard = store.copyRegions(ids: ids)
    }

    public func cutSelection() {
        let ids = store.selection.regionIDs
        guard !ids.isEmpty else { return }
        ui.regionClipboard = store.cutRegions(ids: ids)
    }

    /// Pastes the clipboard at the playhead on the paste target track (see `ArrangePaste.targetTrack`).
    public func paste() {
        guard let trackID = pasteTrackID else { return }
        store.pasteRegions(ui.regionClipboard, toTrack: trackID, at: ArrangePaste.position(playhead: transport.position))
    }

    public func duplicateSelection() {
        let ids = store.selection.regionIDs
        guard !ids.isEmpty else { return }
        store.duplicateRegions(ids: ids)
    }

    var pasteTrackID: UUID? {
        ArrangePaste.targetTrack(in: store.project, selection: store.selection, clipboard: ui.regionClipboard)
    }

    // MARK: Markers

    /// Adds a marker at the playhead and selects it.
    public func addMarkerAtPlayhead() {
        ui.selectedMarkerID = store.addMarker(name: "", at: transport.position)
    }

    public func goToPreviousMarker() {
        if let m = store.previousMarker(before: transport.position) { engine.seek(to: m.tick); ui.follow(tick: m.tick) }
    }

    public func goToNextMarker() {
        if let m = store.nextMarker(after: transport.position) { engine.seek(to: m.tick); ui.follow(tick: m.tick) }
    }

    public func removeSelectedMarker() {
        guard let id = ui.selectedMarkerID else { return }
        store.removeMarker(id: id)
        ui.selectedMarkerID = nil
    }
}

/// Where ⌘V lands. Pure so it can be tested without a window.
enum ArrangePaste {
    /// Paste goes to the selected track; without one, to the track of the first selected region;
    /// otherwise to the first track whose kind matches the clipboard's first item.
    /// Returns nil when that track cannot take the clipboard's first item (paste would do nothing).
    static func targetTrack(in project: Project, selection: Selection, clipboard: RegionClipboard) -> UUID? {
        guard let kind = clipboard.items.first?.trackKind else { return nil }
        let candidates: [UUID?] = [
            selection.trackID,
            project.tracks.first { t in t.regions.contains { selection.regionIDs.contains($0.id) } }?.id,
        ]
        for id in candidates.compactMap({ $0 }) {
            if let t = project.tracks.first(where: { $0.id == id }) { return t.kind == kind ? t.id : nil }
        }
        return project.tracks.first { $0.kind == kind }?.id
    }

    /// Paste position: the playhead itself (not snapped), never before 0.
    static func position(playhead: Tick) -> Tick { max(0, playhead) }
}
