import DAWCore
import Foundation

/// One entry of the audio track input picker.
struct InputChannelOption: Hashable, Identifiable {
    let input: TrackInput
    let label: String
    /// false when the channel does not exist on the current device (kept so the picker can show it).
    let isAvailable: Bool
    var id: TrackInput { input }
}

/// The device the input picker lists channels for.
struct InputDeviceInfo: Equatable {
    /// nil = no device information (the engine reports no devices).
    let name: String?
    let channelCount: Int
    var isKnown: Bool { name != nil }
}

/// Builds the input channel list for an audio track from the engine's device information.
enum InputChannels {
    /// Channels offered when the engine reports no usable device (1–2, i.e. a stereo pair).
    static let fallbackChannelCount = 2

    /// The selected device, or the first device when following the system default (nil id).
    /// Unknown id, empty list or a device without inputs → fallback with `name == nil`.
    static func device(in devices: [AudioInputDevice], selectedID: String?) -> InputDeviceInfo {
        let match = selectedID.map { id in devices.first { $0.id == id } } ?? devices.first
        guard let device = match, device.channelCount > 0 else {
            return InputDeviceInfo(name: nil, channelCount: fallbackChannelCount)
        }
        return InputDeviceInfo(name: device.name, channelCount: device.channelCount)
    }

    /// "입력 3" (mono) or "입력 3–4" (stereo); channels are shown 1-based.
    static func label(_ input: TrackInput) -> String {
        let first = input.firstChannel + 1
        return input.isStereo ? "입력 \(first)–\(first + 1)" : "입력 \(first)"
    }

    /// Mono: every channel. Stereo: consecutive pairs 1–2, 3–4, … (a trailing odd channel is left out).
    static func options(channelCount: Int, isStereo: Bool) -> [InputChannelOption] {
        let count = max(channelCount, 0)
        let firsts = isStereo ? Array(stride(from: 0, to: count - 1, by: 2)) : Array(0..<count)
        return firsts.map { first in
            let input = TrackInput(firstChannel: first, isStereo: isStereo)
            return InputChannelOption(input: input, label: label(input), isAvailable: true)
        }
    }

    /// `options` plus the track's current input when the device does not offer it
    /// (out-of-range channel, or a stereo pair starting on an even channel index).
    static func options(for current: TrackInput, channelCount: Int) -> [InputChannelOption] {
        let list = options(channelCount: channelCount, isStereo: current.isStereo)
        guard !list.contains(where: { $0.input == current }) else { return list }
        let missing = InputChannelOption(input: current, label: label(current) + " (장치에 없음)", isAvailable: false)
        return list + [missing]
    }

    /// Stereo needs at least two channels.
    static func canUseStereo(channelCount: Int) -> Bool { channelCount >= 2 }

    /// Input after flipping mono/stereo: keeps the first channel when it is still valid,
    /// otherwise snaps to the pair/channel that contains it (clamped to the device).
    static func toggledStereo(_ input: TrackInput, channelCount: Int) -> TrackInput {
        let isStereo = !input.isStereo
        if isStereo {
            guard canUseStereo(channelCount: channelCount) else { return input }
            let pairStart = (input.firstChannel / 2) * 2
            let lastPairStart = ((channelCount - 2) / 2) * 2
            return TrackInput(firstChannel: min(pairStart, lastPairStart), isStereo: true)
        }
        let first = min(input.firstChannel, max(channelCount - 1, 0))
        return TrackInput(firstChannel: first, isStereo: false)
    }
}

/// Store edits shared by the inspector input section and the mixer strip input row.
@MainActor
enum InputEditing {
    /// Flips monitoring for an audio track (one undo step); no-op for instrument tracks.
    static func toggleMonitoring(_ store: ProjectStore, trackID: UUID) {
        guard let track = store.track(id: trackID) else { return }
        store.setInputMonitoring(id: trackID, !track.isInputMonitored)
    }

    /// Flips mono/stereo, keeping the input on channels the device has.
    static func toggleStereo(_ store: ProjectStore, trackID: UUID, channelCount: Int) {
        guard let track = store.track(id: trackID) else { return }
        store.setTrackInput(id: trackID, InputChannels.toggledStereo(track.input, channelCount: channelCount))
    }
}
