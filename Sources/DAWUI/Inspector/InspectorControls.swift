import DAWCore
import SwiftUI

/// Section container used by the inspector.
struct InspectorSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: EditorStyle.spacing) {
            Text(title)
                .font(EditorStyle.captionFont.weight(.semibold))
                .foregroundStyle(EditorStyle.secondaryText)
                .textCase(.uppercase)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(EditorStyle.spacing + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(EditorStyle.divider).frame(height: 1) }
    }
}

/// Slider over a normalised 0...1 value with a unit readout. Drag edits a draft; release commits once.
struct ParameterSlider: View {
    let label: String
    let normalized: Double
    let format: (Double) -> String
    let onCommit: (Double) -> Void

    @State private var draft: Double?
    private static let accessibilityStep = 0.05

    var body: some View {
        let shown = draft ?? normalized
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).font(EditorStyle.smallFont).foregroundStyle(EditorStyle.text)
                Spacer()
                Text(format(shown))
                    .font(EditorStyle.numberFont)
                    .foregroundStyle(draft == nil ? EditorStyle.secondaryText : EditorStyle.accent)
            }
            Slider(value: Binding(get: { draft ?? normalized }, set: { draft = $0 }), in: 0...1) { editing in
                guard !editing, let value = draft else { return }
                onCommit(value)
                draft = nil
            }
            .controlSize(.small)
            .tint(EditorStyle.accent)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(format(normalized))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? Self.accessibilityStep : -Self.accessibilityStep
            onCommit(min(1, max(0, normalized + step)))
        }
    }
}

/// Text field that commits on Return or when focus leaves, and reverts invalid input.
struct CommitTextField: View {
    let label: String
    let value: String
    /// Returns false to reject the text (the field reverts to `value`).
    let onCommit: (String) -> Bool

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack {
            Text(label)
                .font(EditorStyle.smallFont)
                .foregroundStyle(EditorStyle.secondaryText)
                .frame(width: 44, alignment: .leading)
            TextField(label, text: $text)
                .textFieldStyle(.roundedBorder)
                .font(EditorStyle.smallFont.monospacedDigit())
                .labelsHidden()
                .focused($isFocused)
                .onSubmit(commit)
                .onChange(of: isFocused) { _, focused in if !focused { commit() } }
                .accessibilityLabel(label)
        }
        .onAppear { text = value }
        .onChange(of: value) { _, newValue in if !isFocused { text = newValue } }
    }

    private func commit() {
        guard text != value else { return }
        if !onCommit(text) { text = value }
    }
}

/// Unit mapping for synth patch fields (patch stores seconds / Hz / 0...1).
enum SynthParameter: CaseIterable {
    case attack, decay, sustain, release, cutoff

    var spec: EffectParameterSpec {
        switch self {
        case .attack: return .init(key: "attack", label: "어택", unit: .milliseconds, range: 1...5000,
                                   curve: .logarithmic, defaultValue: 0)
        case .decay: return .init(key: "decay", label: "디케이", unit: .milliseconds, range: 1...5000,
                                  curve: .logarithmic, defaultValue: 0)
        case .sustain: return .init(key: "sustain", label: "서스테인", unit: .percent, range: 0...1,
                                    curve: .linear, defaultValue: 0)
        case .release: return .init(key: "release", label: "릴리스", unit: .milliseconds, range: 1...10_000,
                                    curve: .logarithmic, defaultValue: 0)
        case .cutoff: return .init(key: "cutoff", label: "컷오프", unit: .hertz, range: 20...20_000,
                                   curve: .logarithmic, defaultValue: 0)
        }
    }

    /// Patch value expressed in the spec's unit.
    func unitValue(in patch: SynthPatch) -> Double {
        switch self {
        case .attack: return patch.attack * 1000
        case .decay: return patch.decay * 1000
        case .sustain: return patch.sustain
        case .release: return patch.release * 1000
        case .cutoff: return patch.cutoff
        }
    }

    func applying(unitValue v: Double, to patch: SynthPatch) -> SynthPatch {
        var p = patch
        switch self {
        case .attack: p.attack = v / 1000
        case .decay: p.decay = v / 1000
        case .sustain: p.sustain = min(max(v, 0), 1)
        case .release: p.release = v / 1000
        case .cutoff: p.cutoff = v
        }
        return p
    }
}

extension SynthPatch.Waveform {
    var displayName: String {
        switch self {
        case .sine: return "사인"
        case .saw: return "톱니"
        case .square: return "사각"
        case .triangle: return "삼각"
        }
    }
}
