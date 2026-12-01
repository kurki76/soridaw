import AppKit
import SwiftUI

/// Help menu: a shortcut to the microphone privacy pane for recording.
struct HelpCommands: Commands {
    private static let microphoneSettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")

    var body: some Commands {
        CommandGroup(after: .help) {
            Button("마이크 권한 설정 열기…") {
                guard let url = Self.microphoneSettingsURL else { return }
                NSWorkspace.shared.open(url)
            }
        }
    }
}
