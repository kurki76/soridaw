import DAWCore
import SwiftUI

/// Section container used by the inspector.
struct InspectorSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: SoriSpacing.m) {
            Text(title)
                .font(SoriFont.caption.weight(.semibold))
                .foregroundStyle(SoriColor.secondaryText)
                .textCase(.uppercase)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(SoriSpacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .soriHairline(.bottom)
    }
}

/// Slider over a normalised 0...1 value with a unit readout. Dragging edits the store live;
/// the whole drag is one undo step.
struct ParameterSlider: View {
    let label: String
    let normalized: Double
    let format: (Double) -> String
    let edit: LiveEdit<Double>

    @State private var isEditing = false
    private static let accessibilityStep = 0.05

    var body: some View {
        VStack(alignment: .leading, spacing: SoriSpacing.xxs) {
            HStack {
                Text(label).font(SoriFont.body).foregroundStyle(SoriColor.text)
                Spacer()
                Text(format(normalized))
                    .font(SoriFont.captionNumber)
                    .foregroundStyle(isEditing ? SoriColor.accent : SoriColor.secondaryText)
            }
            Slider(value: Binding(get: { normalized }, set: change), in: 0...1) { editing in
                guard editing != isEditing else { return }
                isEditing = editing
                editing ? edit.begin() : edit.end()
            }
            .controlSize(.small)
            .tint(SoriColor.accent)
            .onDisappear {
                // Never leave a store gesture open if the inspector switches mid-drag.
                if isEditing { edit.end(); isEditing = false }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(format(normalized))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? Self.accessibilityStep : -Self.accessibilityStep
            edit.commit(min(1, max(0, normalized + step)))
        }
    }

    /// Inside a drag the value streams into the open gesture; a set outside one is its own step.
    private func change(_ value: Double) {
        if isEditing { edit.change(value) } else { edit.commit(value) }
    }
}

/// Text field that commits on Return or when focus leaves, and reverts invalid input.
struct CommitTextField: View {
    let label: String
    let value: String
    var labelWidth: CGFloat = 44
    /// Unit shown after the field ("ms").
    var unit: String?
    /// Returns the text to show after the commit (the value the store ended up with, which may be
    /// clamped), or nil to reject the text (the field reverts to `value`).
    let onCommit: (String) -> String?

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack {
            Text(label)
                .font(SoriFont.body)
                .foregroundStyle(SoriColor.secondaryText)
                .frame(width: labelWidth, alignment: .leading)
            TextField(label, text: $text)
                .textFieldStyle(.roundedBorder)
                .font(SoriFont.body.monospacedDigit())
                .labelsHidden()
                .focused($isFocused)
                .onSubmit(commit)
                .onChange(of: isFocused) { _, focused in if !focused { commit() } }
                .accessibilityLabel(label)
                .accessibilityValue(unit.map { "\(text) \($0)" } ?? text)
            if let unit {
                Text(unit)
                    .font(SoriFont.caption)
                    .foregroundStyle(SoriColor.secondaryText)
                    .accessibilityHidden(true)
            }
        }
        .onAppear { text = value }
        .onChange(of: value) { _, newValue in if !isFocused { text = newValue } }
    }

    private func commit() {
        guard text != value else { return }
        text = onCommit(text) ?? value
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
