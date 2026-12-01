import AVFoundation
import DAWCore

/// A region's audio placed on the timeline (samples), ready to be sliced and scheduled.
struct ScheduledClip {
    var timelineStart: Int64
    var timelineEnd: Int64
    var fileOffset: Int64
    var buffer: AVAudioPCMBuffer
}

/// A piece of a clip to play at a given elapsed time.
struct ClipSegment: Equatable {
    var clipIndex: Int
    var elapsedStart: Int64
    var bufferFrame: Int64
    var frameCount: Int64
}

/// Plans which parts of which clips play when, across cycle passes. Pure and allocation-light.
///
/// Pass 0 runs from the start position to the cycle end (or forever). Pass k >= 1 replays
/// the cycle range. Segments come out in chronological order, which `AVAudioPlayerNode` requires.
struct SegmentPlanner {
    /// Longest segment emitted, so scheduling work and copies stay bounded by the horizon.
    static let defaultMaximumSegmentFrames: Int64 = 48_000
    /// Upper bound on segments per call (protects against pathologically short cycles).
    static let maximumSegmentsPerCall = 512

    let clips: [ScheduledClip]
    let plan: TransportPlan
    /// Elapsed time corresponding to player time 0; earlier material is skipped.
    let startElapsed: Int64
    let maximumSegmentFrames: Int64
    private(set) var pass = 0
    private(set) var clipIndex = 0
    private(set) var isFinished = false
    /// Timeline position to resume from inside the current clip after a split.
    private var resumeTimeline: Int64?

    init(clips: [ScheduledClip], plan: TransportPlan, startElapsed: Int64,
         maximumSegmentFrames: Int64 = SegmentPlanner.defaultMaximumSegmentFrames) {
        self.clips = clips
        self.plan = plan
        self.startElapsed = startElapsed
        self.maximumSegmentFrames = max(1, maximumSegmentFrames)
    }

    private func passRange(_ pass: Int) -> (start: Int64, end: Int64, base: Int64) {
        if pass == 0 {
            return (plan.startPosition, plan.isCycleActive ? plan.cycleEnd : .max, 0)
        }
        let base = (plan.cycleEnd - plan.startPosition) + Int64(pass - 1) * plan.cycleLength
        return (plan.cycleStart, plan.cycleEnd, base)
    }

    /// Returns segments whose start lies before `horizon` (elapsed samples).
    mutating func segments(before horizon: Int64) -> [ClipSegment] {
        var result: [ClipSegment] = []
        while !isFinished, result.count < Self.maximumSegmentsPerCall {
            let range = passRange(pass)
            if range.base >= horizon { break }
            if clipIndex >= clips.count {
                advancePass()
                continue
            }
            let index = clipIndex
            let clip = clips[index]
            let segmentStart = max(clip.timelineStart, range.start, resumeTimeline ?? .min)
            let clipEnd = min(clip.timelineEnd, range.end)
            let segmentEnd = min(clipEnd, segmentStart + maximumSegmentFrames)
            if segmentEnd <= segmentStart {
                nextClip()
                continue
            }
            var elapsedStart = range.base + (segmentStart - range.start)
            if elapsedStart >= horizon { break }
            if segmentEnd < clipEnd { resumeTimeline = segmentEnd } else { nextClip() }
            var frame = clip.fileOffset + (segmentStart - clip.timelineStart)
            var count = segmentEnd - segmentStart
            if elapsedStart < startElapsed {
                let skip = startElapsed - elapsedStart
                elapsedStart += skip; frame += skip; count -= skip
            }
            count = min(count, Int64(clip.buffer.frameLength) - frame)
            guard count > 0, frame >= 0 else { continue }
            result.append(ClipSegment(clipIndex: index, elapsedStart: elapsedStart, bufferFrame: frame, frameCount: count))
        }
        return result
    }

    private mutating func nextClip() {
        clipIndex += 1
        resumeTimeline = nil
    }

