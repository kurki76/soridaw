import AVFoundation
import DAWCore

/// Writes the input device to a WAV file from a tap (a background thread, not the render thread).
///
/// The tap thread and the main thread share the file, so access is serialised with an
/// unfair lock (acceptable here: taps do not run on the real-time render thread).
final class AudioTake: @unchecked Sendable {
    let trackID: UUID
    let url: URL
    /// Name stored in the region: relative to `<bundle>/audio/`, or absolute when there is no bundle.
    let storedName: String
    let sampleRate: Double
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var file: AVAudioFile?
    private var frames: Int64 = 0
    private var firstHost: UInt64 = 0
    private var failures = 0

    init(trackID: UUID, url: URL, storedName: String, format: AVAudioFormat) throws {
        self.trackID = trackID
        self.url = url
        self.storedName = storedName
        sampleRate = format.sampleRate
        lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        file = try AVAudioFile(forWriting: url,
                               settings: OfflineRenderer.wavSettings(sampleRate: format.sampleRate,
                                                                     channels: Int(format.channelCount)),
                               commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    deinit { lock.deallocate() }

    private func locked<T>(_ body: () -> T) -> T {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return body()
    }

    /// Tap thread.
    func append(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        locked {
            guard let file else { return }
            if frames == 0, firstHost == 0, time.isHostTimeValid { firstHost = time.hostTime }
            do {
                try file.write(from: buffer)
                frames += Int64(buffer.frameLength)
            } catch {
                failures += 1
            }
        }
    }

    /// Closes the file; later tap callbacks are ignored. Returns what was captured.
    func finish() -> (frames: Int64, firstHostTime: UInt64, failures: Int) {
        locked {
            file = nil
            return (frames, firstHost, failures)
        }
    }
}

/// Collects live notes for a record-armed instrument track.
struct MIDITake {
    let trackID: UUID
    var notes: [MIDINote] = []
    var held: [UInt8: (start: Tick, velocity: UInt8)] = [:]

    mutating func noteOn(pitch: UInt8, velocity: UInt8, at tick: Tick) {
        if held[pitch] != nil { noteOff(pitch: pitch, at: tick) }
        held[pitch] = (tick, velocity)
    }

    mutating func noteOff(pitch: UInt8, at tick: Tick) {
        guard let start = held.removeValue(forKey: pitch) else { return }
        notes.append(MIDINote(pitch: pitch, velocity: max(1, start.velocity), start: start.start, length: max(1, tick - start.start)))
    }

    mutating func closeAll(at tick: Tick) {
        for pitch in held.keys.sorted() { noteOff(pitch: pitch, at: tick) }
    }
}

/// Maps input host times onto the timeline and turns takes into regions. Pure where possible.
enum RecordingMath {
    /// Engine sample time corresponding to `hostTime`, from a clock (engine sample, host time) pair.
    static func engineTime(ofHostTime hostTime: UInt64, stamp: (sample: Int64, hostTime: UInt64), sampleRate: Double) -> Int64 {
        let seconds = AVAudioTime.seconds(forHostTime: hostTime) - AVAudioTime.seconds(forHostTime: stamp.hostTime)
        return stamp.sample + Int64((seconds * sampleRate).rounded())
    }

    /// Builds the region for an audio take.
    /// - Parameters:
    ///   - inputStart: timeline sample (engine rate) where the first captured sample belongs,
    ///     already latency compensated.
    ///   - recordStart: timeline sample where recording began.
    static func audioRegion(name: String, storedName: String, frames: Int64, fileSampleRate: Double,
                            inputStart: Int64, recordStart: Int64, tempo: TempoMap) -> Region? {
        let skipSeconds = max(0, Double(recordStart - inputStart) / tempo.sampleRate)
        let regionStart = max(inputStart, recordStart)
        let usableSeconds = Double(frames) / fileSampleRate - skipSeconds
        guard usableSeconds > 0 else { return nil }
        let startTick = tempo.tick(atSample: regionStart)
        let endTick = tempo.tick(atSample: regionStart + Int64((usableSeconds * tempo.sampleRate).rounded()))
        guard endTick > startTick else { return nil }
        return Region(name: name, start: startTick, length: endTick - startTick,
                      content: .audio(file: storedName, offsetSeconds: skipSeconds))
    }

    static func midiRegion(name: String, take: MIDITake, recordStart: Tick, recordEnd: Tick) -> Region? {
        guard !take.notes.isEmpty else { return nil }
        let notes = take.notes.map { note -> MIDINote in
            var relative = note
            relative.start = max(0, note.start - recordStart)
            return relative
        }.sorted { $0.start < $1.start }
        let lastEnd = notes.map { $0.start + $0.length }.max() ?? 1
        return Region(name: name, start: recordStart, length: max(recordEnd - recordStart, lastEnd, 1), content: .midi(notes: notes))
    }

    /// File name for a new take: `Take-<track>-<yyyyMMdd-HHmmss>-<id>.wav`.
    static func fileName(trackName: String, date: Date = Date()) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = String(trackName.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }).prefix(32)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let suffix = UUID().uuidString.prefix(6)
        return "Take-\(cleaned.isEmpty ? "Track" : String(cleaned))-\(formatter.string(from: date))-\(suffix).wav"
    }
}
