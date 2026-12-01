import DAWCore
import SwiftUI

/// Mixer: one channel strip per track (scrolls horizontally) and a pinned master strip.
public struct MixerView: View {
    let store: ProjectStore
    let engine: any AudioEngineControlling

    public init(store: ProjectStore, engine: any AudioEngineControlling) {
        self.store = store
        self.engine = engine
    }

    public var body: some View {
        HStack(spacing: 0) {
            if store.project.tracks.isEmpty {
                EditorPlaceholder(symbol: "slider.vertical.3", message: "트랙을 추가하면 채널이 나타납니다")
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 1) {
                        ForEach(store.project.tracks) { track in
                            ChannelStripView(track: track, isSelected: store.selection.trackID == track.id,
                                             store: store, engine: engine)
                        }
                    }
                }
                .background(EditorStyle.divider)
            }
            Rectangle().fill(EditorStyle.divider).frame(width: 2)
            MasterStripView(store: store, engine: engine)
        }
        .background(EditorStyle.background)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("믹서")
    }
}

#Preview("믹서") {
    MixerView(store: EditorPreviewData.store(), engine: SilentEngine())
        .frame(width: 720, height: 420)
}
