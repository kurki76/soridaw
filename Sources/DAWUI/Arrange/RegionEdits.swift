import DAWCore
import Foundation

/// Pure project transforms used by multi-region gestures. Each runs inside a single
/// `ProjectStore.apply` so a whole drag is one undo step and one engine reload.
enum RegionEdits {
    struct Placement: Equatable {
        var trackIndex: Int
        var start: Tick
    }

    /// Where each region would land after shifting by `deltaTicks` and `deltaTracks`.
    /// Regions keep their own track when the target track is a different kind or out of range,
    /// and the time shift is limited so no region starts before tick 0.
    static func placements(in project: Project, ids: Set<UUID>, deltaTicks: Tick, deltaTracks: Int) -> [UUID: Placement] {
        let tracks = project.tracks
        var earliest = Tick.max
        for t in tracks { for r in t.regions where ids.contains(r.id) { earliest = min(earliest, r.start) } }
        guard earliest != .max else { return [:] }
        let dt = max(deltaTicks, -earliest)

        var result: [UUID: Placement] = [:]
        for (ti, t) in tracks.enumerated() {
            for r in t.regions where ids.contains(r.id) {
                let target = ti + deltaTracks
                let sameKind = tracks.indices.contains(target) && tracks[target].kind == t.kind
                result[r.id] = Placement(trackIndex: sameKind ? target : ti, start: r.start + dt)
            }
        }
        return result
    }

    /// Moves (or, with `copy`, duplicates) the regions to their placements.
    /// Returns ids of the regions at their destination (new ids when copying).
    @discardableResult
    static func move(_ project: inout Project, placements: [UUID: Placement], copy: Bool) -> Set<UUID> {
        var moved: [(Int, Region)] = []
        for ti in project.tracks.indices {
            for r in project.tracks[ti].regions {
                guard let p = placements[r.id] else { continue }
                var nr = copy ? duplicate(r) : r
                nr.start = p.start
                moved.append((p.trackIndex, nr))
            }
            if !copy { project.tracks[ti].regions.removeAll { placements[$0.id] != nil } }
        }
        for (ti, r) in moved { project.tracks[ti].regions.append(r) }
        return Set(moved.map { $0.1.id })
    }

    static func duplicate(_ r: Region) -> Region {
        var c = r
        c.id = UUID()
        if case let .midi(notes) = r.content {
            c.content = .midi(notes: notes.map { var n = $0; n.id = UUID(); return n })
        }
        return c
    }

    /// Trims or extends the region's left edge while keeping its content anchored on the timeline:
    /// MIDI notes keep their absolute positions and the audio file offset moves with the edge.
    static func moveLeftEdge(_ r: inout Region, to newStart: Tick, seconds: (Tick) -> Double) {
        let end = r.start + r.length
        let start = min(max(0, newStart), end - 1)
        let delta = start - r.start
        guard delta != 0 else { return }
        r.start = start
        r.length = end - start
        switch r.content {
        case let .audio(file, offset):
            let shifted = delta >= 0 ? offset + seconds(delta) : offset - seconds(-delta)
            r.content = .audio(file: file, offsetSeconds: max(0, shifted))
        case let .midi(notes):
            r.content = .midi(notes: notes.compactMap { n in
                var m = n
                m.start -= delta
                return m.start >= 0 ? m : nil
            })
        }
    }

    /// Regions on `trackIndex` that contain `tick` strictly inside them.
    static func regionsCrossing(_ tick: Tick, in track: Track) -> [UUID] {
        track.regions.filter { tick > $0.start && tick < $0.start + $0.length }.map(\.id)
    }

    /// Moves the track at `from` so it ends up at index `to` (clamped).
    static func moveTrack(_ project: inout Project, from: Int, to: Int) {
        guard project.tracks.indices.contains(from) else { return }
        let target = min(max(0, to), project.tracks.count - 1)
        guard target != from else { return }
        let t = project.tracks.remove(at: from)
        project.tracks.insert(t, at: target)
    }
}
