import Foundation
import Observation

// CONTRACT v1 (signatures frozen). The `core-model` workspace owns the implementation:
// it may change method bodies and add new API, but must not rename or remove what is here.
//
// Additional editing API lives in ProjectStore+*.swift.

public struct Selection: Equatable, Sendable {
    public var trackID: UUID?
    public var regionIDs: Set<UUID>
    public init(trackID: UUID? = nil, regionIDs: Set<UUID> = []) {
        self.trackID = trackID; self.regionIDs = regionIDs
    }
}

@MainActor
@Observable
public final class ProjectStore {
    public private(set) var project: Project
    public var bundleURL: URL?
    public var selection = Selection()
    /// Every commit (or gesture) is its own explicit undo group; `groupsByEvent` is off so
    /// undo steps do not depend on run-loop timing.
    public let undoManager = UndoManager()
    /// Called after every committed change so the audio engine can reload.
    @ObservationIgnored public var onChange: ((Project) -> Void)?
    /// Rule applied when an edit places a region on top of others. See `OverlapPolicy`.
    @ObservationIgnored public var overlapPolicy: OverlapPolicy = .trimUnderlying
    /// Audio files referenced by the project but missing from the bundle, refreshed by
    /// `open(_:)` and `save(to:)`. Paths are relative to `audio/`.
    public internal(set) var missingAudioFiles: [String] = []

    /// Open gesture: the project before it began, its action name and nesting depth.
    @ObservationIgnored private var gesture: (before: Project, actionName: String, depth: Int)?
    /// Regions touched during the open gesture whose overlaps are resolved at `endGesture()`.
    @ObservationIgnored private var pendingOverlapWinners: Set<UUID> = []
    /// Lazily created stand-in bundle for audio imported before the first save.
    @ObservationIgnored var stagingBundleURL: URL?
    /// Open automation write pass (see ProjectStore+AutomationWrite.swift).
    @ObservationIgnored var automationWrite: AutomationWriteSession?

    public init(project: Project = Project()) {
        self.project = project
        undoManager.groupsByEvent = false
    }

    // MARK: Core mutation path (every edit goes through here so undo works)

    public func apply(_ actionName: String, _ change: (inout Project) -> Void) {
        apply(actionName, overlapWinners: [], change)
    }

    /// Applies `change`, then (per `overlapPolicy`) trims regions covered by `overlapWinners`.
    /// Inside a gesture the overlap pass is deferred to `endGesture()` so dragging across a
    /// region does not destroy it on the way.
    func apply(_ actionName: String, overlapWinners: Set<UUID>, _ change: (inout Project) -> Void) {
        let before = project
        var after = project
        change(&after)
        if overlapPolicy == .trimUnderlying, !overlapWinners.isEmpty {
            if gesture != nil {
                pendingOverlapWinners.formUnion(overlapWinners)
            } else {
                after = Self.resolvingOverlaps(in: after, winners: overlapWinners)
            }
        }
        guard after != before else { return }
        if gesture != nil {
            project = after
            onChange?(after)
        } else {
            commit(after, undoTo: before, actionName: actionName)
        }
    }

    private func commit(_ new: Project, undoTo old: Project, actionName: String) {
        project = new
        registerUndo(restoring: old, actionName: actionName)
        pruneSelection()
        onChange?(new)
    }

