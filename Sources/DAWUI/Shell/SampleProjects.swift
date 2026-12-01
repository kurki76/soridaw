import DAWCore
import Foundation

/// Example projects for previews and manual performance checks.
public enum SampleProjects {
    /// A short song: drums, bass, keys, two audio tracks.
    public static func demo() -> Project {
        var p = Project(name: "작업대 데모", tempoBPM: 104)
        let bar = MusicalGrid.barTicks(p.timeSignature)

        var keys = Track(name: "건반", kind: .instrument, colorIndex: 0)
        keys.regions = [
            midiRegion("코드 A", start: 0, bars: 4, bar: bar, pattern: chordPattern),
            midiRegion("코드 B", start: bar * 4, bars: 4, bar: bar, pattern: chordPattern),
        ]
        var bass = Track(name: "베이스", kind: .instrument, colorIndex: 2)
        bass.regions = [midiRegion("베이스 라인", start: 0, bars: 8, bar: bar, pattern: bassPattern)]
        var lead = Track(name: "리드", kind: .instrument, colorIndex: 3)
        lead.regions = [midiRegion("멜로디", start: bar * 2, bars: 6, bar: bar, pattern: melodyPattern)]
        var vocal = Track(name: "보컬", kind: .audio, colorIndex: 1)
        vocal.regions = [
            Region(name: "보컬 테이크 1", start: bar, length: bar * 3, content: .audio(file: "vocal1.wav", offsetSeconds: 0)),
            Region(name: "보컬 테이크 2", start: bar * 5, length: bar * 3, content: .audio(file: "vocal2.wav", offsetSeconds: 0), isMuted: true),
        ]
        vocal.isRecordArmed = true
        var guitar = Track(name: "기타", kind: .audio, colorIndex: 5)
        var rhythm = Region(name: "리듬 기타", start: 0, length: bar * 8, content: .audio(file: "gtr.wav", offsetSeconds: 0))
        rhythm.fadeInSeconds = 1.2
        rhythm.fadeOutSeconds = 2.4
        guitar.regions = [rhythm]
        guitar.volume = 0.7
        vocal.regions[0].fadeInSeconds = 0.4

        p.tracks = [keys, bass, lead, vocal, guitar]
        p.markers = [Marker(name: "인트로", tick: 0), Marker(name: "벌스", tick: bar * 2), Marker(name: "후렴", tick: bar * 6)]
        p.countInBars = 1
        return p
    }

    /// Large project for scroll/zoom performance checks (defaults: 64 tracks, 2,000 regions).
    public static func stress(trackCount: Int = 64, regionCount: Int = 2_000) -> Project {
        var p = Project(name: "스트레스 테스트", tempoBPM: 128)
        let bar = MusicalGrid.barTicks(p.timeSignature)
        let perTrack = max(1, regionCount / max(1, trackCount))
        p.tracks = (0..<trackCount).map { ti in
            let kind: TrackKind = ti % 3 == 0 ? .audio : .instrument
            var t = Track(name: "트랙 \(ti + 1)", kind: kind, colorIndex: ti)
            t.regions = (0..<perTrack).map { ri in
                let start = Tick(ri) * bar * 2 + Tick(ti % 4) * bar / 4
                let bars = Tick(1 + (ri + ti) % 2)
                if kind == .audio {
                    return Region(name: "오디오 \(ri + 1)", start: start, length: bar * bars,
                                  content: .audio(file: "take\(ri).wav", offsetSeconds: 0))
                }
                return midiRegion("패턴 \(ri + 1)", start: start, bars: Int(bars), bar: bar, pattern: ri % 2 == 0 ? chordPattern : bassPattern)
            }
            return t
        }
        return p
    }

    // MARK: Patterns (pitch, beat offset in 16ths, length in 16ths) per bar

    private typealias Pattern = [(UInt8, Int, Int)]
    private static let chordPattern: Pattern = [(60, 0, 8), (64, 0, 8), (67, 0, 8), (62, 8, 8), (65, 8, 8), (69, 8, 8)]
    private static let bassPattern: Pattern = [(36, 0, 3), (36, 4, 2), (43, 6, 2), (36, 8, 3), (41, 12, 4)]
    private static let melodyPattern: Pattern = [(72, 0, 2), (74, 2, 2), (76, 4, 4), (79, 8, 2), (77, 10, 2), (76, 12, 4)]

    private static func midiRegion(_ name: String, start: Tick, bars: Int, bar: Tick, pattern: Pattern) -> Region {
        let sixteenth = ticksPerQuarter / 4
        let notes = (0..<bars).flatMap { b in
            pattern.map { pitch, at, len in
                MIDINote(pitch: pitch, velocity: 96, start: Tick(b) * bar + Tick(at) * sixteenth, length: Tick(len) * sixteenth)
            }
        }
        return Region(name: name, start: start, length: bar * Tick(bars), content: .midi(notes: notes))
    }
}
