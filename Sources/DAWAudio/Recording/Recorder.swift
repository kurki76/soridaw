import AVFoundation
import DAWCore

/// Writes chosen channels of an `InputRing` to a 24-bit WAV file.
///
/// `drain` runs on the recorder's serial queue (never the I/O or render thread), so the file
/// needs no further locking.
final class AudioTake: @unchecked Sendable {
    let trackID: UUID
    let url: URL
    /// Name stored in the region: relative to `<bundle>/audio/`, or absolute when there is no bundle.
    let storedName: String
    let channels: [Int]
    let ring: InputRing
    /// Absolute ring frame of the first recorded sample.
    let firstFrame: Int64
    var sampleRate: Double { ring.sampleRate }
    private var file: AVAudioFile?
    private var nextFrame: Int64
    private(set) var failures = 0

    init(trackID: UUID, url: URL, storedName: String, channels: [Int], ring: InputRing, firstFrame: Int64) throws {
        self.trackID = trackID
        self.url = url
        self.storedName = storedName
        self.channels = channels
        self.ring = ring
        self.firstFrame = firstFrame
        nextFrame = firstFrame
        file = try AVAudioFile(forWriting: url,
                               settings: OfflineRenderer.wavSettings(sampleRate: ring.sampleRate, channels: channels.count),
                               commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    var frames: Int64 { nextFrame - firstFrame }

    /// Writes everything the ring holds past `nextFrame`. Recorder queue.
    func drain() {
        guard let file else { return }
        let written = ring.written.load()
        let oldest = written - Int64(ring.capacity) + 1
        if nextFrame < oldest {
            // The writer fell behind the ring: keep time aligned with silence for the lost part.
            failures += 1
            writeSilence(count: oldest - nextFrame, to: file)
        }
        while nextFrame < written {
            let count = Int(min(written - nextFrame, Int64(Self.chunkFrames)))
            guard let buffer = ring.copy(from: nextFrame, count: count, channels: channels) else { failures += 1; return }
            do { try file.write(from: buffer) } catch { failures += 1 }
            nextFrame += Int64(count)
        }
    }

    private static let chunkFrames = 16_384

    private func writeSilence(count: Int64, to file: AVAudioFile) {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: ring.sampleRate,
                                         channels: AVAudioChannelCount(channels.count), interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        for channel in 0..<channels.count { buffer.floatChannelData?[channel].update(repeating: 0, count: Int(count)) }
        try? file.write(from: buffer)
        nextFrame += count
    }

    /// Final drain and close. Recorder queue.
    func finish() -> (frames: Int64, failures: Int) {
        drain()
        file = nil
        return (frames, failures)
    }
}

/// Drains audio takes from the input ring on a background queue.
final class TakeWriter {
    static let interval: DispatchTimeInterval = .milliseconds(50)
    private let queue = DispatchQueue(label: "SoriDAW.TakeWriter", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var takes: [AudioTake] = []

    func start(_ takes: [AudioTake]) {
        stopTimer()
        queue.sync { self.takes = takes }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.interval, repeating: Self.interval)
        timer.setEventHandler { [weak self] in self?.takes.forEach { $0.drain() } }
        timer.resume()
        self.timer = timer
    }

    /// Stops draining and closes every take (main thread; waits for the queue).
    func finish() -> [(take: AudioTake, frames: Int64, failures: Int)] {
        stopTimer()
        return queue.sync {
            let results = takes.map { take -> (take: AudioTake, frames: Int64, failures: Int) in
                let result = take.finish()
                return (take, result.frames, result.failures)
            }
            takes = []
            return results
        }
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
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
