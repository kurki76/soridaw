import SwiftUI

/// Empty-state used by editors when there is nothing to show.
struct EditorPlaceholder: View {
    let symbol: String
    let message: String

    var body: some View {
        VStack(spacing: SoriSpacing.m) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(SoriColor.secondaryText)
                .accessibilityHidden(true)
            Text(message)
                .font(SoriFont.label)
                .foregroundStyle(SoriColor.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SoriColor.background)
        .accessibilityElement(children: .combine)
    }
}
