import Foundation

// Contract v2 recording settings and audio region fades. Each call is one undo step.

extension ProjectStore {
    /// Highest count-in accepted by `setCountIn(bars:)` (matches `Project.countInBars`).
    public static let maxCountInBars = 4

    /// Sets which input channels an audio track records. Ignored for instrument tracks;
    /// a negative `firstChannel` becomes 0.
    public func setTrackInput(id: UUID, _ input: TrackInput) {
        guard track(id: id)?.kind == .audio else { return }
        var sanitized = input
        sanitized.firstChannel = max(0, input.firstChannel)
        updateTrack(id: id, actionName: "Track Input") { $0.input = sanitized }
    }

    /// Turns input monitoring on or off for an audio track. Ignored for instrument tracks.
    public func setInputMonitoring(id: UUID, _ isOn: Bool) {
        guard track(id: id)?.kind == .audio else { return }
        updateTrack(id: id, actionName: isOn ? "Monitor Input" : "Stop Monitoring Input") { $0.isInputMonitored = isOn }
    }

    /// Sets the metronome count-in before recording, clamped to 0...maxCountInBars (0 = off).
    public func setCountIn(bars: Int) {
        let clamped = min(max(bars, 0), Self.maxCountInBars)
        apply("Count-In") { $0.countInBars = clamped }
    }

    /// Sets an audio region's linear fades in seconds. Negative values become 0; when the sum
    /// exceeds the region's length in seconds both are scaled down proportionally.
    /// Ignored for MIDI regions.
    public func setRegionFades(id: UUID, fadeIn: Double, fadeOut: Double) {
        guard let r = region(id: id)?.region, r.isAudio else { return }
        let fades = Region.normalizedFades(fadeIn: fadeIn, fadeOut: fadeOut,
                                           duration: r.durationSeconds(in: project))
        mutateRegion(id: id, actionName: "Region Fades") { r in
            r.fadeInSeconds = fades.fadeIn
            r.fadeOutSeconds = fades.fadeOut
        }
    }
}
