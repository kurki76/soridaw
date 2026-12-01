import DAWCore

/// Converts between musical ticks and timeline samples for a single-tempo project.
struct TempoMap: Equatable, Sendable {
    var sampleRate: Double
    var tempoBPM: Double
    var timeSignature: TimeSignature

    init(sampleRate: Double, tempoBPM: Double, timeSignature: TimeSignature = TimeSignature()) {
        self.sampleRate = sampleRate
        self.tempoBPM = max(tempoBPM, 1)
        self.timeSignature = timeSignature
    }

    init(project: Project) {
        self.init(sampleRate: project.sampleRate, tempoBPM: project.tempoBPM, timeSignature: project.timeSignature)
    }

    var samplesPerTick: Double { sampleRate * 60.0 / (tempoBPM * Double(ticksPerQuarter)) }

    func samples(at tick: Tick) -> Int64 { Int64((Double(tick) * samplesPerTick).rounded()) }

    func tick(atSample sample: Int64) -> Tick { Tick((Double(sample) / samplesPerTick).rounded(.down)) }

    /// Length of one metronome beat (the time-signature denominator note) in samples.
    var samplesPerBeat: Double {
        let denominator = max(timeSignature.denominator, 1)
        return samplesPerTick * Double(ticksPerQuarter) * 4.0 / Double(denominator)
    }

    var beatsPerBar: Int { max(timeSignature.numerator, 1) }
}
