import DAWCore
import SwiftUI

/// Top bar: project name (left), position + transport buttons (centre), tempo/metre and panel toggles (right).
struct TransportBar: View {
    let session: SoriSession

    var body: some View {
        HStack(spacing: SoriSpacing.l) {
            ProjectNameField(store: session.store)
                .frame(minWidth: 120, maxWidth: 240, alignment: .leading)
            Spacer(minLength: SoriSpacing.l)
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                TransportCluster(session: session, transport: session.engine.transport)
            }
            HStack(spacing: SoriSpacing.xs) {
                CountInMenu(store: session.store)
                InputDeviceButton(session: session)
            }
            Spacer(minLength: SoriSpacing.l)
            TempoControls(store: session.store)
            panelToggles
        }
        .padding(.horizontal, SoriSpacing.l)
        .frame(height: SoriLayout.transportHeight)
        .background(SoriColor.panel)
        .soriHairline(.bottom)
    }

    private var panelToggles: some View {
        let ui = session.ui
        return HStack(spacing: SoriSpacing.xs) {
            TransportButton(symbol: "rectangle.bottomthird.inset.filled", label: "도크", isOn: ui.isDockVisible) {
                ui.isDockVisible.toggle()
            }
            TransportButton(symbol: "sidebar.right", label: "인스펙터", isOn: ui.isInspectorVisible) {
                ui.isInspectorVisible.toggle()
            }
        }
    }
}

/// Position readout and transport buttons. Rebuilt at 30 Hz from the polled `TransportState`.
private struct TransportCluster: View {
    let session: SoriSession
    let transport: TransportState

    var body: some View {
        HStack(spacing: SoriSpacing.m) {
            positionDisplay
            HStack(spacing: SoriSpacing.xxs) {
                TransportButton(symbol: "backward.end.fill", label: "처음으로", isOn: false) { session.returnToStart() }
                TransportButton(symbol: "stop.fill", label: "정지", isOn: false) { session.stop() }
                TransportButton(symbol: transport.isPlaying ? "pause.fill" : "play.fill",
                                label: transport.isPlaying ? "일시 정지" : "재생", isOn: transport.isPlaying,
                                onColor: SoriColor.positive) { session.togglePlay() }
                TransportButton(symbol: "record.circle", label: "녹음", isOn: transport.isRecording,
                                onColor: SoriColor.record) { session.toggleRecord() }
            }
            HStack(spacing: SoriSpacing.xxs) {
                TransportButton(symbol: "repeat", label: "사이클", isOn: transport.isCycleEnabled) { session.toggleCycle() }
                TransportButton(symbol: "arrow.right.to.line", label: "펀치 녹음 (⌥ 드래그로 눈금자에 구간 지정)",
                                isOn: session.ui.punch.isEnabled, onColor: SoriColor.record) { session.togglePunch() }
                TransportButton(symbol: "metronome", label: "메트로놈", isOn: transport.isMetronomeOn) { session.toggleMetronome() }
            }
        }
    }

    private var positionDisplay: some View {
        let ui = session.ui
        let project = session.store.project
        let countingIn = transport.isCountingIn
        let text = countingIn ? "카운트인"
            : ui.showsClockTime
            ? TimeFormat.clock(seconds: project.seconds(at: transport.position))
            : MusicalPosition(tick: transport.position, project: project).formatted
        let caption = countingIn ? "\(project.countInBars)마디 후 녹음" : (ui.showsClockTime ? "분:초" : "마디.박.틱")
        return Button { ui.showsClockTime.toggle() } label: {
            VStack(spacing: 0) {
                Text(text)
                    .font(SoriFont.titleNumber)
                    .foregroundStyle(transport.isRecording || countingIn ? SoriColor.record : SoriColor.text)
                Text(caption)
                    .font(.system(size: 9))
                    .foregroundStyle(SoriColor.secondaryText)
            }
            .frame(width: 118)
            .padding(.vertical, SoriSpacing.xxs)
            .background(RoundedRectangle(cornerRadius: SoriRadius.medium).fill(SoriColor.background))
            .overlay(RoundedRectangle(cornerRadius: SoriRadius.medium)
                .strokeBorder(SoriColor.record, lineWidth: countingIn ? 1 : 0))
        }
        .buttonStyle(.plain)
        .help("눌러서 마디/시간 표시 전환")
        .accessibilityLabel("재생 위치")
        .accessibilityValue(text)
        .accessibilityHint("눌러서 마디 표시와 시간 표시를 전환합니다")
    }
}

