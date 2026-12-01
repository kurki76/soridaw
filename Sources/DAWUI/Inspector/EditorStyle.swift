import SwiftUI

// TODO(theme): replace with arrange-ui `Theme/` tokens once merged. Values mirror docs/DESIGN.md.
enum EditorStyle {
    static let background = Color(hex: 0x14161A)
    static let panel = Color(hex: 0x1C1F25)
    static let divider = Color(hex: 0x2A2E36)
    static let text = Color(hex: 0xE6E8EC)
    static let secondaryText = Color(hex: 0x8B919C)
    static let accent = Color(hex: 0xF2A33A)
    static let record = Color(hex: 0xE5484D)
    static let positive = Color(hex: 0x3DD68C)

    /// Muted track palette (8). TODO(theme): use `Theme/TrackPalette.swift`.
    static let trackPalette: [Color] = [
        Color(hex: 0x6E9BD1), Color(hex: 0x7FB58F), Color(hex: 0xC9A66B), Color(hex: 0xC27C7C),
        Color(hex: 0x9C89C9), Color(hex: 0x6FB3B8), Color(hex: 0xB98AA9), Color(hex: 0x9AA36F),
    ]

    static func trackColor(_ index: Int) -> Color {
        trackPalette[((index % trackPalette.count) + trackPalette.count) % trackPalette.count]
    }

    // Type sizes from DESIGN.md: 11 / 12 / 13 / 15.
    static let captionFont = Font.system(size: 11)
    static let smallFont = Font.system(size: 12)
    static let bodyFont = Font.system(size: 13)
    static let titleFont = Font.system(size: 15, weight: .semibold)
    static let numberFont = Font.system(size: 11).monospacedDigit()

    static let spacing: CGFloat = 8
    static let tightSpacing: CGFloat = 4
    static let cornerRadius: CGFloat = 4
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}
