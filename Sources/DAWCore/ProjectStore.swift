import Foundation
import Observation

// CONTRACT v1 (signatures frozen). The `core-model` workspace owns the implementation:
// it may change method bodies and add new API, but must not rename or remove what is here.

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
    public let undoManager = UndoManager()
    /// Called after every committed change so the audio engine can reload.
    @ObservationIgnored public var onChange: ((Project) -> Void)?

    public init(project: Project = Project()) { self.project = project }

    // MARK: Core mutation path (every edit goes through here so undo works)

    public func apply(_ actionName: String, _ change: (inout Project) -> Void) {
        let before = project
        var after = project
        change(&after)
        guard after != before else { return }
        commit(after, undoTo: before, actionName: actionName)
    }

    private func commit(_ new: Project, undoTo old: Project, actionName: String) {
        project = new
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { store.commit(old, undoTo: new, actionName: actionName) }
        }
        undoManager.setActionName(actionName)
        onChange?(new)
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
                          colorIndex: project.tracks.count % 8)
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
        updateTrack(id: trackID, actionName: "Add Region") { $0.regions.append(region) }
    }

    public func moveRegion(id: UUID, toTrack trackID: UUID, start: Tick) {
        apply("Move Region") { p in
            guard let src = p.tracks.firstIndex(where: { $0.regions.contains { $0.id == id } }),
                  let dst = p.tracks.firstIndex(where: { $0.id == trackID }),
                  let ri = p.tracks[src].regions.firstIndex(where: { $0.id == id }) else { return }
            var r = p.tracks[src].regions[ri]
            r.start = max(0, start)
            if src == dst {
                p.tracks[src].regions[ri] = r
            } else if p.tracks[src].kind == p.tracks[dst].kind {
                p.tracks[src].regions.remove(at: ri)
                p.tracks[dst].regions.append(r)
            }
        }
    }

    public func resizeRegion(id: UUID, start: Tick, length: Tick) {
        mutateRegion(id: id, actionName: "Resize Region") { r in
            r.start = max(0, start); r.length = max(1, length)
        }
    }

    /// Splits at an absolute timeline tick. No-op when the tick is outside the region.
    public func splitRegion(id: UUID, at tick: Tick) {
        apply("Split Region") { p in
            guard let ti = p.tracks.firstIndex(where: { $0.regions.contains { $0.id == id } }),
                  let ri = p.tracks[ti].regions.firstIndex(where: { $0.id == id }) else { return }
            let r = p.tracks[ti].regions[ri]
            guard tick > r.start, tick < r.start + r.length else { return }
            let leftLength = tick - r.start
            var left = r; left.length = leftLength
            var right = r; right.id = UUID(); right.start = tick; right.length = r.length - leftLength
            switch r.content {
            case let .audio(file, offset):
                right.content = .audio(file: file, offsetSeconds: offset + p.seconds(at: leftLength))
            case let .midi(notes):
                left.content = .midi(notes: notes.filter { $0.start < leftLength })
                right.content = .midi(notes: notes.filter { $0.start >= leftLength }.map {
                    var n = $0; n.id = UUID(); n.start -= leftLength; return n
                })
            }
            p.tracks[ti].regions[ri] = left
            p.tracks[ti].regions.append(right)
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
        apply(actionName) { p in
            for ti in p.tracks.indices {
                if let ri = p.tracks[ti].regions.firstIndex(where: { $0.id == id }) {
                    change(&p.tracks[ti].regions[ri]); return
                }
            }
        }
    }

    // MARK: Project settings

    public func setTempo(_ bpm: Double) { apply("Change Tempo") { $0.tempoBPM = min(max(bpm, 20), 300) } }
    public func setTimeSignature(_ ts: TimeSignature) { apply("Change Time Signature") { $0.timeSignature = ts } }
    public func setMasterVolume(_ v: Double) { apply("Master Volume") { $0.masterVolume = min(max(v, 0), 2) } }

    // MARK: Persistence (bundle layout in docs/ARCHITECTURE.md)

    public func save(to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.appendingPathComponent("audio"), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(project).write(to: url.appendingPathComponent("project.json"), options: .atomic)
        bundleURL = url
    }

    public static func open(_ url: URL) throws -> ProjectStore {
        let data = try Data(contentsOf: url.appendingPathComponent("project.json"))
        let store = ProjectStore(project: try JSONDecoder().decode(Project.self, from: data))
        store.bundleURL = url
        return store
    }
}