/// Square SF Symbol button with a designed on/hover/pressed state.
struct TransportButton: View {
    let symbol: String
    let label: String
    let isOn: Bool
    var onColor: Color = SoriColor.accent
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 26)
                .foregroundStyle(isOn ? onColor : SoriColor.text)
                .background(
                    RoundedRectangle(cornerRadius: SoriRadius.medium)
                        .fill(isOn ? onColor.opacity(0.16) : (isHovering ? SoriColor.divider : .clear))
                )
        }
        .buttonStyle(PressScaleStyle())
        .onHover { isHovering = $0 }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "켬" : "끔")
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

private struct ProjectNameField: View {
    let store: ProjectStore
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("프로젝트 이름", text: $draft)
            .textFieldStyle(.plain)
            .font(SoriFont.title)
            .foregroundStyle(SoriColor.text)
            .focused($focused)
            .onSubmit(commit)
            .onChange(of: focused) { _, f in if !f { commit() } }
            .onAppear { draft = store.project.name }
            .onChange(of: store.project.name) { _, n in if !focused { draft = n } }
            .accessibilityLabel("프로젝트 이름")
    }

    private func commit() {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { draft = store.project.name; return }
        guard name != store.project.name else { return }
        store.apply("Rename Project") { $0.name = name }
    }
}

/// BPM field with stepper, and a time-signature menu.
private struct TempoControls: View {
    let store: ProjectStore
    @State private var bpmDraft: Double = 120
    @FocusState private var focused: Bool

    private static let numerators = Array(1...12)
    private static let denominators = [2, 4, 8, 16]

    var body: some View {
        HStack(spacing: SoriSpacing.s) {
            HStack(spacing: SoriSpacing.xxs) {
                TextField("BPM", value: $bpmDraft, format: .number.precision(.fractionLength(0...2)))
                    .textFieldStyle(.plain)
                    .font(SoriFont.labelNumber)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 52)
                    .focused($focused)
                    .onSubmit { store.setTempo(bpmDraft) }
                    .onChange(of: focused) { _, f in if !f { store.setTempo(bpmDraft) } }
                    .accessibilityLabel("템포 (BPM)")
                Text("BPM").font(SoriFont.caption).foregroundStyle(SoriColor.secondaryText).fixedSize()
                Stepper("템포", value: Binding(get: { store.project.tempoBPM }, set: { store.setTempo($0.rounded()) }),
                        in: 20...300, step: 1)
                    .labelsHidden()
                    .controlSize(.mini)
                    .accessibilityLabel("템포 조절")
            }
            .onAppear { bpmDraft = store.project.tempoBPM }
            .onChange(of: store.project.tempoBPM) { _, v in bpmDraft = v }

            Menu {
                Section("분자") {
                    ForEach(Self.numerators, id: \.self) { n in
                        Button("\(n)") { setSignature(numerator: n) }
                    }
                }
                Section("분모") {
                    ForEach(Self.denominators, id: \.self) { d in
                        Button("\(d)") { setSignature(denominator: d) }
                    }
                }
            } label: {
                Text("\(store.project.timeSignature.numerator)/\(store.project.timeSignature.denominator)")
                    .font(SoriFont.labelNumber)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("박자")
            .accessibilityValue("\(store.project.timeSignature.numerator)분의 \(store.project.timeSignature.denominator)")
        }
    }

    private func setSignature(numerator: Int? = nil, denominator: Int? = nil) {
        var ts = store.project.timeSignature
        if let numerator { ts.numerator = numerator }
        if let denominator { ts.denominator = denominator }
        store.setTimeSignature(ts)
    }
}
