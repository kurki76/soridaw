import AppKit
import DAWAudio
import DAWCore
import DAWUI
import SwiftUI

/// App entry: owns one `ProjectStore` and one `LiveAudioEngine` and hands both to `RootView`.
///
/// Every store gets its `onChange` attached here *before* `RootView` sees it, so RootView
/// keeps it (it only installs its own when `onChange` is nil) and performs the initial load.
@main
struct SoriDAWApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var engine: LiveAudioEngine
    @State private var store: ProjectStore

    init() {
        let engine = LiveAudioEngine()
        _engine = State(initialValue: engine)
        _store = State(initialValue: EngineWiring.wire(ProjectStore(), to: engine))
    }

    var body: some Scene {
        WindowGroup("SoriDAW") {
            RootView(store: store, engine: engine) {
                DockView(store: store, engine: engine)
            } inspector: {
                InspectorView(store: store)
            }
            .onReceive(NotificationCenter.default.publisher(for: .soriOpenPianoRoll)) { note in
                PianoRollBridge.forward(note)
            }
        }
        .commands {
            SoriCommands(onOpen: { store = EngineWiring.wire($0, to: engine) })
            HelpCommands()
        }
    }
}
