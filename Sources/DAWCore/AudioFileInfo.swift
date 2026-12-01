import Foundation

/// Reads the duration of uncompressed audio files from their headers, without AVFoundation.
/// Supports RIFF/RF64-less WAV (PCM and float, incl. WAVE_FORMAT_EXTENSIBLE), AIFF/AIFC and CAF
/// with constant bytes-per-packet (PCM). Compressed formats return nil.
public enum AudioFileInfo {
    public static func duration(of url: URL) -> Double? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // Headers are small; 1 MB covers any sane chunk layout before the data chunk header.
        guard let data = try? handle.read(upToCount: 1 << 20), data.count >= 12 else { return nil }
        let fileSize = (try? handle.seekToEnd()).map(Int.init) ?? data.count
        return duration(header: [UInt8](data), fileSize: fileSize)
    }

    /// `header` is the start of the file; `fileSize` lets a truncated read still size the data chunk.
    static func duration(header b: [UInt8], fileSize: Int) -> Double? {
        guard b.count >= 12 else { return nil }
        switch fourCC(b, 0) {
        case "RIFF" where fourCC(b, 8) == "WAVE": return wavDuration(b, fileSize: fileSize)
        case "FORM" where ["AIFF", "AIFC"].contains(fourCC(b, 8)): return aiffDuration(b)
        case "caff": return cafDuration(b, fileSize: fileSize)
        default: return nil
        }
    }

    // MARK: WAV (little-endian chunks)

    private static func wavDuration(_ b: [UInt8], fileSize: Int) -> Double? {
        var offset = 12
        var byteRate: Int?
        while offset + 8 <= b.count {
            let id = fourCC(b, offset)
            let size = Int(le32(b, offset + 4))
            let body = offset + 8
            if id == "fmt ", body + 12 <= b.count {
                byteRate = Int(le32(b, body + 8))
            } else if id == "data" {
                guard let rate = byteRate, rate > 0 else { return nil }
                let available = min(size, fileSize - body)
                return available > 0 ? Double(available) / Double(rate) : nil
            }
            offset = body + size + (size & 1)
        }
        return nil
    }

    // MARK: AIFF (big-endian chunks, 80-bit extended sample rate)

    private static func aiffDuration(_ b: [UInt8]) -> Double? {
        var offset = 12
        while offset + 8 <= b.count {
            let id = fourCC(b, offset)
            let size = Int(be32(b, offset + 4))
            let body = offset + 8
            if id == "COMM", body + 18 <= b.count {
                let frames = Double(be32(b, body + 2))
                let rate = extended80(Array(b[(body + 8)..<(body + 18)]))
                return rate > 0 && frames > 0 ? frames / rate : nil
            }
            offset = body + size + (size & 1)
        }
        return nil
    }

    /// IEEE 754 80-bit extended → Double.
    static func extended80(_ e: [UInt8]) -> Double {
        guard e.count == 10 else { return 0 }
        let sign: Double = (e[0] & 0x80) != 0 ? -1 : 1
        let exponent = Int(UInt16(e[0] & 0x7F) << 8 | UInt16(e[1]))
        var mantissa: UInt64 = 0
        for i in 2..<10 { mantissa = mantissa << 8 | UInt64(e[i]) }
        if exponent == 0 && mantissa == 0 { return 0 }
        return sign * Double(mantissa) * pow(2, Double(exponent - 16383 - 63))
    }

    // MARK: CAF (big-endian, 64-bit chunk sizes)

    private static func cafDuration(_ b: [UInt8], fileSize: Int) -> Double? {
        var offset = 8
        var sampleRate: Double?, bytesPerPacket = 0, framesPerPacket = 0
        while offset + 12 <= b.count {
            let id = fourCC(b, offset)
            let rawSize = Int64(bitPattern: be64(b, offset + 4))
            let body = offset + 12
            if id == "desc", body + 32 <= b.count {
                sampleRate = Double(bitPattern: be64(b, body))
                bytesPerPacket = Int(be32(b, body + 16))
                framesPerPacket = Int(be32(b, body + 20))
            } else if id == "data" {
                guard let rate = sampleRate, rate > 0, bytesPerPacket > 0, framesPerPacket > 0 else { return nil }
                // Size -1 means "to end of file". The first 4 bytes are the edit count.
                let dataBytes = (rawSize < 0 ? fileSize - body : min(Int(rawSize), fileSize - body)) - 4
                guard dataBytes > 0 else { return nil }
                // Double math: hostile packet sizes must not overflow Int.
                return Double(dataBytes / bytesPerPacket) * Double(framesPerPacket) / rate
            }
            // A chunk running past what we read cannot be followed (and must not overflow).
            guard rawSize >= 0, rawSize <= Int64(b.count - body) else { return nil }
            offset = body + Int(rawSize)
        }
        return nil
    }

    // MARK: Byte helpers

    private static func fourCC(_ b: [UInt8], _ o: Int) -> String {
        guard o + 4 <= b.count else { return "" }
        return String(decoding: b[o..<(o + 4)], as: UTF8.self)
    }
    private static func le32(_ b: [UInt8], _ o: Int) -> UInt32 {
        guard o + 4 <= b.count else { return 0 }
        return (0..<4).reduce(0) { $0 | UInt32(b[o + $1]) << (8 * $1) }
    }
    private static func be32(_ b: [UInt8], _ o: Int) -> UInt32 {
        guard o + 4 <= b.count else { return 0 }
        return (0..<4).reduce(0) { $0 << 8 | UInt32(b[o + $1]) }
    }
    private static func be64(_ b: [UInt8], _ o: Int) -> UInt64 {
        guard o + 8 <= b.count else { return 0 }
        return (0..<8).reduce(0) { $0 << 8 | UInt64(b[o + $1]) }
    }
}
