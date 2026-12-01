import SwiftUI

/// Spacing scale. Use these instead of ad-hoc numbers.
public enum SoriSpacing {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 6
    public static let m: CGFloat = 8
    public static let l: CGFloat = 12
    public static let xl: CGFloat = 16
    public static let xxl: CGFloat = 24
}

public enum SoriRadius {
    public static let small: CGFloat = 3
    public static let medium: CGFloat = 5
    public static let large: CGFloat = 8
}

/// Type scale (11/12/13/15, system font). Numbers use `monospacedDigit`.
public enum SoriFont {
    public static let caption = Font.system(size: 11)
    public static let body = Font.system(size: 12)
    public static let label = Font.system(size: 13)
    public static let title = Font.system(size: 15, weight: .semibold)

    public static let captionNumber = Font.system(size: 11).monospacedDigit()
    public static let bodyNumber = Font.system(size: 12).monospacedDigit()
    public static let labelNumber = Font.system(size: 13, weight: .medium).monospacedDigit()
    public static let titleNumber = Font.system(size: 15, weight: .medium).monospacedDigit()
}

/// Fixed layout sizes shared by the shell and arrange views.
public enum SoriLayout {
    public static let transportHeight: CGFloat = 46
    public static let rulerHeight: CGFloat = 30
    /// Marker lane under the ruler.
    public static let markerLaneHeight: CGFloat = 18
    public static let trackHeaderWidth: CGFloat = 232
    public static let inspectorWidth: CGFloat = 280
    public static let dockDefaultHeight: CGFloat = 260
    public static let dockMinHeight: CGFloat = 120
    public static let dockMaxHeight: CGFloat = 640
    public static let dockTabBarHeight: CGFloat = 26
    public static let scrollerThickness: CGFloat = 8
    public static let regionHeaderHeight: CGFloat = 15
    public static let regionEdgeHitWidth: CGFloat = 6
    /// Tempo & meter lane above the ruler.
    public static let tempoLaneHeight: CGFloat = 34
    /// One take row under an expanded region.
    public static let takeRowHeight: CGFloat = 26
    /// One automation lane under a track.
    public static let automationLaneHeight: CGFloat = 52
    /// Title bar of the bus & master automation section under the tracks.
    public static let busSectionHeaderHeight: CGFloat = 22
    /// Lanes the bus & master section shows before it scrolls.
    public static let busSectionMaxVisibleLanes = 3
}

public extension View {
    /// Standard flat panel surface: panel colour, no gloss or shadow (docs/DESIGN.md).
    func soriPanel() -> some View { background(SoriColor.panel) }

    /// 1 pt divider-coloured hairline on the given edge.
    func soriHairline(_ edge: Edge) -> some View {
        overlay(alignment: edge.alignment) {
            Rectangle().fill(SoriColor.divider)
                .frame(width: edge.isHorizontal ? 1 : nil, height: edge.isHorizontal ? nil : 1)
        }
    }
}

private extension Edge {
    var isHorizontal: Bool { self == .leading || self == .trailing }
    var alignment: Alignment {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        }
    }
}
