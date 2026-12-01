import XCTest
@testable import DAWCore

final class AudioFileInfoTests: XCTestCase {
    private func duration(_ data: Data) -> Double? {
        AudioFileInfo.duration(header: [UInt8](data), fileSize: data.count)
    }

    func testWAV() {
        XCTAssertEqual(duration(Fixture.wav(frames: 48_000)) ?? 0, 1.0, accuracy: 1e-9)
        XCTAssertEqual(duration(Fixture.wav(frames: 22_050, rate: 44_100, channels: 1)) ?? 0, 0.5, accuracy: 1e-9)
    }

    func testWAVSkipsUnknownOddSizedChunkAndHandlesTruncation() {
        var d = Data("RIFF".utf8) + Fixture.le32(0) + Data("WAVE".utf8)
        d += Data("junk".utf8) + Fixture.le32(3) + Data([0, 0, 0, 0]) // 3 bytes + pad
        let wav = Fixture.wav(frames: 4800)
        d += wav[12...] // fmt + data chunks
        XCTAssertEqual(duration(d) ?? 0, 0.1, accuracy: 1e-9)
        // Data chunk claims more than the file holds → uses what is present.
        let truncated = Data(wav.prefix(wav.count - 4 * 2400))
        XCTAssertEqual(duration(truncated) ?? 0, 0.05, accuracy: 1e-9)
    }

    func testWAVWithoutFmtOrData() {
        let noFmt = Data("RIFF".utf8) + Fixture.le32(0) + Data("WAVE".utf8) + Data("data".utf8) + Fixture.le32(4) + Data(count: 4)
        XCTAssertNil(duration(noFmt))
        let noData = Data("RIFF".utf8) + Fixture.le32(0) + Data("WAVE".utf8)
        XCTAssertNil(duration(noData))
    }

    func testAIFF() {
        // 44100 Hz as 80-bit extended: 0x400E AC44 0000 0000 0000
        let rate: [UInt8] = [0x40, 0x0E, 0xAC, 0x44, 0, 0, 0, 0, 0, 0]
        var comm = Fixture.be16(2) + Fixture.be32(88_200) + Fixture.be16(16)
        comm += Data(rate)
        let d = Data("FORM".utf8) + Fixture.be32(0) + Data("AIFF".utf8) + Data("COMM".utf8) + Fixture.be32(18) + comm
        XCTAssertEqual(duration(d) ?? 0, 2.0, accuracy: 1e-9)
        let noComm = Data("FORM".utf8) + Fixture.be32(0) + Data("AIFC".utf8)
        XCTAssertNil(duration(noComm))
    }

    func testExtended80() {
        XCTAssertEqual(AudioFileInfo.extended80([0x40, 0x0E, 0xBB, 0x80, 0, 0, 0, 0, 0, 0]), 48_000)
        XCTAssertEqual(AudioFileInfo.extended80([0xC0, 0x0E, 0xBB, 0x80, 0, 0, 0, 0, 0, 0]), -48_000)
        XCTAssertEqual(AudioFileInfo.extended80(Array(repeating: 0, count: 10)), 0)
        XCTAssertEqual(AudioFileInfo.extended80([1, 2]), 0)
    }

    private func caf(dataSize: Int64, payload: Int, bytesPerPacket: Int = 4) -> Data {
        var d = Data("caff".utf8) + Fixture.be16(1) + Fixture.be16(0)
        d += Data("desc".utf8) + Fixture.be64(32)
        d += Fixture.be64(Double(48_000).bitPattern) + Data("lpcm".utf8) + Fixture.be32(0)
        d += Fixture.be32(bytesPerPacket) + Fixture.be32(1) + Fixture.be32(2) + Fixture.be32(16)
        d += Data("data".utf8) + Fixture.be64(UInt64(bitPattern: dataSize))
        d += Fixture.be32(0) + Data(count: payload)
        return d
    }

    func testCAF() {
        XCTAssertEqual(duration(caf(dataSize: 4 + 192_000, payload: 192_000)) ?? 0, 1.0, accuracy: 1e-9)
        XCTAssertEqual(duration(caf(dataSize: -1, payload: 96_000)) ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertNil(duration(caf(dataSize: -1, payload: 100, bytesPerPacket: 0)), "variable packets unsupported")
        XCTAssertNil(duration(caf(dataSize: 4, payload: 0)))
    }

    func testHostileCAFDoesNotTrap() {
        // Chunk with an enormous size before the data chunk.
        var d = Data("caff".utf8) + Fixture.be16(1) + Fixture.be16(0)
        d += Data("free".utf8) + Fixture.be64(UInt64(Int64.max)) + Data(count: 16)
        XCTAssertNil(duration(d))
        // Huge frames-per-packet must not overflow.
        var big = Data("caff".utf8) + Fixture.be16(1) + Fixture.be16(0)
        big += Data("desc".utf8) + Fixture.be64(32)
        big += Fixture.be64(Double(48_000).bitPattern) + Data("lpcm".utf8) + Fixture.be32(0)
        big += Fixture.be32(1) + Fixture.be32(0xFFFF_FFFF) + Fixture.be32(2) + Fixture.be32(16)
        big += Data("data".utf8) + Fixture.be64(UInt64(bitPattern: -1)) + Fixture.be32(0) + Data(count: 1 << 16)
        XCTAssertNotNil(duration(big))
    }

    func testUnknownAndTinyInputs() {
        XCTAssertNil(duration(Data("OggS".utf8) + Data(count: 20)))
        XCTAssertNil(duration(Data([1, 2, 3])))
        XCTAssertNil(AudioFileInfo.duration(of: URL(fileURLWithPath: "/nonexistent/\(UUID()).wav")))
    }

    func testReadsFromDisk() throws {
        let dir = try Fixture.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("x.wav")
        try Fixture.wav(frames: 24_000).write(to: url)
        XCTAssertEqual(AudioFileInfo.duration(of: url) ?? 0, 0.5, accuracy: 1e-9)
        let tiny = dir.appendingPathComponent("tiny.wav")
        try Data([0, 1]).write(to: tiny)
        XCTAssertNil(AudioFileInfo.duration(of: tiny))
    }
}
