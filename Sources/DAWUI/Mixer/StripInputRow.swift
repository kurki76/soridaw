import DAWCore
import SwiftUI

/// Input state on a record-armed audio strip: the input channels and a monitoring toggle.
/// Every strip reserves the row's height so faders stay aligned whether it shows or not.
struct StripInputRow: View {
    let track: Track
    let onToggleMonitoring: () -> Void

    static let height: CGFloat = 20

    @Environment(\.colorScheme) private var scheme

    /// Shown only for record-armed audio tracks.
    static func isShown(for track: Track) -> Bool {
        track.kind == .audio && track.isRecordArmed
    }

    var body: some View {
        Group {
            if Self.isShown(for: track) {
                HStack(spacing: 3) {
                    Text(InputChannels.label(track.input))
                        .font(SoriFont.caption.monospacedDigit())
                        .foregroundStyle(SoriColor.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("\(track.name) \(InputChannels.label(track.input))")
                    monitorButton
                }
            } else {
                Color.clear
            }
        }
        .frame(height: Self.height)
    }

    private var monitorButton: some View {
        let isOn = track.isInputMonitored
        return Button(action: onToggleMonitoring) {
            HStack(spacing: 2) {
                Image(systemName: "ear")
                    .font(.system(size: 9, weight: .semibold))
                Text(isOn ? "켬" : "끔")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(isOn ? SoriColor.background : SoriColor.secondaryText)
            .padding(.horizontal, 4)
            .frame(height: 16)
            .background(isOn ? SoriColor.positive : ThemePalette(scheme).well,
                        in: RoundedRectangle(cornerRadius: SoriRadius.small))
            .overlay(RoundedRectangle(cornerRadius: SoriRadius.small)
                .stroke(isOn ? SoriColor.positive : SoriColor.divider))
        }
        .buttonStyle(.plain)
        .help(isOn ? "입력 모니터링 끄기" : "입력 모니터링 켜기")
        .accessibilityLabel("\(track.name) 입력 모니터링")
        .accessibilityValue(isOn ? "켜짐" : "꺼짐")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
