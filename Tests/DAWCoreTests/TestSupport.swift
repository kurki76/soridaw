import Foundation
@testable import DAWCore

@MainActor
enum Fixture {
    /// Store with one audio and one instrument track (overlap policy as requested).
    static func store(policy: OverlapPolicy = .trimUnderlying) -> (store: ProjectStore, audio: UUID, inst: UUID) {
        let s = ProjectStore()
        s.overlapPolicy = policy
        let a = s.addTrack(kind: .audio)
        let i = s.addTrack(kind: .instrument)
        s.undoManager.removeAllActions()
        return (s, a, i)
    }

    static func midi(_ name: String = "M", start: Tick, length: Tick, notes: [MIDINote] = []) -> Region {
        Region(name: name, start: start, length: length, content: .midi(notes: notes))
    }

    static func audio(_ name: String = "A", start: Tick, length: Tick, file: String = "a.wav", offset: Double = 0) -> Region {
        Region(name: name, start: start, length: length, content: .audio(file: file, offsetSeconds: offset))
    }

    static func notes(of store: ProjectStore, _ regionID: UUID) -> [MIDINote] {
        guard case let .midi(n)? = store.region(id: regionID)?.region.content else { return [] }
        return n
    }

    nonisolated static func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DAWCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

}

extension Fixture {
    /// Minimal PCM WAV: 16-bit, `channels`, `rate`, `frames` of silence.
    nonisolated static func wav(frames: Int, rate: Int = 48_000, channels: Int = 2) -> Data {
        let blockAlign = channels * 2, dataSize = frames * blockAlign
        var d = Data("RIFF".utf8)
        d.append(le32(36 + dataSize)); d.append(Data("WAVE".utf8))
        d.append(Data("fmt ".utf8)); d.append(le32(16)); d.append(le16(1)); d.append(le16(channels))
        d.append(le32(rate)); d.append(le32(rate * blockAlign)); d.append(le16(blockAlign)); d.append(le16(16))
        d.append(Data("data".utf8)); d.append(le32(dataSize)); d.append(Data(count: dataSize))
        return d
    }

    nonisolated static func le16(_ v: Int) -> Data { Data([UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)]) }
    nonisolated static func le32(_ v: Int) -> Data { Data((0..<4).map { UInt8(v >> (8 * $0) & 0xFF) }) }
    nonisolated static func be16(_ v: Int) -> Data { Data([UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)]) }
    nonisolated static func be32(_ v: Int) -> Data { Data((0..<4).reversed().map { UInt8(v >> (8 * $0) & 0xFF) }) }
    nonisolated static func be64(_ v: UInt64) -> Data { Data((0..<8).reversed().map { UInt8(v >> (8 * UInt64($0)) & 0xFF) }) }
}