    private func registerUndo(restoring old: Project, actionName: String) {
        // While undoing/redoing the manager owns the group; otherwise open one explicitly.
        let needsGroup = !undoManager.isUndoing && !undoManager.isRedoing
        if needsGroup { undoManager.beginUndoGrouping() }
        let current = project
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                // Undo via `undoManager` directly while dragging: the gesture's baseline is stale.
                store.abandonGesture()
                store.commit(old, undoTo: current, actionName: actionName)
            }
        }
        undoManager.setActionName(actionName)
        if needsGroup { undoManager.endUndoGrouping() }
    }

    /// Replaces the project outside the undo history (bookkeeping such as renamed audio files).
    func replaceProjectWithoutUndo(_ new: Project) {
        guard new != project else { return }
        project = new
        pruneSelection()
        onChange?(new)
    }

    private func abandonGesture() {
        gesture = nil
        pendingOverlapWinners = []
    }

    static func resolvingOverlaps(in project: Project, winners: Set<UUID>) -> Project {
        var p = project
        for i in p.tracks.indices where p.tracks[i].regions.contains(where: { winners.contains($0.id) }) {
            p.tracks[i] = p.tracks[i].resolvingOverlaps(winners: winners, in: project)
        }
        return p
    }

    /// Drops selected ids that no longer exist (after delete, undo, trimming…).
    private func pruneSelection() {
        if let id = selection.trackID, track(id: id) == nil { selection.trackID = nil }
        if !selection.regionIDs.isEmpty {
            let existing = Set(project.tracks.flatMap { $0.regions.map(\.id) })
            let kept = selection.regionIDs.intersection(existing)
            if kept != selection.regionIDs { selection.regionIDs = kept }
        }
    }

    // MARK: Gestures (undo grouping for drags)

    /// True between `beginGesture(_:)` and the matching `endGesture()`.
    public var isInGesture: Bool { gesture != nil }

    /// The project as it was when the open gesture began (nil outside gestures).
    var gestureBaseline: Project? { gesture?.before }

    /// Starts grouping edits (e.g. a drag) into a single undo step named `actionName`.
    /// Edits still apply and call `onChange` immediately. Nested calls are counted and only
    /// the outermost name is used.
    public func beginGesture(_ actionName: String) {
        if let g = gesture {
            gesture = (g.before, g.actionName, g.depth + 1)
        } else {
            gesture = (project, actionName, 1)
            pendingOverlapWinners = []
        }
    }

    /// Ends the gesture. The outermost call resolves deferred overlaps and registers one undo
    /// step for everything that changed. No-op without an open gesture.
    public func endGesture() {
        guard let g = gesture else { return }
        guard g.depth == 1 else { gesture = (g.before, g.actionName, g.depth - 1); return }
        gesture = nil
        var final = project
        if overlapPolicy == .trimUnderlying, !pendingOverlapWinners.isEmpty {
            final = Self.resolvingOverlaps(in: final, winners: pendingOverlapWinners)
        }
        pendingOverlapWinners = []
        guard final != g.before else {
            if project != g.before { project = g.before; onChange?(g.before) }
            return
        }
        commit(final, undoTo: g.before, actionName: g.actionName)
    }

    /// Abandons the gesture (all levels) and restores the project as it was before it began.
    public func cancelGesture() {
        guard let g = gesture else { return }
        gesture = nil
        pendingOverlapWinners = []
        if project != g.before {
            project = g.before
            pruneSelection()
            onChange?(g.before)
        }
    }

    // MARK: Undo convenience

    public var canUndo: Bool { undoManager.canUndo }
    public var canRedo: Bool { undoManager.canRedo }
    /// Ends any open gesture first so the drag becomes the step being undone.
    public func undo() {
        while gesture != nil { endGesture() }
        if undoManager.canUndo { undoManager.undo() }
    }
    public func redo() {
        while gesture != nil { endGesture() }
        if undoManager.canRedo { undoManager.redo() }
    }

    // MARK: Lookup

    public func track(id: UUID) -> Track? { project.tracks.first { $0.id == id } }

    public func region(id: UUID) -> (trackID: UUID, region: Region)? {
        for t in project.tracks {
            if let r = t.regions.first(where: { $0.id == id }) { return (t.id, r) }
        }
        return nil
    }

    // MARK: Tracks

    @discardableResult
    public func addTrack(kind: TrackKind) -> UUID {
        let n = project.tracks.filter { $0.kind == kind }.count + 1
        let track = Track(name: kind == .audio ? "Audio \(n)" : "Inst \(n)", kind: kind,
                          colorIndex: project.tracks.count % Self.trackColorCount)
        apply("Add Track") { $0.tracks.append(track) }
        selection.trackID = track.id
        return track.id
    }

    public func removeTrack(id: UUID) {
        apply("Delete Track") { $0.tracks.removeAll { $0.id == id } }
        if selection.trackID == id { selection.trackID = nil }
    }

    public func updateTrack(id: UUID, actionName: String = "Edit Track", _ change: (inout Track) -> Void) {
        apply(actionName) { p in
            guard let i = p.tracks.firstIndex(where: { $0.id == id }) else { return }
            change(&p.tracks[i])
        }
    }

    // MARK: Regions

    public func addRegion(_ region: Region, toTrack trackID: UUID) {
        apply("Add Region", overlapWinners: [region.id]) { p in
            guard let i = p.tracks.firstIndex(where: { $0.id == trackID }) else { return }
            p.tracks[i].regions.append(region)
        }
    }

    /// Moves a region (optionally to another track of the same kind). Moves to a track of a
    /// different kind keep the region on its track but still apply the new start.
    public func moveRegion(id: UUID, toTrack trackID: UUID, start: Tick) {
        apply("Move Region", overlapWinners: [id]) { p in
            guard let src = p.tracks.firstIndex(where: { $0.regions.contains { $0.id == id } }),
                  let dst = p.tracks.firstIndex(where: { $0.id == trackID }),
                  let ri = p.tracks[src].regions.firstIndex(where: { $0.id == id }) else { return }
            var r = p.tracks[src].regions[ri]
            r.start = clampTimeline(start)
            if src == dst || p.tracks[src].kind != p.tracks[dst].kind {
                p.tracks[src].regions[ri] = r
            } else {
                p.tracks[src].regions.remove(at: ri)
                p.tracks[dst].regions.append(r)
            }
        }
    }

    public func resizeRegion(id: UUID, start: Tick, length: Tick) {
        mutateRegion(id: id, actionName: "Resize Region", resolveOverlaps: true) { r in
            r.start = clampTimeline(start); r.length = min(max(1, length), maxTimelineTick)
        }
    }

    /// Splits at an absolute timeline tick. No-op when the tick is outside the region.
    public func splitRegion(id: UUID, at tick: Tick) {
        apply("Split Region") { p in
            guard let ti = p.tracks.firstIndex(where: { $0.regions.contains { $0.id == id } }),
                  let ri = p.tracks[ti].regions.firstIndex(where: { $0.id == id }) else { return }
            let r = p.tracks[ti].regions[ri]
            guard tick > r.start, tick < r.end,
                  let left = r.slice(from: r.start, to: tick, in: p),
                  let right = r.slice(from: tick, to: r.end, in: p) else { return }
            p.tracks[ti].regions[ri] = left
            p.tracks[ti].regions.insert(right.withFreshIDs(), at: ri + 1)
        }
    }

    public func deleteRegions(ids: Set<UUID>) {
        apply("Delete Region") { p in
            for i in p.tracks.indices { p.tracks[i].regions.removeAll { ids.contains($0.id) } }
        }
        selection.regionIDs.subtract(ids)
    }

    public func setNotes(_ notes: [MIDINote], inRegion id: UUID) {
        mutateRegion(id: id, actionName: "Edit Notes") { r in
            if case .midi = r.content { r.content = .midi(notes: notes) }
        }
    }

    public func mutateRegion(id: UUID, actionName: String, _ change: (inout Region) -> Void) {
        mutateRegion(id: id, actionName: actionName, resolveOverlaps: false, change)
    }

    /// Applies `change` to one region, then keeps its comp inside its length (an active take keeps
    /// covering a resized region) and its fades within its length: a moved left edge (left trim)
    /// shortens the fade-in first, a moved right edge the fade-out.
    func mutateRegion(id: UUID, actionName: String, resolveOverlaps: Bool, _ change: (inout Region) -> Void) {
        apply(actionName, overlapWinners: resolveOverlaps ? [id] : []) { p in
            for ti in p.tracks.indices {
                if let ri = p.tracks[ti].regions.firstIndex(where: { $0.id == id }) {
                    let old = p.tracks[ti].regions[ri]
                    var r = old
                    change(&r)
                    let edge: RegionEdge? = r.start != old.start && r.end == old.end ? .leading
                        : r.start == old.start && r.end != old.end ? .trailing : nil
                    p.tracks[ti].regions[ri] = r.keepingCompConsistent(with: old).clampingFades(in: p, moved: edge)
                    return
                }
            }
        }
    }

    // MARK: Project settings

    /// Sets the initial tempo (20...300). Audio regions keep their length in seconds
    /// (see ProjectStore+Tempo.swift).
    public func setTempo(_ bpm: Double) {
        setInitialTempo(bpm)
    }
    /// Ignores invalid signatures (see `TimeSignature.isValid`).
    public func setTimeSignature(_ ts: TimeSignature) {
        guard ts.isValid else { return }
        apply("Change Time Signature") { $0.timeSignature = ts }
    }
    public func setMasterVolume(_ v: Double) {
        guard v.isFinite else { return }
        apply("Master Volume") { $0.masterVolume = min(max(v, 0), 2) }
    }

    // MARK: Persistence (bundle layout in docs/ARCHITECTURE.md; details in ProjectStore+Persistence.swift)

    /// Writes the bundle: creates `audio/`, moves staged imports in, copies referenced audio
    /// from the previous bundle on "Save As", then writes `project.json` atomically.
    public func save(to url: URL) throws {
        try writeBundle(to: url)
    }

    /// Opens a bundle, validating `formatVersion`. Throws `ProjectStoreError`.
    public static func open(_ url: URL) throws -> ProjectStore {
        try readBundle(url)
    }
}
