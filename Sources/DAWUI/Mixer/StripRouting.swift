import AppKit
import DAWCore
import SwiftUI

/// Pure helpers for the send / output controls.
enum RoutingText {
    static let masterName = "마스터"

    static func outputName(_ busID: UUID?, buses: [Bus]) -> String {
        guard let busID else { return masterName }
        return buses.first { $0.id == busID }?.name ?? masterName
    }

    /// Buses a track does not send to yet, in project order.
    static func availableSendBuses(for track: Track, buses: [Bus]) -> [Bus] {
        let used = Set(track.sends.map(\.busID))
        return buses.filter { !used.contains($0.id) }
    }

    static func modeName(_ mode: AutomationMode) -> String {
        switch mode {
        case .off: return "끔"
        case .read: return "읽기"
        case .touch: return "터치"
        case .latch: return "래치"
        }
    }

    static func modeSymbol(_ mode: AutomationMode) -> String {
        switch mode {
        case .off: return "circle.slash"
        case .read: return "play.circle"
        case .touch: return "hand.point.up.left"
        case .latch: return "pin"
        }
    }
}

/// Compact automation mode menu shared by track and bus strips.
struct AutomationModeMenu: View {
    let mode: AutomationMode
    let ownerName: String
    let onSelect: (AutomationMode) -> Void

    var body: some View {
        Menu {
            ForEach(AutomationMode.allCases, id: \.self) { m in
                Button {
                    onSelect(m)
                } label: {
                    Label(RoutingText.modeName(m), systemImage: m == mode ? "checkmark" : RoutingText.modeSymbol(m))
                }
            }
        } label: {
            Label(RoutingText.modeName(mode), systemImage: RoutingText.modeSymbol(mode))
                .font(SoriFont.caption)
                .foregroundStyle(AutomationValue.writes(mode) ? SoriColor.record : SoriColor.secondaryText)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("오토메이션 모드: \(RoutingText.modeName(mode)) · 읽기/터치/래치는 재생 중 레인 값을 따라가고, 터치/래치는 페이더·팬·센드·이펙트 움직임을 기록")
        .accessibilityLabel("\(ownerName) 오토메이션 모드")
        .accessibilityValue(RoutingText.modeName(mode))
    }
}

/// Track output selector (master or a bus).
struct OutputMenu: View {
    let track: Track
    let buses: [Bus]
    let onSelect: (UUID?) -> Void

    var body: some View {
        Menu {
            Button(RoutingText.masterName) { onSelect(nil) }
            if !buses.isEmpty { Divider() }
            ForEach(buses) { bus in
                Button(bus.name) { onSelect(bus.id) }
            }
        } label: {
            Label(RoutingText.outputName(track.outputBusID, buses: buses), systemImage: "arrow.turn.down.right")
                .font(SoriFont.caption)
                .foregroundStyle(track.outputBusID == nil ? SoriColor.secondaryText : SoriColor.accent)
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("출력")
        .accessibilityLabel("\(track.name) 출력")
        .accessibilityValue(RoutingText.outputName(track.outputBusID, buses: buses))
    }
}

/// A track's sends: one row per send (pre/post, bus name, level knob) and an add menu.
struct SendsView: View {
    let track: Track
    let buses: [Bus]
    let store: ProjectStore
    let engine: any AudioEngineControlling

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 2) {
            ForEach(track.sends) { send in row(send) }
            addMenu
        }
    }

