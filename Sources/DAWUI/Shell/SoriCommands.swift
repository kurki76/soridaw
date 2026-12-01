import AppKit
import DAWCore
import SwiftUI

/// Menu commands for the app scene:
/// ```swift
/// WindowGroup { RootView(...) }
///     .commands { SoriCommands(onOpen: { newStore in self.store = newStore }) }
/// ```
/// Commands act on the focused window's `RootView`. Single-key shortcuts (Space, R, C, K, Delete, Home)
/// are handled by `RootView` itself so they never steal keys from text fields; the menu lists them in titles.
public struct SoriCommands: Commands {
    @FocusedValue(\.soriSession) private var session
    @FocusedValue(\.soriArrangeFocused) private var arrangeFocused
    private let onOpen: @MainActor (ProjectStore) -> Void

    /// - Parameter onOpen: receives the store loaded from a `.soridaw` bundle; the host swaps it into its window.
    public init(onOpen: @escaping @MainActor (ProjectStore) -> Void) {
        self.onOpen = onOpen
    }

    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("열기…") { openProject() }
                .keyboardShortcut("o")
            Divider()
            Button("저장") { session?.save() }
                .keyboardShortcut("s")
                .disabled(session == nil)
            Button("다른 이름으로 저장…") { session?.saveAs() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(session == nil)
            Button("내보내기…") { session?.presentExport() }
                .keyboardShortcut("b")
                .disabled(session == nil || session?.ui.isBouncing == true)
        }

        CommandGroup(replacing: .undoRedo) {
            Button("실행 취소") { textAction("undo:") ?? session?.undo() }
                .keyboardShortcut("z")
            Button("실행 복귀") { textAction("redo:") ?? session?.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }

        // ⌘X/⌘C/⌘V/⌘A/Delete use the standard Edit items (routed to the focused arrange area or piano roll).
        // Region-only commands are enabled only while the arrange area is focused, and their keys
        // (⌘D, Delete) are handled by RootView, so the piano roll keeps them when it has focus.
        CommandGroup(after: .pasteboard) {
            let regionsReady = isArrangeActive && session?.store.selection.regionIDs.isEmpty == false
            Divider()
            Button("리전 복제 (⌘D)") { session?.duplicateSelection() }
                .disabled(!regionsReady)
            Button("모든 리전 선택 (⌘A)") { session?.selectAllRegions() }
                .disabled(!isArrangeActive)
            Button("재생헤드에서 리전 자르기") { session?.splitAtPlayhead() }
                .keyboardShortcut("t")
                .disabled(session == nil)
            Button("선택한 리전 삭제 (Delete)") { session?.deleteSelection() }
                .disabled(!regionsReady)
        }

        CommandMenu("마커") {
            Group {
                Button("재생헤드에 마커 추가") { session?.addMarkerAtPlayhead() }
                    .keyboardShortcut("m", modifiers: [.command, .option])
                Button("이전 마커로") { session?.goToPreviousMarker() }
                    .keyboardShortcut("[", modifiers: [.command, .option])
                Button("다음 마커로") { session?.goToNextMarker() }
                    .keyboardShortcut("]", modifiers: [.command, .option])
                Divider()
                Button("선택한 마커 삭제") { session?.removeSelectedMarker() }
                    .disabled(session?.ui.selectedMarkerID == nil)
            }
            .disabled(session == nil)
        }

        CommandMenu("트랜스포트") {
            Group {
                Button("재생 / 정지 (Space)") { session?.togglePlay() }
                Button("정지") { session?.stop() }
                Button("처음으로 (Home)") { session?.returnToStart() }
                Divider()
                Button("녹음 (R)") { session?.toggleRecord() }
                Button("사이클 (C)") { session?.toggleCycle() }
                Button("메트로놈 (K)") { session?.toggleMetronome() }
            }
            .disabled(session == nil)
        }

        CommandMenu("트랙") {
            Group {
                Button("오디오 트랙 추가") { session?.addTrack(.audio) }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                Button("악기 트랙 추가") { session?.addTrack(.instrument) }
                    .keyboardShortcut("n", modifiers: [.command, .option, .shift])
            }
            .disabled(session == nil)
        }

        CommandGroup(before: .sidebar) {
            Button(session?.ui.isDockVisible == true ? "도크 숨기기" : "도크 보기") { session?.ui.isDockVisible.toggle() }
                .keyboardShortcut("d", modifiers: [.command, .option])
                .disabled(session == nil)
            Button(session?.ui.isInspectorVisible == true ? "인스펙터 숨기기" : "인스펙터 보기") { session?.ui.isInspectorVisible.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(session == nil)
            Divider()
        }
    }

    private var isArrangeActive: Bool { session != nil && arrangeFocused == true }

    /// When a text field is being edited, forwards the action to it and returns `()`; otherwise nil.
    @MainActor
    private func textAction(_ selector: String) -> Void? {
        guard NSApp.keyWindow?.firstResponder is NSText else { return nil }
        NSApp.sendAction(Selector(selector), to: nil, from: nil)
        return ()
    }

    @MainActor
    private func openProject() {
        guard let url = ProjectFilePanels.chooseProject() else { return }
        do {
            onOpen(try ProjectStore.open(url))
        } catch {
            let message = "프로젝트를 열 수 없습니다 (\(url.lastPathComponent)): \(error.localizedDescription)"
            if let session { session.ui.errorMessage = message } else { ProjectFilePanels.showError(message) }
        }
    }
}
