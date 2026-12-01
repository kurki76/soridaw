import Foundation

/// Millisecond text for audio region fades (the store keeps seconds).
enum FadeText {
    private static let millisecondsPerSecond = 1000.0

    /// Seconds → whole milliseconds for display ("0", "250").
    static func milliseconds(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0" }
        return String(Int((seconds * millisecondsPerSecond).rounded()))
    }

    /// "250", "250 ms", "12.5" → seconds. nil for empty, non-numeric, negative or non-finite text.
    static func parseSeconds(_ text: String) -> Double? {
        var trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        if trimmed.hasSuffix("ms") { trimmed = String(trimmed.dropLast(2)).trimmingCharacters(in: .whitespaces) }
        guard let ms = Double(trimmed), ms.isFinite, ms >= 0 else {
            return nil
        }
        return ms / millisecondsPerSecond
    }

    /// Length available for both fades together, as display text ("인 + 아웃 최대 2000 ms").
    static func limitHint(regionSeconds: Double) -> String {
        "인 + 아웃 최대 \(milliseconds(regionSeconds)) ms"
    }

    enum Edge { case fadeIn, fadeOut }

    /// Fades to send when one field is edited: the other fade stays as it is and the edited one
    /// is limited to the room left in the region (the store would otherwise scale both down).
    static func fades(setting edge: Edge, to seconds: Double, fadeIn: Double, fadeOut: Double,
                      regionSeconds: Double) -> (fadeIn: Double, fadeOut: Double) {
        let other = edge == .fadeIn ? fadeOut : fadeIn
        let room = max(regionSeconds - other, 0)
        let value = min(max(seconds, 0), room)
        return edge == .fadeIn ? (value, fadeOut) : (fadeIn, value)
    }
}
