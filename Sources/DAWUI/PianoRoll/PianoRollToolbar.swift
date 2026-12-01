import SwiftUI

/// Edit actions the toolbar triggers; the piano roll supplies the implementations.
struct PianoRollActions {
    var quantize: () -> Void
    var copy: () -> Void
    var cut: () -> Void
    var paste: () -> Void
    var delete: () -> Void
    var selectAll: () -> Void
}

struct PianoRollToolbar: View {
    let title: String
    let selectionCount: Int
    let canPaste: Bool
    @Binding var tool: PianoRollTool
    @Binding var grid: NoteGrid
    @Binding var layout: PianoRollLayout
    let actions: PianoRollActions

    var body: some View {
        HStack(spacing: EditorStyle.spacing) {
            Text(title)
                .font(EditorStyle.bodyFont.weight(.medium))
                .foregroundStyle(EditorStyle.text)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)

            Picker("도구", selection: $tool) {
                ForEach(PianoRollTool.allCases) { t in
                    Label(t.label, systemImage: t.symbolName).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel("편집 도구")

            Picker("스냅", selection: $grid) {
                ForEach(NoteGrid.allCases) { g in Text(g.label).tag(g) }
            }
            .fixedSize()
            .help("스냅 격자 (⌘를 누르고 끌면 해제)")
            .accessibilityLabel("스냅 격자")

            Button("양자화", systemImage: "square.grid.3x3", action: actions.quantize)
                .help("선택한 노트(없으면 전체)를 격자에 맞춥니다 (Q)")
                .accessibilityLabel("양자화")
                .disabled(grid == .off)

            Divider().frame(height: 16)

            iconButton("복사", "doc.on.doc", actions.copy).disabled(selectionCount == 0)
            iconButton("잘라내기", "scissors", actions.cut).disabled(selectionCount == 0)
            iconButton("붙여넣기", "doc.on.clipboard", actions.paste).disabled(!canPaste)
            iconButton("삭제", "trash", actions.delete).disabled(selectionCount == 0)

            Spacer(minLength: EditorStyle.spacing)

            Text(selectionCount > 0 ? "\(selectionCount)개 선택" : "")
                .font(EditorStyle.numberFont)
                .foregroundStyle(EditorStyle.secondaryText)

            Image(systemName: "arrow.left.and.right")
                .foregroundStyle(EditorStyle.secondaryText)
                .accessibilityHidden(true)
            Slider(value: $layout.pixelsPerQuarter, in: PianoRollLayout.zoomRange)
                .frame(width: 90)
                .accessibilityLabel("가로 확대")
            Image(systemName: "arrow.up.and.down")
                .foregroundStyle(EditorStyle.secondaryText)
                .accessibilityHidden(true)
            Slider(value: $layout.keyHeight, in: PianoRollLayout.keyHeightRange)
                .frame(width: 60)
                .accessibilityLabel("세로 확대")
        }
        .controlSize(.small)
        .padding(.horizontal, EditorStyle.spacing)
        .frame(height: 32)
        .background(EditorStyle.panel)
    }

    private func iconButton(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.borderless)
            .help(label)
            .accessibilityLabel(label)
    }
}
