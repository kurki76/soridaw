import AppKit
import SwiftUI

// SoriDAW colour tokens (docs/DESIGN.md). Dark is the default look; light is a matched variant.
// Use `SoriColor.<token>` in ordinary views (adapts to appearance automatically) and
// `ThemePalette(scheme)` inside `Canvas`, where colours should be resolved explicitly.

public enum ColorToken: CaseIterable, Sendable {
    case background, panel, divider, text, secondaryText
    case accent, record, positive
    case laneAlternate, gridBar, gridBeat, gridSub, selectionFill
    /// v3: take rows and automation lanes under a track; punch range.
    case subRowFill, automation, punch

    /// (dark, light) as 0xRRGGBB.
    var hex: (dark: UInt32, light: UInt32) {
        switch self {
        case .background: (0x14161A, 0xF3F2EF)
        case .panel: (0x1C1F25, 0xFBFAF8)
        case .divider: (0x2A2E36, 0xDAD7D0)
        case .text: (0xE6E8EC, 0x1C1F25)
        case .secondaryText: (0x8B919C, 0x646A75)
        case .accent: (0xF2A33A, 0xC9780F)
        case .record: (0xE5484D, 0xD2353B)
        case .positive: (0x3DD68C, 0x1C9E5F)
        case .laneAlternate: (0x181A1F, 0xEDECE8)
        case .gridBar: (0x343943, 0xC9C5BD)
        case .gridBeat: (0x242830, 0xE0DDD7)
        case .gridSub: (0x1E2127, 0xE8E6E1)
        case .selectionFill: (0xF2A33A, 0xC9780F)
        case .subRowFill: (0x111317, 0xE7E5E0)
        case .automation: (0x5CC8E0, 0x1F86A0)
        case .punch: (0xE5484D, 0xD2353B)
        }
    }
}

extension Color {
    init(rgb: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((rgb >> 16) & 0xFF) / 255,
                  green: Double((rgb >> 8) & 0xFF) / 255,
                  blue: Double(rgb & 0xFF) / 255,
                  opacity: opacity)
    }
}

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
                  green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255,
                  alpha: 1)
    }

    /// A colour that follows the effective appearance (dark/light).
    static func adaptive(dark: UInt32, light: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(rgb: isDark ? dark : light)
        }
    }
}

/// Appearance-adaptive colours for regular SwiftUI views.
public enum SoriColor {
    public static func token(_ token: ColorToken) -> Color {
        let hex = token.hex
        return Color(nsColor: .adaptive(dark: hex.dark, light: hex.light))
    }

    public static let background = token(.background)
    public static let panel = token(.panel)
    public static let divider = token(.divider)
    public static let text = token(.text)
    public static let secondaryText = token(.secondaryText)
    public static let accent = token(.accent)
    public static let record = token(.record)
    public static let positive = token(.positive)
}

/// Colours resolved for one colour scheme; used by `Canvas` drawing code.
public struct ThemePalette: Sendable {
    public let scheme: ColorScheme

    public init(_ scheme: ColorScheme) { self.scheme = scheme }

    public func color(_ token: ColorToken, opacity: Double = 1) -> Color {
        let hex = token.hex
        return Color(rgb: scheme == .dark ? hex.dark : hex.light, opacity: opacity)
    }

    public var background: Color { color(.background) }
    public var panel: Color { color(.panel) }
    public var divider: Color { color(.divider) }
    public var text: Color { color(.text) }
    public var secondaryText: Color { color(.secondaryText) }
    public var accent: Color { color(.accent) }
    public var record: Color { color(.record) }
    public var positive: Color { color(.positive) }
}
