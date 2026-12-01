import DAWCore

/// Connects a `ProjectStore` to the audio engine.
///
/// Edits reload the engine with `workingBundleURL` (the saved bundle, or a staging bundle before
/// the first save), so audio recorded into an unsaved project lands in a folder that
/// `ProjectStore.save(to:)` carries into the real bundle.
@MainActor
enum EngineWiring {
    static func wire(_ store: ProjectStore, to engine: any AudioEngineControlling) -> ProjectStore {
        store.onChange = { [weak store] project in
            guard let store else { return }
            engine.load(project: project, bundleURL: store.workingBundleURL)
        }
        return store
    }
}
