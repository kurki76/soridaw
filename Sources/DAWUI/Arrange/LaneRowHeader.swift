import DAWCore
import SwiftUI

/// Header beside a sub-row: a take row label, or an automation lane's target with on/off and delete.
struct LaneRowHeader: View {
    let store: ProjectStore
    let engine: any AudioEngineControlling
    let ui: ArrangeViewState
    let track: Track
    let row: LaneRow

    var body: some View {
        HStack(spacing: SoriSpacing.xs) {
            Rectangle().fill(TrackPalette.color(track.colorIndex).opacity(0.5)).frame(width: 5)
            switch row {
            case let .take(index): takeLabel(index)
            case let .automation(laneID): automationHeader(laneID)
            }
        }
        .padding(.trailing, SoriSpacing.m)
        .frame(height: row.height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SoriColor.token(.subRowFill))
        .soriHairline(.bottom)
    }

    private func takeLabel(_ index: Int) -> some View {
        HStack(spacing: SoriSpacing.xs) {
            Image(systemName: "square.stack.3d.down.right").font(SoriFont.caption)
            Text("테이크 \(index + 1)").font(SoriFont.caption)
            Spacer(minLength: 0)
        }
        .padding(.leading, SoriSpacing.m)
        .foregroundStyle(SoriColor.secondaryText)
        .help("드래그해서 컴프 구간 선택, 더블클릭으로 활성 테이크 지정")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("테이크 \(index + 1) 줄")
    }

    @ViewBuilder private func automationHeader(_ laneID: UUID) -> some View {
        if let lane = track.automation.first(where: { $0.id == laneID }) {
            let name = AutomationTargets.name(lane.target, track: track, project: store.project)
            let session = SoriSession(store: store, engine: engine, ui: ui)
            VStack(alignment: .leading, spacing: SoriSpacing.xxs) {
                HStack(spacing: SoriSpacing.xs) {
                    Text(name).font(SoriFont.caption).foregroundStyle(SoriColor.text).lineLimit(1)
                    Spacer(minLength: 0)
                    TrackToggle(letter: "A", label: "레인 사용", isOn: lane.isEnabled, onColor: SoriColor.token(.automation)) {
                        store.setAutomationLaneEnabled(owner: .track(track.id), laneID: laneID, !lane.isEnabled)
                    }
                    .help("레인 켜기/끄기 (꺼진 레인은 재생에 쓰이지 않음)")
                    Button { session.removeAutomationLane(trackID: track.id, laneID: laneID) } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(SoriColor.secondaryText)
                    .help("레인 삭제")
                    .accessibilityLabel("\(name) 레인 삭제")
                }
                Text("\(lane.points.count)개 점 · \(lane.isEnabled ? "켬" : "끔")")
                    .font(SoriFont.captionNumber)
                    .foregroundStyle(SoriColor.secondaryText)
            }
            .padding(.leading, SoriSpacing.m)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("오토메이션 레인: \(name)")
        }
    }
}

/// Track automation mode (off / read / touch / latch).
struct TrackHeaderAutomationModeMenu: View {
    let store: ProjectStore
    let track: Track

    static func label(_ mode: AutomationMode) -> String {
        switch mode {
        case .off: "끔"
        case .read: "읽기"
        case .touch: "터치"
        case .latch: "래치"
        }
    }

    var body: some View {
        let mode = track.automationMode
        Menu {
            Picker("오토메이션 모드", selection: Binding(get: { mode }, set: { store.setAutomationMode(trackID: track.id, $0) })) {
                ForEach(AutomationMode.allCases, id: \.self) { Text(Self.label($0)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Text(Self.label(mode))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(mode == .touch || mode == .latch ? SoriColor.record : SoriColor.secondaryText)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("오토메이션 모드 — 터치/래치에서는 볼륨 슬라이더·팬을 움직이는 동안 기록")
        .accessibilityLabel("오토메이션 모드")
        .accessibilityValue(Self.label(mode))
    }
}

/// Where the track's output goes (master or a bus).
struct OutputBusMenu: View {
    let store: ProjectStore
    let track: Track

    var body: some View {
        let buses = store.project.buses
        let current = track.outputBusID.flatMap { id in buses.first { $0.id == id } }
        Menu {
            Picker("출력", selection: Binding(get: { track.outputBusID }, set: { store.setTrackOutput(id: track.id, busID: $0) })) {
                Text("마스터").tag(UUID?.none)
                ForEach(buses) { Text($0.name).tag(Optional($0.id)) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 1) {
                Image(systemName: "arrow.right").font(.system(size: 7, weight: .bold))
                Text(current?.name ?? "마스터").font(.system(size: 9)).lineLimit(1)
            }
            .foregroundStyle(current == nil ? SoriColor.secondaryText : TrackPalette.color(current!.colorIndex))
            .frame(maxWidth: 64, alignment: .leading)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("출력: \(current?.name ?? "마스터")")
        .accessibilityLabel("출력 버스")
        .accessibilityValue(current?.name ?? "마스터")
    }
}