    private func row(_ send: Send) -> some View {
        let name = RoutingText.outputName(send.busID, buses: buses)
        return HStack(spacing: 3) {
            Button {
                store.setSend(trackID: track.id, sendID: send.id, preFader: !send.isPreFader)
            } label: {
                Text(send.isPreFader ? "PRE" : "PST")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(send.isPreFader ? SoriColor.background : SoriColor.secondaryText)
                    .frame(width: 22, height: 14)
                    .background(send.isPreFader ? SoriColor.accent : ThemePalette(scheme).well,
                                in: RoundedRectangle(cornerRadius: 2))
            }
            .buttonStyle(.plain)
            .help(send.isPreFader ? "프리 페이더 (클릭해 포스트로)" : "포스트 페이더 (클릭해 프리로)")
            .accessibilityLabel("\(track.name) \(name) 센드 프리 페이더")
            .accessibilityValue(send.isPreFader ? "켜짐" : "꺼짐")

            Text(name)
                .font(SoriFont.caption)
                .foregroundStyle(SoriColor.text)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            MixerAutomatedValue(engine: engine, lanes: track.automation, target: .sendLevel(send.id),
                                mode: track.automationMode, staticValue: send.level,
                                denormalize: AutomationValue.gain(fromNormalized:)) { level, _ in
                SendKnob(level: level, label: "\(track.name) \(name) 센드", edit: sendEdit(send))
            }
        }
        .frame(height: 20)
        .contextMenu {
            Menu("보낼 버스") {
                ForEach(buses) { bus in
                    Button(bus.name) { store.setSendBus(trackID: track.id, sendID: send.id, busID: bus.id) }
                        .disabled(track.sends.contains { $0.busID == bus.id })
                }
            }
            Button(send.isPreFader ? "포스트 페이더로" : "프리 페이더로") {
                store.setSend(trackID: track.id, sendID: send.id, preFader: !send.isPreFader)
            }
            Divider()
            Button("센드 삭제", role: .destructive) { store.removeSend(trackID: track.id, sendID: send.id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "센드 삭제") { store.removeSend(trackID: track.id, sendID: send.id) }
    }

    private func sendEdit(_ send: Send) -> LiveEdit<Double> {
        MixerAutomationEdits.sendLevel(store: store, engine: engine, track: track, sendID: send.id)
    }

    @ViewBuilder
    private var addMenu: some View {
        let available = RoutingText.availableSendBuses(for: track, buses: buses)
        if !available.isEmpty {
            Menu {
                ForEach(available) { bus in
                    Button(bus.name) { store.addSend(trackID: track.id, busID: bus.id) }
                }
            } label: {
                Label("센드", systemImage: "plus")
                    .font(SoriFont.caption)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(height: 16)
            .accessibilityLabel("\(track.name) 센드 추가")
        }
    }
}

/// Small rotary knob for a send level (linear 0...2, drawn in dB like the fader).
/// Vertical drag edits live (one undo step); double-click returns to 0 dB; ⌥-drag is fine.
struct SendKnob: View {
    let level: Double
    let label: String
    let edit: LiveEdit<Double>

    @GestureState private var drag: LiveDrag?
    @Environment(\.colorScheme) private var scheme

    static let size: CGFloat = 18
    private static let dragRange: CGFloat = 120
    private static let fineFactor: Double = 0.25
    private static let sweep: Double = 270

    private var position: Double { drag?.value ?? MixerMath.faderPosition(forGain: level) }

    var body: some View {
        let palette = ThemePalette(scheme)
        Canvas { ctx, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 2
            let start = Angle.degrees(135)
            let end = Angle.degrees(135 + Self.sweep * position)
            var track = Path()
            track.addArc(center: center, radius: radius, startAngle: start,
                         endAngle: .degrees(135 + Self.sweep), clockwise: false)
            ctx.stroke(track, with: .color(palette.well), lineWidth: 3)
            var arc = Path()
            arc.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
            ctx.stroke(arc, with: .color(palette.accent), lineWidth: 3)
            var pointer = Path()
            pointer.move(to: center)
            pointer.addLine(to: CGPoint(x: center.x + cos(end.radians) * radius,
                                        y: center.y + sin(end.radians) * radius))
            ctx.stroke(pointer, with: .color(palette.text), lineWidth: 1.5)
        }
        .frame(width: Self.size, height: Self.size)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .updating($drag) { v, state, _ in
                    let origin = state?.origin ?? MixerMath.faderPosition(forGain: level)
                    let factor = NSEvent.modifierFlags.contains(.option) ? Self.fineFactor : 1
                    let delta = -Double(v.translation.height / Self.dragRange) * factor
                    state = LiveDrag(origin: origin, value: min(1, max(0, origin + delta)))
                }
        )
        .onChange(of: drag) { old, new in
            edit.follow(from: old.map { MixerMath.gain(forFaderPosition: $0.value) },
                        to: new.map { MixerMath.gain(forFaderPosition: $0.value) })
        }
        .onTapGesture(count: 2) { edit.commit(1) }
        .help("센드 \(MixerMath.formatGain(level)) dB · 더블클릭하면 0 dB")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(MixerMath.formatGain(level)) dB")
        .accessibilityAdjustableAction { direction in
            let db = MixerMath.gainToDB(level)
            let base = db.isFinite ? db : MixerMath.floorDB
            edit.commit(min(MixerMath.maxGain, MixerMath.dbToGain(base + (direction == .increment ? 1 : -1))))
        }
    }
}
