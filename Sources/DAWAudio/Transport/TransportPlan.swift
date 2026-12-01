/// Immutable description of what the transport is doing, shared with every render block.
///
/// Time domains:
/// - *engine time*: the render sample time that AVAudioEngine passes to nodes.
/// - *elapsed*: engine time minus `anchor` (0 = the first sample of playback).
/// - *timeline*: sample position in the song (0 = tick 0), including cycle wrapping.
final class TransportPlan: @unchecked Sendable {
    let generation: Int64
    let isPlaying: Bool
    let anchor: Int64
    let startPosition: Int64
    let isCycleActive: Bool
    let cycleStart: Int64
    let cycleEnd: Int64
    let isMetronomeOn: Bool
    /// Tempo and meter map for metronome beats (timeline samples).
    let grid: BeatGrid
    /// Count-in beat length and bar size (tempo and meter at the record start).
    let samplesPerBeat: Double
    let beatsPerBar: Int
    /// Engine time where a recording count-in starts clicking (== `anchor` when there is none).
    let countInStart: Int64

    init(generation: Int64 = 0, isPlaying: Bool = false, anchor: Int64 = 0, startPosition: Int64 = 0,
         cycleEnabled: Bool = false, cycleStart: Int64 = 0, cycleEnd: Int64 = 0,
         isMetronomeOn: Bool = false, grid: BeatGrid = .standard,
         samplesPerBeat: Double = 24_000, beatsPerBar: Int = 4, countInStart: Int64? = nil) {
        self.generation = generation
        self.isPlaying = isPlaying
        self.anchor = anchor
        self.startPosition = max(0, startPosition)
        self.isCycleActive = cycleEnabled && cycleEnd > cycleStart && cycleStart >= 0 && startPosition < cycleEnd
        self.cycleStart = cycleStart
        self.cycleEnd = cycleEnd
        self.isMetronomeOn = isMetronomeOn
        self.grid = grid
        self.samplesPerBeat = max(samplesPerBeat, 1)
        self.beatsPerBar = max(beatsPerBar, 1)
        self.countInStart = min(countInStart ?? anchor, anchor)
    }

    var hasCountIn: Bool { countInStart < anchor }

    var cycleLength: Int64 { cycleEnd - cycleStart }

    /// Timeline position for an elapsed sample count (>= 0).
    @inline(__always)
    func timeline(atElapsed elapsed: Int64) -> Int64 {
        let linear = startPosition + elapsed
        guard isCycleActive, linear >= cycleEnd else { return linear }
        return cycleStart + (linear - cycleEnd) % cycleLength
    }

    /// True when `elapsed` is the first sample after a jump back to the cycle start.
    @inline(__always)
    func isLoopPoint(elapsed: Int64) -> Bool {
        guard isCycleActive, elapsed > 0 else { return false }
        let past = startPosition + elapsed - cycleEnd
        return past >= 0 && past % cycleLength == 0
    }

    /// Cycle pass of an elapsed sample count: 0 until the first wrap, then 1, 2, ...
    func pass(atElapsed elapsed: Int64) -> Int {
        guard isCycleActive else { return 0 }
        let past = startPosition + elapsed - cycleEnd
        return past < 0 ? 0 : Int(past / cycleLength) + 1
    }

    /// Timeline position for an engine time, clamped to the start while pre-rolling.
    func timeline(atEngineTime time: Int64) -> Int64 {
        guard isPlaying, time > anchor else { return startPosition }
        return timeline(atElapsed: time - anchor)
    }

    func with(isMetronomeOn: Bool) -> TransportPlan {
        TransportPlan(generation: generation, isPlaying: isPlaying, anchor: anchor, startPosition: startPosition,
                      cycleEnabled: isCycleActive, cycleStart: cycleStart, cycleEnd: cycleEnd,
                      isMetronomeOn: isMetronomeOn, grid: grid, samplesPerBeat: samplesPerBeat,
                      beatsPerBar: beatsPerBar, countInStart: countInStart)
    }
}

/// A contiguous run of frames inside one render block that maps to contiguous timeline samples.
struct PlaybackChunk: Equatable {
    var frameOffset: Int
    var frameCount: Int
    var timelineStart: Int64
    /// The chunk begins exactly where playback started (elapsed 0).
    var startsPlayback: Bool
    /// The chunk begins right after a jump back to the cycle start.
    var startsAtLoop: Bool
}

/// Splits a render block into chunks at cycle-wrap boundaries. Allocation free.
struct PlaybackChunks: Sequence, IteratorProtocol {
    private let plan: TransportPlan
    private let blockStart: Int64
    private var cursor: Int64
    private let end: Int64

    init(plan: TransportPlan, blockStart: Int64, frameCount: Int) {
        self.plan = plan
        self.blockStart = blockStart
        self.cursor = blockStart
        self.end = blockStart + Int64(frameCount)
    }

    mutating func next() -> PlaybackChunk? {
        guard plan.isPlaying else { return nil }
        if cursor < plan.anchor { cursor = Swift.min(plan.anchor, end) }
        guard cursor < end else { return nil }
        let elapsed = cursor - plan.anchor
        let timeline = plan.timeline(atElapsed: elapsed)
        var count = end - cursor
        if plan.isCycleActive { count = Swift.min(count, plan.cycleEnd - timeline) }
        let chunk = PlaybackChunk(frameOffset: Int(cursor - blockStart), frameCount: Int(count),
                                  timelineStart: timeline, startsPlayback: elapsed == 0,
                                  startsAtLoop: plan.isLoopPoint(elapsed: elapsed))
        cursor += count
        return chunk
    }
}
