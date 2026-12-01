import Foundation

// Tempo map and meter (time-signature) changes — contract v3 `tempoChanges` / `meterChanges`.
//
// Tempo rule: audio regions keep their duration in seconds. When the tempo map changes, every
// audio region keeps its start tick (it stays on its bar, like MIDI and markers) and its length in
// ticks is recomputed so the region still covers the same number of seconds of audio; comp-segment
// boundaries inside audio regions are remapped the same way. MIDI regions, automation points and
// markers keep their ticks. Meter changes never move anything (ticks are tempo-independent).

extension ProjectStore {
    public static let tempoRange: ClosedRange<Double> = 20...300

    // MARK: Tempo

    /// Replaces the tempo changes. BPM is clamped to `tempoRange` (non-finite entries are dropped),
    /// ticks are clamped to the timeline, a change at tick 0 becomes `tempoBPM`, and when several
    /// changes share a tick the last one wins. Audio regions are retimed (see file header).
    public func setTempoChanges(_ changes: [TempoChange]) {
        setTempoChanges(changes, actionName: "Tempo Changes")
    }

    /// Adds (or replaces) the tempo change at `tick`. Tick ≤ 0 sets the initial tempo.
    public func addTempoChange(at tick: Tick, bpm: Double) {
        guard bpm.isFinite else { return }
        let t = clampTimeline(tick)
        setTempoChanges(project.tempoChanges.filter { $0.tick != t } + [TempoChange(tick: t, bpm: bpm)],
                        actionName: "Add Tempo Change")
    }

    /// Removes the tempo change at exactly `tick` (tick 0 / `tempoBPM` cannot be removed).
    public func removeTempoChange(at tick: Tick) {
        guard project.tempoChanges.contains(where: { $0.tick == tick }) else { return }
        setTempoChanges(project.tempoChanges.filter { $0.tick != tick }, actionName: "Delete Tempo Change")
    }

    /// Moves the tempo change at `tick` to `newTick` (replacing one already there), optionally with
    /// a new BPM. Moving onto tick 0 makes it the initial tempo.
    public func moveTempoChange(at tick: Tick, to newTick: Tick, bpm: Double? = nil) {
        guard let old = project.tempoChanges.first(where: { $0.tick == tick }) else { return }
        let t = clampTimeline(newTick)
        let moved = TempoChange(tick: t, bpm: bpm.flatMap { $0.isFinite ? $0 : nil } ?? old.bpm)
        setTempoChanges(project.tempoChanges.filter { $0.tick != tick && $0.tick != t } + [moved],
                        actionName: "Move Tempo Change")
    }

    func setTempoChanges(_ changes: [TempoChange], actionName: String) {
        applyTempoMap(actionName: actionName) { p in
            var initial = p.tempoBPM
            p.tempoChanges = Self.sanitizedTempoChanges(changes, initial: &initial)
            p.tempoBPM = initial
        }
    }

    /// Sets the initial tempo (`tempoBPM`), clamped to `tempoRange`, retiming audio regions.
    func setInitialTempo(_ bpm: Double) {
        guard bpm.isFinite else { return }
        applyTempoMap(actionName: "Change Tempo") { $0.tempoBPM = Self.clampedTempo(bpm) }
    }

    /// Applies a tempo-map edit and retimes audio regions against the map before the edit.
    /// Inside a gesture (e.g. dragging a tempo point) regions are retimed from the gesture's
    /// starting state so rounding does not accumulate over many small steps.
    func applyTempoMap(actionName: String, _ change: (inout Project) -> Void) {
        let baseline = gestureBaseline
        apply(actionName) { p in
            let old = p
            change(&p)
            guard p.tempoBPM != old.tempoBPM || p.tempoChanges != old.tempoChanges else { return }
            p = Self.retimingAudioRegions(in: p, from: old, baseline: baseline)
        }
    }

    static func clampedTempo(_ bpm: Double) -> Double { min(max(bpm, tempoRange.lowerBound), tempoRange.upperBound) }

