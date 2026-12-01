import SwiftUI

// Editor-only shades derived from the Theme tokens (docs/DESIGN.md), resolved per colour scheme.
// Base colours, type and spacing come straight from `SoriColor`, `ThemePalette`, `TrackPalette`,
// `SoriFont`, `SoriSpacing` and `SoriRadius`; only surfaces the theme has no token for live here.
extension ThemePalette {
    private var isDark: Bool { scheme == .dark }

    /// Recessed surface: fader/pan track, meter background, idle toggles and effect slots.
    var well: Color { Color.black.opacity(isDark ? 0.3 : 0.07) }
    /// Black-key rows in the note grid.
    var blackKeyRow: Color { Color.black.opacity(isDark ? 0.22 : 0.045) }
    /// Shade over the part of the note grid past the region end.
    var outsideRegion: Color { Color.black.opacity(isDark ? 0.35 : 0.08) }

    var whiteKey: Color { Color(rgb: isDark ? 0xC9CDD4 : 0xFFFFFF) }
    var blackKey: Color { Color(rgb: isDark ? 0x2B2F37 : 0x3A3E46) }
    /// Octave labels sit on white keys, which are pale in both schemes.
    var keyLabel: Color { Color(rgb: 0x1C1F25) }

    var faderThumb: Color { Color(rgb: isDark ? 0x3A3F49 : 0xFFFFFF) }
    /// Background of the selected channel strip (panel nudged towards the accent).
    var selectedStrip: Color { Color(rgb: isDark ? 0x232730 : 0xF4EFE6) }

    func track(_ index: Int) -> Color { TrackPalette.color(index, scheme: scheme) }
}
