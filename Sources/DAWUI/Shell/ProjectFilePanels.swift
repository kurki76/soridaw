import AppKit
import DAWCore
import UniformTypeIdentifiers

/// Open / save / bounce panels. Synchronous `runModal` keeps call sites simple.
@MainActor
enum ProjectFilePanels {
    static let bundleExtension = "soridaw"

    static var bundleType: UTType {
        UTType(filenameExtension: bundleExtension, conformingTo: .package) ?? .package
    }

    static func chooseSaveLocation(defaultName: String) -> URL? {
        let panel = NSSavePanel()
        panel.title = "프로젝트 저장"
        panel.prompt = "저장"
        panel.nameFieldStringValue = "\(defaultName).\(bundleExtension)"
        panel.allowedContentTypes = [bundleType]
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Returns the bundle folder. Accepts the bundle itself or its `project.json`.
    static func chooseProject() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "프로젝트 열기"
        panel.prompt = "열기"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, var url = panel.url else { return nil }
        if url.lastPathComponent == "project.json" { url.deleteLastPathComponent() }
        return url
    }

    static func chooseBounceLocation(defaultName: String) -> URL? {
        let panel = NSSavePanel()
        panel.title = "바운스"
        panel.prompt = "바운스"
        panel.nameFieldStringValue = "\(defaultName).wav"
        panel.allowedContentTypes = [.wav]
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func showError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "작업을 완료할 수 없습니다"
        alert.informativeText = message
        alert.runModal()
    }
}
