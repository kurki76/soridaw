import AppKit
import SwiftUI

/// Eight low-saturation track colours (docs/DESIGN.md). Light variants are darker for contrast
/// on the pale background. Regions use the track colour at 20 % fill with a solid border.
public enum TrackPalette {
    public static let count = 8

    /// (dark, light) as 0xRRGGBB.
    static let entries: [(dark: UInt32, light: UInt32, name: String)] = [
        (0x6B8FB8, 0x4A6F99, "청회색"),
        (0x7FA88A, 0x5C8768, "세이지"),
        (0xC08A6A, 0xA06A4A, "점토"),
        (0xA07FA8, 0x805E88, "연보라"),
        (0xB8A15E, 0x94803C, "황토"),
        (0x5FA3A0, 0x3F8380, "청록"),
        (0xB87A86, 0x98596A, "장미"),
        (0x8A93A6, 0x69728A, "강철"),
    ]

    /// Wraps any integer (including negatives) into the palette.
    public static func normalizedIndex(_ index: Int) -> Int {
        ((index % count) + count) % count
    }

    public static func color(_ index: Int, scheme: ColorScheme) -> Color {
        let e = entries[normalizedIndex(index)]
        return Color(rgb: scheme == .dark ? e.dark : e.light)
    }

    /// Appearance-adaptive variant for ordinary views.
    public static func color(_ index: Int) -> Color {
        let e = entries[normalizedIndex(index)]
        return Color(nsColor: .adaptive(dark: e.dark, light: e.light))
    }

    /// Human-readable colour name (for accessibility and colour pickers).
    public static func name(_ index: Int) -> String { entries[normalizedIndex(index)].name }

    /// Fill opacity for regions, per docs/DESIGN.md.
    public static let regionFillOpacity: Double = 0.2
}
