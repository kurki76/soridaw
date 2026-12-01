import DAWCore
import SwiftUI

/// Mixer: track strips, then bus strips and an add-bus column (all scroll), and a pinned master
/// strip. Strips keep a minimum height and scroll vertically in a short dock.
public struct MixerView: View {
    let store: ProjectStore
    let engine: any AudioEngineControlling

    public init(store: ProjectStore, engine: any AudioEngineControlling) {
        self.store = store
        self.engine = engine
    }

    public var body: some View {
        GeometryReader { geo in
            let height = max(geo.size.height, MixerMetrics.minStripHeight)
            ScrollView(geo.size.height < MixerMetrics.minStripHeight ? .vertical : []) {
                HStack(spacing: 0) {
                    ScrollView(.horizontal) {
                        HStack(spacing: 1) {
                            if store.project.tracks.isEmpty {
                                EditorPlaceholder(symbol: "slider.vertical.3", message: "트랙을 추가하면 채널이 나타납니다")
                                    .frame(width: 220)
                            }
                            ForEach(store.project.tracks) { track in
                                ChannelStripView(track: track, isSelected: store.selection.trackID == track.id,
                                                 store: store, engine: engine)
                            }
                            if !store.project.buses.isEmpty {
                                Rectangle().fill(SoriColor.divider).frame(width: 2)
                            }
                            ForEach(store.project.buses) { bus in
                                BusStripView(bus: bus, store: store, engine: engine)
                            }
                            addBusColumn
                        }
                    }
                    .background(SoriColor.divider)
                    Rectangle().fill(SoriColor.divider).frame(width: 2)
                    MasterStripView(store: store, engine: engine)
                }
                .frame(height: height)
            }
        }
        .background(SoriColor.background)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("믹서")
    }

    private var addBusColumn: some View {
        VStack {
            Button {
                let id = store.addBus()
                EditorFocus.shared.selectBus(id, in: store)
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                    Text("버스")
                        .font(SoriFont.caption)
                }
                .foregroundStyle(SoriColor.secondaryText)
                .frame(width: 44, height: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("버스 추가")
            .accessibilityLabel("버스 추가")
            Spacer()
        }
        .padding(.top, SoriSpacing.m)
        .frame(width: 52)
        .frame(maxHeight: .infinity)
        .background(SoriColor.panel)
    }
}

#Preview("믹서") {
    MixerView(store: EditorPreviewData.store(), engine: SilentEngine())
        .frame(width: 900, height: 520)
}
