import Foundation

// Named timeline markers (contract v2 `Project.markers`). Edits are one undo step each.
// Markers are stored in insertion order; navigation uses tick order (ties: insertion order).

extension ProjectStore {
    /// Markers in timeline order (equal ticks keep insertion order).
    public var sortedMarkers: [Marker] {
        project.markers.enumerated()
            .sorted { ($0.element.tick, $0.offset) < ($1.element.tick, $1.offset) }
            .map(\.element)
    }

    public func marker(id: UUID) -> Marker? { project.markers.first { $0.id == id } }

    /// Adds a marker at `tick` (clamped to the timeline). A blank name becomes "Marker N".
    /// - Returns: the new marker's id.
    @discardableResult
    public func addMarker(name: String, at tick: Tick) -> UUID {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let marker = Marker(name: trimmed.isEmpty ? "Marker \(project.markers.count + 1)" : trimmed,
                            tick: clampTimeline(tick))
        apply("Add Marker") { $0.markers.append(marker) }
        return marker.id
    }

    /// Renames a marker. Whitespace is trimmed; blank names are ignored.
    public func renameMarker(id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        updateMarker(id: id, actionName: "Rename Marker") { $0.name = trimmed }
    }

    /// Moves a marker to `tick` (clamped to the timeline).
    public func moveMarker(id: UUID, to tick: Tick) {
        updateMarker(id: id, actionName: "Move Marker") { $0.tick = clampTimeline(tick) }
    }

    public func removeMarker(id: UUID) {
        apply("Delete Marker") { $0.markers.removeAll { $0.id == id } }
    }

    /// First marker strictly after `tick`, or nil.
    public func nextMarker(after tick: Tick) -> Marker? {
        sortedMarkers.first { $0.tick > tick }
    }

    /// Last marker strictly before `tick`, or nil.
    public func previousMarker(before tick: Tick) -> Marker? {
        sortedMarkers.last { $0.tick < tick }
    }

    private func updateMarker(id: UUID, actionName: String, _ change: (inout Marker) -> Void) {
        apply(actionName) { p in
            guard let i = p.markers.firstIndex(where: { $0.id == id }) else { return }
            change(&p.markers[i])
        }
    }
}