    static func sanitizedTempoChanges(_ changes: [TempoChange], initial: inout Double) -> [TempoChange] {
        var byTick: [Tick: Double] = [:]
        for c in changes where c.bpm.isFinite {
            let t = clampTimeline(c.tick)
            if t == 0 { initial = clampedTempo(c.bpm) } else { byTick[t] = clampedTempo(c.bpm) }
        }
        return byTick.keys.sorted().map { TempoChange(tick: $0, bpm: byTick[$0]!) }
    }

    /// `new` with every audio region's length (and comp boundaries) recomputed so that the seconds
    /// they covered on `old`'s tempo map are preserved. Start ticks are kept. A region found
    /// unchanged in position and content in `baseline` is retimed from that state instead.
    static func retimingAudioRegions(in new: Project, from old: Project, baseline: Project? = nil) -> Project {
        let reference = Dictionary(
            (baseline?.tracks ?? []).flatMap(\.regions).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var p = new
        for ti in p.tracks.indices {
            for ri in p.tracks[ti].regions.indices where p.tracks[ti].regions[ri].isAudio {
                let current = p.tracks[ti].regions[ri]
                if let baseline, let base = reference[current.id], base.start == current.start,
                   base.content == current.content, base.takes == current.takes {
                    let fromBase = retimed(base, from: baseline, to: new)
                    var r = current
                    r.length = fromBase.length
                    r.compSegments = fromBase.compSegments
                    p.tracks[ti].regions[ri] = r.clampingFades(in: new)
                } else {
                    p.tracks[ti].regions[ri] = retimed(current, from: old, to: new)
                }
            }
        }
        return p
    }

    private static func retimed(_ region: Region, from old: Project, to new: Project) -> Region {
        var r = region
        let start = region.start
        let oldStartSeconds = old.seconds(at: start), newStartSeconds = new.seconds(at: start)
        /// Region-relative tick on the old map → region-relative tick on the new map.
        func remap(_ relative: Tick) -> Tick {
            let elapsed = old.seconds(at: start + relative) - oldStartSeconds
            return clampTimeline(new.tick(at: newStartSeconds + elapsed)) - start
        }
        r.length = min(max(1, remap(region.length)), maxTimelineTick)
        r.compSegments = region.compSegments.compactMap { seg in
            let s = remap(seg.start), e = min(remap(seg.start + seg.length), r.length)
            return e > s ? CompSegment(start: s, length: e - s, takeID: seg.takeID) : nil
        }
        return r.clampingFades(in: new)
    }

    // MARK: Meter

    /// Replaces the meter changes. Invalid signatures are dropped, a change at bar ≤ 0 becomes
    /// `timeSignature`, and the last change at a bar wins.
    public func setMeterChanges(_ changes: [MeterChange]) {
        setMeterChanges(changes, actionName: "Meter Changes")
    }

    /// Adds (or replaces) the time signature from bar `bar` (0-based). Bar ≤ 0 sets the initial one.
    public func addMeterChange(atBar bar: Int, _ signature: TimeSignature) {
        guard signature.isValid else { return }
        let b = max(0, bar)
        setMeterChanges(project.meterChanges.filter { $0.bar != b } + [MeterChange(bar: b, timeSignature: signature)],
                        actionName: "Add Meter Change")
    }

    /// Removes the meter change at bar `bar` (0-based).
    public func removeMeterChange(atBar bar: Int) {
        guard project.meterChanges.contains(where: { $0.bar == bar }) else { return }
        setMeterChanges(project.meterChanges.filter { $0.bar != bar }, actionName: "Delete Meter Change")
    }

    private func setMeterChanges(_ changes: [MeterChange], actionName: String) {
        apply(actionName) { p in
            var byBar: [Int: TimeSignature] = [:]
            for c in changes where c.timeSignature.isValid {
                if c.bar <= 0 { p.timeSignature = c.timeSignature } else { byBar[c.bar] = c.timeSignature }
            }
            p.meterChanges = byBar.keys.sorted().map { MeterChange(bar: $0, timeSignature: byBar[$0]!) }
        }
    }
}