    private mutating func advancePass() {
        clipIndex = 0
        resumeTimeline = nil
        if plan.isCycleActive { pass += 1 } else { isFinished = true }
    }

    /// Builds clips for a track: non-muted audio regions, sorted, with overlaps clipped
    /// so the later-starting region wins.
    static func clips(for track: Track, tempo: TempoMap, bundleURL: URL?, cache: AudioFileCache,
                      onError: (EngineError) -> Void) -> [ScheduledClip] {
        var clips: [ScheduledClip] = []
        for region in track.regions where !region.isMuted && region.length > 0 {
            guard case let .audio(file, offsetSeconds) = region.content else { continue }
            do {
                let buffer = try cache.buffer(for: AudioFileCache.resolve(file: file, bundleURL: bundleURL))
                clips.append(ScheduledClip(
                    timelineStart: tempo.samples(at: region.start),
                    timelineEnd: tempo.samples(at: region.start + region.length),
                    fileOffset: Int64((max(offsetSeconds, 0) * tempo.sampleRate).rounded()),
                    buffer: buffer))
            } catch let error as EngineError {
                onError(error)
            } catch {
                onError(.audioFileUnreadable(file))
            }
        }
        clips.sort { $0.timelineStart < $1.timelineStart }
        for index in clips.indices.dropLast() {
            clips[index].timelineEnd = min(clips[index].timelineEnd, clips[index + 1].timelineStart)
        }
        return clips
    }
}

/// Drives one audio track's `AVAudioPlayerNode` from a `SegmentPlanner`. Main thread.
final class AudioRegionScheduler {
    let player = AVAudioPlayerNode()
    private(set) var clips: [ScheduledClip] = []
    private var planner: SegmentPlanner?
    private var playerStartElapsed: Int64 = 0

    func setClips(_ clips: [ScheduledClip]) { self.clips = clips }

    /// Stops the player and starts it again at `engineTime` (>= plan.anchor),
    /// scheduling material up to `horizon` elapsed samples.
    func start(plan: TransportPlan, atEngineTime engineTime: Int64, horizon: Int64) {
        player.stop()
        guard plan.isPlaying else {
            planner = nil
            return
        }
        let playTime = max(engineTime, plan.anchor)
        playerStartElapsed = playTime - plan.anchor
        planner = SegmentPlanner(clips: clips, plan: plan, startElapsed: playerStartElapsed)
        refill(horizon: horizon)
        guard player.engine?.isRunning == true else { return }
        player.play(at: AVAudioTime(sampleTime: AVAudioFramePosition(playTime), atRate: player.outputFormat(forBus: 0).sampleRate))
    }

    func stop() {
        player.stop()
        planner = nil
    }

    /// Schedules further segments whose start is before `horizon` (elapsed samples).
    func refill(horizon: Int64) {
        guard var planner else { return }
        let sampleRate = player.outputFormat(forBus: 0).sampleRate
        for segment in planner.segments(before: horizon) {
            let clip = planner.clips[segment.clipIndex]
            guard let slice = Self.slice(clip.buffer, from: segment.bufferFrame, count: segment.frameCount) else { continue }
            let playerTime = segment.elapsedStart - playerStartElapsed
            player.scheduleBuffer(slice, at: AVAudioTime(sampleTime: AVAudioFramePosition(playerTime), atRate: sampleRate))
        }
        self.planner = planner
    }

    static func slice(_ buffer: AVAudioPCMBuffer, from frame: Int64, count: Int64) -> AVAudioPCMBuffer? {
        guard count > 0, let slice = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(count)),
              let source = buffer.floatChannelData, let destination = slice.floatChannelData else { return nil }
        slice.frameLength = AVAudioFrameCount(count)
        for channel in 0..<Int(buffer.format.channelCount) {
            destination[channel].update(from: source[channel] + Int(frame), count: Int(count))
        }
        return slice
    }
}
