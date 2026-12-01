import AVFoundation
import DAWCore

/// Turns one audio region into scheduled clips: its content, or — when it has comp segments —
/// one clip per segment from that segment's take, with short crossfades where two takes meet.
///
/// A crossfade is a small premixed clip centred on the boundary (equal-power), so the player
/// still plays non-overlapping buffers back to back. Segment edges next to silence get a short
/// linear declick fade. Main thread.
enum CompPlanner {
    /// Total crossfade length at a boundary between two takes.
    static let crossfadeSeconds = 0.005

    static func clips(for region: Region, tempo: TempoMap,
                      buffer: (String) throws -> AVAudioPCMBuffer) throws -> [ScheduledClip] {
        let start = tempo.samples(at: region.start)
        let end = tempo.samples(at: region.start + region.length)
        let length = Double(end - start)
        let fadeIn = Int64(min(SegmentPlanner.frames(region.fadeInSeconds, tempo), length))
        let fadeOut = Int64(min(SegmentPlanner.frames(region.fadeOutSeconds, tempo), length))

        guard !region.compSegments.isEmpty else {
            guard case let .audio(file, offsetSeconds) = region.content else { return [] }
            return [ScheduledClip(timelineStart: start, timelineEnd: end, fileOffset: frames(offsetSeconds, tempo),
                                  buffer: try buffer(file), fadeInFrames: fadeIn, fadeOutFrames: fadeOut, regionEnd: end)]
        }

        // Resolve segments: region-relative ticks → timeline samples, with their take's audio.
        struct Piece {
            var takeID: UUID
            var start: Int64
            var end: Int64
            var buffer: AVAudioPCMBuffer
            /// File frame at the region start (frames advance 1:1 with the timeline).
            var originFrame: Int64
            func frame(at timeline: Int64, regionStart: Int64) -> Int64 { originFrame + (timeline - regionStart) }
        }
        var pieces: [Piece] = []
        for segment in region.compSegments.sorted(by: { $0.start < $1.start }) {
            let from = max(0, segment.start), to = min(region.length, segment.start + segment.length)
            guard to > from, let take = region.takes.first(where: { $0.id == segment.takeID }),
                  case let .audio(file, offsetSeconds) = take.content else { continue }
            var piece = Piece(takeID: take.id, start: tempo.samples(at: region.start + from),
                              end: tempo.samples(at: region.start + to), buffer: try buffer(file),
                              originFrame: frames(offsetSeconds, tempo))
            if let previous = pieces.last, piece.start < previous.end { piece.start = previous.end } // overlapping input
            if piece.end > piece.start { pieces.append(piece) }
        }

        let half = Int64((crossfadeSeconds * tempo.sampleRate / 2).rounded())
        var clips: [ScheduledClip] = []
        for (index, piece) in pieces.enumerated() {
            let previous = index > 0 ? pieces[index - 1] : nil
            let next = index + 1 < pieces.count ? pieces[index + 1] : nil
            let joinsPrevious = previous.map { $0.end == piece.start } ?? false
            let joinsNext = next.map { $0.start == piece.end } ?? false
            // Crossfade half-widths at each side (0 when the same take continues or at silence).
            let left = joinsPrevious && previous?.takeID != piece.takeID
                ? min(half, (piece.end - piece.start) / 2, ((previous?.end ?? 0) - (previous?.start ?? 0)) / 2) : 0
            let right = joinsNext && next?.takeID != piece.takeID
                ? min(half, (piece.end - piece.start) / 2, ((next?.end ?? 0) - (next?.start ?? 0)) / 2) : 0
            let clipStart = piece.start + left, clipEnd = piece.end - right
            if clipEnd > clipStart {
                clips.append(ScheduledClip(
                    timelineStart: clipStart, timelineEnd: clipEnd, fileOffset: piece.frame(at: clipStart, regionStart: start),
                    buffer: piece.buffer, fadeInFrames: fadeIn, fadeOutFrames: fadeOut, regionEnd: end, regionStart: start,
                    edgeInFrames: joinsPrevious || piece.start == start ? 0 : half,
                    edgeOutFrames: joinsNext || piece.end == end ? 0 : half))
            }
            if right > 0, let next, let mixed = crossfade(from: piece, to: next, at: piece.end, half: right, regionStart: start) {
                clips.append(ScheduledClip(timelineStart: piece.end - right, timelineEnd: piece.end + right, fileOffset: 0,
                                           buffer: mixed, fadeInFrames: fadeIn, fadeOutFrames: fadeOut, regionEnd: end,
                                           regionStart: start))
            }
        }
        return clips

        /// Equal-power mix of `a` fading out and `b` fading in over `boundary ± half`.
        func crossfade(from a: Piece, to b: Piece, at boundary: Int64, half: Int64, regionStart: Int64) -> AVAudioPCMBuffer? {
            let count = Int(half * 2)
            guard count > 0, let mixed = AVAudioPCMBuffer(pcmFormat: a.buffer.format, frameCapacity: AVAudioFrameCount(count)),
                  let out = mixed.floatChannelData, let aData = a.buffer.floatChannelData,
                  let bData = b.buffer.floatChannelData else { return nil }
            mixed.frameLength = AVAudioFrameCount(count)
            let channels = Int(min(a.buffer.format.channelCount, b.buffer.format.channelCount))
            for n in 0..<count {
                let timeline = boundary - half + Int64(n)
                let angle = (Double(n) + 0.5) / Double(count) * Double.pi / 2
                let gainA = Float(cos(angle)), gainB = Float(sin(angle))
                let frameA = a.frame(at: timeline, regionStart: regionStart), frameB = b.frame(at: timeline, regionStart: regionStart)
                for channel in 0..<channels {
                    let sampleA = frameA >= 0 && frameA < Int64(a.buffer.frameLength) ? aData[channel][Int(frameA)] : 0
                    let sampleB = frameB >= 0 && frameB < Int64(b.buffer.frameLength) ? bData[channel][Int(frameB)] : 0
                    out[channel][n] = sampleA * gainA + sampleB * gainB
                }
            }
            return mixed
        }
    }

    private static func frames(_ seconds: Double, _ tempo: TempoMap) -> Int64 {
        Int64((max(seconds, 0) * tempo.sampleRate).rounded())
    }
}
