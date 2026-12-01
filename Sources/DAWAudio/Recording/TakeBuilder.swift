import Foundation
import DAWCore

/// Where a live event happened while recording: the cycle pass (0 without a cycle) and the tick.
struct RecordPosition: Equatable {
    var pass: Int
    var tick: Tick
}

/// The part of the timeline a recording keeps: the cycle range (cycle recording) or the
/// linear record range, narrowed to the punch range when punch is on.
struct RecordWindow: Equatable {
    var start: Tick
    /// nil = until the recording stops (linear recording without punch-out).
    var end: Tick?
    var isCycle: Bool

    init(start: Tick, end: Tick?, isCycle: Bool) {
        self.start = start; self.end = end; self.isCycle = isCycle
    }

    /// Window for a recording that began at `recordStart` with the given transport settings.
    init(recordStart: Tick, cycle: (start: Tick, end: Tick)?, punch: (start: Tick, end: Tick)?) {
        if let cycle {
            start = cycle.start; end = cycle.end; isCycle = true
        } else {
            start = recordStart; end = nil; isCycle = false
        }
        if let punch {
            start = max(start, punch.start)
            end = min(end ?? punch.end, punch.end)
        }
    }

    func contains(_ tick: Tick) -> Bool { tick >= start && tick < (end ?? .max) }
}

/// Live notes and controllers of a record-armed instrument track, with their passes.
struct MIDITake {
    enum Event {
        case note(pitch: UInt8, velocity: UInt8, isOn: Bool)
        case control(MIDIControlEvent.Kind, Double)
    }

    let trackID: UUID
    private(set) var events: [(position: RecordPosition, event: Event)] = []

    init(trackID: UUID) { self.trackID = trackID }

    mutating func noteOn(pitch: UInt8, velocity: UInt8, at position: RecordPosition) {
        events.append((position, .note(pitch: min(pitch, 127), velocity: max(1, min(velocity, 127)), isOn: true)))
    }

    mutating func noteOff(pitch: UInt8, at position: RecordPosition) {
        events.append((position, .note(pitch: min(pitch, 127), velocity: 0, isOn: false)))
    }

    mutating func control(_ kind: MIDIControlEvent.Kind, value: Double, at position: RecordPosition) {
        events.append((position, .control(kind, value)))
    }

    var isEmpty: Bool { events.isEmpty }
}

/// Turns recordings into regions: one region per track, with a `Take` per cycle pass.
enum TakeBuilder {
    /// MIDI content of one pass, relative to the window start.
    struct PassContent {
        var notes: [MIDINote] = []
        var controllers: [MIDIControlEvent] = []
        var lastEnd: Tick = 0
    }

