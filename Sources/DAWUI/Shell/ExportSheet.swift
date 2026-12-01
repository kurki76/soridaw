import DAWCore
import SwiftUI

/// Export dialog: format, range, normalize, and stems with track selection.
struct ExportSheet: View {
    let session: SoriSession
    @State private var settings = ExportSettings()
    @Environment(\.dismiss) private var dismiss

    private var project: Project { session.store.project }

    var body: some View {
        VStack(alignment: .leading, spacing: SoriSpacing.l) {
            Text("내보내기").font(SoriFont.title)
            Form {
                Picker("형식", selection: $settings.format) {
                    ForEach(ExportSettings.FormatChoice.allCases) { Text($0.label).tag($0) }
                }
                Picker("구간", selection: $settings.range) {
                    ForEach(ExportSettings.RangeChoice.allCases) { choice in
                        Text(choice.label).tag(choice).disabled(!isAvailable(choice))
                    }
                }
                if settings.range == .bars {
                    HStack {
                        Stepper("시작 \(settings.fromBar)마디", value: $settings.fromBar, in: 1...max(1, settings.toBar - 1))
                        Stepper("끝 \(settings.toBar)마디 앞까지", value: $settings.toBar, in: (settings.fromBar + 1)...9_999)
                    }
                }
                LabeledContent("길이") { Text(rangeSummary).font(SoriFont.bodyNumber).foregroundStyle(SoriColor.secondaryText) }
                Toggle("정규화 (최고 -0.3 dBFS)", isOn: $settings.normalize)
                    .disabled(settings.stems)
                    .help(settings.stems ? "스템은 정규화하지 않습니다(트랙 간 레벨 유지)." : "")
                Toggle("트랙별 스템으로 내보내기", isOn: $settings.stems)
            }
            .formStyle(.grouped)
            .frame(minHeight: 260)

            if settings.stems { stemList }

            HStack {
                if let problem = settings.problem(project: project, transport: session.engine.transport, punch: session.ui.punch) {
                    Label(problem, systemImage: "exclamationmark.triangle").font(SoriFont.caption).foregroundStyle(SoriColor.record)
                }
                Spacer()
                Button("취소", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(settings.stems ? "스템 내보내기…" : "내보내기…") {
                    let chosen = settings
                    dismiss()
                    // Let the sheet close before the save panel opens.
                    DispatchQueue.main.async { session.export(chosen) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(settings.problem(project: project, transport: session.engine.transport, punch: session.ui.punch) != nil)
            }
        }
        .padding(SoriSpacing.xl)
        .frame(width: 460)
        .onAppear {
            settings = ExportSettings(project: project, transport: session.engine.transport)
        }
    }

    private func isAvailable(_ choice: ExportSettings.RangeChoice) -> Bool {
        let t = session.engine.transport
        switch choice {
        case .song, .bars: return true
        case .cycle: return t.cycleEnd > t.cycleStart
        case .punch: return session.ui.punch.isValid
        }
    }

    private var rangeSummary: String {
        guard let r = settings.ticks(project: project, transport: session.engine.transport, punch: session.ui.punch) else { return "—" }
        let from = MusicalPosition(tick: r.start, project: project).formatted
        let to = MusicalPosition(tick: r.end, project: project).formatted
        return "\(from) – \(to) · \(TimeFormat.clock(seconds: project.seconds(from: r.start, to: r.end)))"
    }

    private var stemList: some View {
        VStack(alignment: .leading, spacing: SoriSpacing.xs) {
            HStack {
                Text("스템 트랙").font(SoriFont.caption).foregroundStyle(SoriColor.secondaryText)
                Spacer()
                Button("모두") { settings.stemTrackIDs = Set(project.tracks.map(\.id)) }.buttonStyle(.borderless)
                Button("없음") { settings.stemTrackIDs = [] }.buttonStyle(.borderless)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: SoriSpacing.xxs) {
                    ForEach(project.tracks) { track in
                        Toggle(isOn: Binding(get: { settings.stemTrackIDs.contains(track.id) },
                                             set: { on in
                                                 if on { settings.stemTrackIDs.insert(track.id) } else { settings.stemTrackIDs.remove(track.id) }
                                             })) {
                            HStack(spacing: SoriSpacing.s) {
                                Circle().fill(TrackPalette.color(track.colorIndex)).frame(width: 8, height: 8)
                                Text(track.name).font(SoriFont.body)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 160)
        }
    }
}
