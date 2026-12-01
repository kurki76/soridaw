import AppKit
import DAWCore
import SwiftUI

/// Bottom dock: resizable by its top edge, collapsible. Content comes from the `DockContent` slot.
struct DockContainer<Content: View>: View {
    let ui: ArrangeViewState
    let content: Content

    @State private var dragStartHeight: CGFloat?

    var body: some View {
        VStack(spacing: 0) {
            handle
            content
                .frame(maxWidth: .infinity)
                .frame(height: ui.dockHeight)
                .clipped()
        }
        .background(SoriColor.panel)
    }

    private var handle: some View {
        ZStack {
            Rectangle().fill(SoriColor.divider).frame(height: 1)
            Capsule().fill(SoriColor.secondaryText.opacity(dragStartHeight == nil ? 0.35 : 0.7))
                .frame(width: 36, height: 3)
            HStack {
                Spacer()
                Button { ui.isDockVisible = false } label: {
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(SoriColor.secondaryText)
                .help("도크 접기")
                .accessibilityLabel("도크 접기")
                .padding(.trailing, SoriSpacing.m)
            }
        }
        .frame(height: 9)
        .contentShape(Rectangle())
        .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { v in
                let start = dragStartHeight ?? ui.dockHeight
                dragStartHeight = start
                ui.dockHeight = min(max(start - v.translation.height, SoriLayout.dockMinHeight), SoriLayout.dockMaxHeight)
            }
            .onEnded { _ in dragStartHeight = nil })
        .accessibilityElement()
        .accessibilityLabel("도크 높이")
        .accessibilityValue("\(Int(ui.dockHeight)) 포인트")
        .accessibilityAdjustableAction { direction in
            let step: CGFloat = direction == .increment ? 40 : -40
            ui.dockHeight = min(max(ui.dockHeight + step, SoriLayout.dockMinHeight), SoriLayout.dockMaxHeight)
        }
    }
}

/// Right-hand inspector column. Content comes from the `InspectorContent` slot.
struct InspectorContainer<Content: View>: View {
    let content: Content

    var body: some View {
        content
            .frame(width: SoriLayout.inspectorWidth)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(SoriColor.panel)
            .soriHairline(.leading)
    }
}

/// Default dock content until editors-ui's `DockView` is injected.
public struct DockPlaceholder: View {
    public init() {}
    public var body: some View {
        VStack(spacing: SoriSpacing.s) {
            HStack(spacing: SoriSpacing.l) {
                Text("피아노롤").font(SoriFont.label)
                Text("믹서").font(SoriFont.label).foregroundStyle(SoriColor.secondaryText)
            }
            Text("편집기가 아직 연결되지 않았습니다")
                .font(SoriFont.caption)
                .foregroundStyle(SoriColor.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Default inspector content until editors-ui's `InspectorView` is injected: a read-only selection summary.
public struct InspectorPlaceholder: View {
    let store: ProjectStore

    public init(store: ProjectStore) { self.store = store }

    public var body: some View {
        VStack(alignment: .leading, spacing: SoriSpacing.m) {
            Text("인스펙터").font(SoriFont.title).foregroundStyle(SoriColor.text)
            if let id = store.selection.trackID, let track = store.track(id: id) {
                row("트랙", track.name)
                row("종류", track.kind == .audio ? "오디오" : "악기")
                row("볼륨", TimeFormat.decibels(gain: track.volume))
            } else {
                Text("선택한 트랙이 없습니다").font(SoriFont.body).foregroundStyle(SoriColor.secondaryText)
            }
            if !store.selection.regionIDs.isEmpty {
                row("선택한 리전", "\(store.selection.regionIDs.count)개")
            }
            Spacer()
        }
        .padding(SoriSpacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(SoriFont.caption).foregroundStyle(SoriColor.secondaryText)
            Spacer()
            Text(value).font(SoriFont.bodyNumber).foregroundStyle(SoriColor.text)
        }
        .accessibilityElement(children: .combine)
    }
}