    /// Splits a MIDI take into passes. Notes are kept when they start inside the window;
    /// they end at their note-off, the window end, the end of their pass, or `stop`.
    static func midiPasses(_ take: MIDITake, window: RecordWindow, stop: RecordPosition) -> [Int: PassContent] {
        var passes: [Int: PassContent] = [:]
        var open: [UInt8: [(position: RecordPosition, velocity: UInt8)]] = [:]
        let windowEnd = window.end ?? .max

        func close(_ pitch: UInt8, at end: RecordPosition) {
            guard var held = open[pitch], !held.isEmpty else { return }
            let start = held.removeFirst()
            open[pitch] = held
            guard window.contains(start.position.tick) else { return }
            // Held across a cycle wrap: the note ends at the window end of its own pass.
            var endTick = end.pass == start.position.pass ? end.tick : windowEnd
            endTick = min(endTick, windowEnd)
            let length = max(1, endTick - start.position.tick)
            var content = passes[start.position.pass, default: PassContent()]
            let relative = start.position.tick - window.start
            content.notes.append(MIDINote(pitch: pitch, velocity: start.velocity, start: relative, length: length))
            content.lastEnd = max(content.lastEnd, relative + length)
            passes[start.position.pass] = content
        }

        for (position, event) in take.events {
            switch event {
            case let .note(pitch, velocity, true):
                if open[pitch]?.isEmpty == false { close(pitch, at: position) }
                open[pitch, default: []].append((position, velocity))
            case let .note(pitch, _, false):
                close(pitch, at: position)
            case let .control(kind, value):
                guard window.contains(position.tick) else { continue }
                passes[position.pass, default: PassContent()].controllers.append(
                    MIDIControlEvent(tick: position.tick - window.start, kind: kind, value: value))
            }
        }
        for pitch in open.keys.sorted() {
            while open[pitch]?.isEmpty == false { close(pitch, at: stop) }
        }
        for key in passes.keys {
            passes[key]?.notes.sort { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
        }
        return passes
    }

    /// The region for a MIDI take, or nil when nothing was played inside the window.
    /// Cycle recordings get one take per pass that has notes (the last one plays).
    static func midiRegion(name: String, take: MIDITake, window: RecordWindow, stop: RecordPosition) -> Region? {
        let passes = midiPasses(take, window: window, stop: stop)
        if window.isCycle {
            let played = passes.keys.sorted().filter { !(passes[$0]?.notes.isEmpty ?? true) }
            guard let last = played.last, let end = window.end, end > window.start else { return nil }
            let takes = played.enumerated().map { index, pass in
                Take(name: "Take \(index + 1)", content: .midi(notes: passes[pass]?.notes ?? []))
            }
            var region = Region(name: name, start: window.start, length: end - window.start,
                                content: takes[takes.count - 1].content)
            region.takes = takes
            region.midiControllers = passes[last]?.controllers ?? []
            return region
        }
        guard let content = passes[0], !content.notes.isEmpty || !content.controllers.isEmpty else { return nil }
        let recorded = (window.end.map { min($0, stop.tick) } ?? stop.tick) - window.start
        let length = window.end == nil ? max(recorded, content.lastEnd, 1) : max(recorded, 1)
        var region = Region(name: name, start: window.start, length: length, content: .midi(notes: content.notes))
        region.midiControllers = content.controllers
        return region
    }

    /// Cycle audio takes: one per pass that starts at the window start within the recorded file.
    /// - Parameters:
    ///   - inputStart: linear (unwrapped) timeline sample of the file's first frame.
    ///   - recordedSamples: file length in engine samples.
    ///   - plan: the recording's transport plan (cycle in samples).
    ///   - minimumSamples: a final partial pass shorter than this is dropped.
    static func cycleAudioRegion(name: String, storedName: String, window: RecordWindow, inputStart: Int64,
                                 recordedSamples: Int64, plan: TransportPlan, tempo: TempoMap,
                                 minimumSamples: Int64) -> Region? {
        guard let end = window.end, end > window.start, plan.isCycleActive else { return nil }
        let windowStart = tempo.samples(at: window.start)
        let windowLength = tempo.samples(at: end) - windowStart
        let recordedEnd = inputStart + recordedSamples
        var takes: [Take] = []
        var pass = 0
        while true {
            // Linear timeline position of the window start in this pass.
            let linear = pass == 0
                ? windowStart
                : plan.cycleEnd + Int64(pass - 1) * plan.cycleLength + (windowStart - plan.cycleStart)
            if linear >= recordedEnd { break }
            let recorded = min(recordedEnd - linear, windowLength)
            let startsInsideRecording = linear >= inputStart && (pass > 0 || plan.startPosition <= windowStart)
            if startsInsideRecording, recorded >= min(windowLength, minimumSamples) {
                let offset = Double(linear - inputStart) / tempo.sampleRate
                takes.append(Take(name: "Take \(takes.count + 1)", content: .audio(file: storedName, offsetSeconds: offset)))
            }
            pass += 1
        }
        guard let last = takes.last else { return nil }
        var region = Region(name: name, start: window.start, length: end - window.start, content: last.content)
        region.takes = takes
        return region
    }
}
