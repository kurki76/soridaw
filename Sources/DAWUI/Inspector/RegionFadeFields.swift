import DAWCore
import SwiftUI

/// Fade-in / fade-out fields (ms) for one audio region. Each commit is one undo step
/// ("Region Fades"); the field then shows what the store kept after clamping.
struct RegionFadeFields: View {
    let store: ProjectStore
    let region: Region

    private static let labelWidth: CGFloat = 68

    private var regionSeconds: Double { store.project.seconds(at: region.length) }

    var body: some View {
        VStack(alignment: .leading, spacing: SoriSpacing.s) {
            field("페이드 인", edge: .fadeIn, seconds: region.fadeInSeconds)
            field("페이드 아웃", edge: .fadeOut, seconds: region.fadeOutSeconds)
            Text(FadeText.limitHint(regionSeconds: regionSeconds))
                .font(SoriFont.caption)
                .foregroundStyle(SoriColor.secondaryText.opacity(0.8))
        }
        .padding(.top, SoriSpacing.xs)
    }

    private func field(_ label: String, edge: FadeText.Edge, seconds: Double) -> some View {
        CommitTextField(label: label, value: FadeText.milliseconds(seconds),
                        labelWidth: Self.labelWidth, unit: "ms") { text in
            guard let typed = FadeText.parseSeconds(text) else { return nil }
            return Self.apply(edge, seconds: typed, regionID: region.id, store: store)
        }
    }

    /// Applies the edit and returns the stored value of the edited fade as ms text.
    @MainActor
    static func apply(_ edge: FadeText.Edge, seconds: Double, regionID: UUID, store: ProjectStore) -> String? {
        guard let current = store.region(id: regionID)?.region else { return nil }
        let fades = FadeText.fades(setting: edge, to: seconds, fadeIn: current.fadeInSeconds,
                                   fadeOut: current.fadeOutSeconds,
                                   regionSeconds: store.project.seconds(at: current.length))
        store.setRegionFades(id: regionID, fadeIn: fades.fadeIn, fadeOut: fades.fadeOut)
        guard let stored = store.region(id: regionID)?.region else { return nil }
        return FadeText.milliseconds(edge == .fadeIn ? stored.fadeInSeconds : stored.fadeOutSeconds)
    }
}

extension Region {
    /// Audio content (fades and input settings only apply to audio).
    var hasAudioContent: Bool {
        if case .audio = content { return true }
        return false
    }
}
