import SwiftUI

/// Empty-state used by editors when there is nothing to show.
struct EditorPlaceholder: View {
    let symbol: String
    let message: String

    var body: some View {
        VStack(spacing: EditorStyle.spacing) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(EditorStyle.secondaryText)
                .accessibilityHidden(true)
            Text(message)
                .font(EditorStyle.bodyFont)
                .foregroundStyle(EditorStyle.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(EditorStyle.background)
        .accessibilityElement(children: .combine)
    }
}
