import DAWCore

/// Converts between musical ticks and timeline samples following the project's tempo map
/// (`tempoBPM` + `tempoChanges`, step changes) and meter map (`timeSignature` + `meterChanges`).
///
/// Mirrors `Project.seconds(at:)` exactly (seconds × sample rate, rounded). Main thread;
/// the render thread uses the equivalent `BeatGrid`.
struct TempoMap: Equatable, Sendable {
    /// Tempo from `tick` on; `seconds` is the time of `tick`.
    struct TempoSegment: Equatable, Sendable {
        var tick: Tick
        var seconds: Double
        var bpm: Double
    }

    /// Time signature from `bar` (0-based) on; `tick` is the bar's first tick.
    struct MeterSegment: Equatable, Sendable {
        var bar: Int
        var tick: Tick
        var signature: TimeSignature
    }

    static let minimumBPM = 1.0

    let sampleRate: Double
    private(set) var tempos: [TempoSegment]
    private(set) var meters: [MeterSegment]

    init(sampleRate: Double, tempoBPM: Double, timeSignature: TimeSignature = TimeSignature(),
         tempoChanges: [TempoChange] = [], meterChanges: [MeterChange] = []) {
        self.sampleRate = sampleRate
        tempos = Self.tempoSegments(initial: tempoBPM, changes: tempoChanges)
        meters = Self.meterSegments(initial: timeSignature, changes: meterChanges)
    }

    init(project: Project, sampleRate: Double? = nil) {
        self.init(sampleRate: sampleRate ?? project.sampleRate, tempoBPM: project.tempoBPM,
                  timeSignature: project.timeSignature, tempoChanges: project.tempoChanges,
                  meterChanges: project.meterChanges)
    }

    // MARK: - Building

    private static func tempoSegments(initial: Double, changes: [TempoChange]) -> [TempoSegment] {
        var segments = [TempoSegment(tick: 0, seconds: 0, bpm: clampBPM(initial))]
        for change in changes.sorted(by: { $0.tick < $1.tick }) where change.tick >= 0 {
            let last = segments[segments.count - 1]
            if change.tick <= last.tick {
                // Same tick (or tick 0): the later change replaces the tempo.
                segments[segments.count - 1].bpm = clampBPM(change.bpm)
                continue
            }
            let seconds = last.seconds + secondsFor(ticks: change.tick - last.tick, bpm: last.bpm)
            segments.append(TempoSegment(tick: change.tick, seconds: seconds, bpm: clampBPM(change.bpm)))
        }
        return segments
    }

    private static func meterSegments(initial: TimeSignature, changes: [MeterChange]) -> [MeterSegment] {
        var segments = [MeterSegment(bar: 0, tick: 0, signature: initial)]
        for change in changes.sorted(by: { $0.bar < $1.bar }) where change.bar >= 0 {
            let last = segments[segments.count - 1]
            if change.bar <= last.bar {
                segments[segments.count - 1].signature = change.timeSignature
                continue
            }
            let tick = last.tick + Tick(change.bar - last.bar) * ticksPerBar(last.signature)
            segments.append(MeterSegment(bar: change.bar, tick: tick, signature: change.timeSignature))
        }
        return segments
    }

    private static func clampBPM(_ bpm: Double) -> Double { bpm.isFinite ? max(bpm, minimumBPM) : 120 }

    static func secondsFor(ticks: Tick, bpm: Double) -> Double {
        Double(ticks) / Double(ticksPerQuarter) * 60.0 / bpm
    }

    /// Length of one metronome beat (the denominator note) in ticks.
    static func ticksPerBeat(_ signature: TimeSignature) -> Tick {
        max(1, ticksPerQuarter * 4 / Tick(max(signature.denominator, 1)))
    }

    static func ticksPerBar(_ signature: TimeSignature) -> Tick {
        ticksPerBeat(signature) * Tick(max(signature.numerator, 1))
    }

    // MARK: - Lookup

    private func tempoIndex(atTick tick: Tick) -> Int {
        var low = 0, high = tempos.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if tempos[mid].tick <= tick { low = mid } else { high = mid - 1 }
        }
        return low
    }

    private func meterIndex(atTick tick: Tick) -> Int {
        var low = 0, high = meters.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if meters[mid].tick <= tick { low = mid } else { high = mid - 1 }
        }
        return low
    }

    /// Seconds at `tick` (same as `Project.seconds(at:)`).
    func seconds(at tick: Tick) -> Double {
        let segment = tempos[tempoIndex(atTick: tick)]
        return segment.seconds + Self.secondsFor(ticks: tick - segment.tick, bpm: segment.bpm)
    }

    func samples(at tick: Tick) -> Int64 { Int64((seconds(at: tick) * sampleRate).rounded()) }

    /// Tick at a timeline sample (rounded down).
    func tick(atSample sample: Int64) -> Tick {
        let seconds = Double(sample) / sampleRate
        var index = tempos.count - 1
        while index > 0, tempos[index].seconds > seconds { index -= 1 }
        let segment = tempos[index]
        let ticks = (seconds - segment.seconds) * segment.bpm / 60.0 * Double(ticksPerQuarter)
        // Guard against floating error just below an exact tick.
        return segment.tick + Tick((ticks + 1e-6).rounded(.down))
    }

    /// Tempo in effect at `tick`.
    func bpm(at tick: Tick) -> Double { tempos[tempoIndex(atTick: tick)].bpm }

    /// Initial tempo.
    var tempoBPM: Double { tempos[0].bpm }

    func samplesPerTick(at tick: Tick) -> Double { sampleRate * 60.0 / (bpm(at: tick) * Double(ticksPerQuarter)) }

    /// Samples per tick at the start of the song.
    var samplesPerTick: Double { samplesPerTick(at: 0) }

    func timeSignature(at tick: Tick) -> TimeSignature { meters[meterIndex(atTick: tick)].signature }

    var timeSignature: TimeSignature { meters[0].signature }

    /// Length of one metronome beat (the time-signature denominator note) at `tick`, in samples.
    func samplesPerBeat(at tick: Tick) -> Double {
        samplesPerTick(at: tick) * Double(Self.ticksPerBeat(timeSignature(at: tick)))
    }

    var samplesPerBeat: Double { samplesPerBeat(at: 0) }

    func beatsPerBar(at tick: Tick) -> Int { max(timeSignature(at: tick).numerator, 1) }

    var beatsPerBar: Int { beatsPerBar(at: 0) }

    /// True when the map has a single tempo and meter.
    var isConstant: Bool { tempos.count == 1 && meters.count == 1 }
}

/// Render-thread copy of a `TempoMap`: tempo and meter segments in preallocated memory,
/// with allocation-free lookups for the metronome and automation.
final class BeatGrid: @unchecked Sendable {
    struct Tempo {
        var tick: Tick
        var sample: Double      // exact (unrounded) timeline sample of `tick`
        var samplesPerTick: Double
    }

    struct Meter {
        var tick: Tick
        var ticksPerBeat: Tick
        var beatsPerBar: Int
    }

    static let standard = BeatGrid(tempo: TempoMap(sampleRate: 48_000, tempoBPM: 120))

    private let tempos: UnsafeMutableBufferPointer<Tempo>
    private let meters: UnsafeMutableBufferPointer<Meter>

    init(tempo map: TempoMap) {
        let tempoValues = map.tempos.map {
            Tempo(tick: $0.tick, sample: $0.seconds * map.sampleRate,
                  samplesPerTick: map.sampleRate * 60.0 / ($0.bpm * Double(ticksPerQuarter)))
        }
        let meterValues = map.meters.map {
            Meter(tick: $0.tick, ticksPerBeat: TempoMap.ticksPerBeat($0.signature),
                  beatsPerBar: max($0.signature.numerator, 1))
        }
        tempos = .allocate(capacity: tempoValues.count)
        _ = tempos.initialize(from: tempoValues)
        meters = .allocate(capacity: meterValues.count)
        _ = meters.initialize(from: meterValues)
    }

    deinit {
        tempos.deallocate()
        meters.deallocate()
    }

    @inline(__always)
    private func tempoIndex(atTick tick: Tick) -> Int {
        var low = 0, high = tempos.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if tempos[mid].tick <= tick { low = mid } else { high = mid - 1 }
        }
        return low
    }

    @inline(__always)
    private func tempoIndex(atSample sample: Double) -> Int {
        var low = 0, high = tempos.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if tempos[mid].sample <= sample { low = mid } else { high = mid - 1 }
        }
        return low
    }

    /// Timeline sample of `tick` (rounded, as `TempoMap.samples(at:)`).
    @inline(__always)
    func sample(atTick tick: Tick) -> Int64 {
        let segment = tempos[tempoIndex(atTick: tick)]
        return Int64((segment.sample + Double(tick - segment.tick) * segment.samplesPerTick).rounded())
    }

    /// Fractional tick at a timeline sample.
    @inline(__always)
    func tick(atSample sample: Int64) -> Double {
        let position = Double(sample)
        let segment = tempos[tempoIndex(atSample: position)]
        return Double(segment.tick) + (position - segment.sample) / segment.samplesPerTick
    }

    /// The first metronome beat at or after `sample`, and whether it starts a bar.
    func nextBeat(atOrAfter sample: Int64) -> (sample: Int64, isAccent: Bool) {
        let tick = max(0, tick(atSample: sample))
        var index = 0
        while index + 1 < meters.count, Double(meters[index + 1].tick) <= tick { index += 1 }
        var meter = meters[index]
        var beat = max(0, Int64(((tick - Double(meter.tick)) / Double(meter.ticksPerBeat)).rounded(.down)) - 1)
        while true {
            let beatTick = meter.tick + beat * meter.ticksPerBeat
            if index + 1 < meters.count, beatTick >= meters[index + 1].tick {
                index += 1
                meter = meters[index]
                beat = 0
                continue
            }
            let beatSample = self.sample(atTick: beatTick)
            if beatSample >= sample { return (beatSample, beat % Int64(meter.beatsPerBar) == 0) }
            beat += 1
        }
    }
}
