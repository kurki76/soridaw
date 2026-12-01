import Foundation

// Fade bookkeeping for audio regions (contract v2 `fadeInSeconds` / `fadeOutSeconds`).
// Invariant kept by every ProjectStore edit: both fades ≥ 0 and their sum ≤ region length in seconds.

/// Which edge of a region an edit moved; decides which fade gives way when the region shrinks.
enum RegionEdge {
    case leading, trailing
}

extension Region {
    /// True for audio content (fades only apply to audio regions).
    var isAudio: Bool { content.isAudio }

    /// Length in seconds on the project's tempo map.
    func durationSeconds(in project: Project) -> Double { project.seconds(from: start, to: end) }

    /// Fades made valid for `duration` seconds: negative or non-finite values become 0 and, when
    /// the sum is too long, proportionally scaled so they fit exactly.
    static func normalizedFades(fadeIn: Double, fadeOut: Double, duration: Double) -> (fadeIn: Double, fadeOut: Double) {
        let fi = fadeIn.isFinite ? max(fadeIn, 0) : 0
        let fo = fadeOut.isFinite ? max(fadeOut, 0) : 0
        let d = duration.isNaN ? 0 : max(duration, 0)
        guard fi + fo > d else { return (fi, fo) }
        guard fi + fo > 0 else { return (0, 0) }
        let scale = d / (fi + fo)
        return (fi * scale, fo * scale)
    }

    /// Copy whose fades fit the region's current length. When `moved` names the edge an edit
    /// changed, the fade on that edge gives way first (left trim shortens the fade-in, right trim
    /// the fade-out); otherwise both shrink proportionally. Non-audio regions lose any fades.
    func clampingFades(in project: Project, moved: RegionEdge? = nil) -> Region {
        var r = self
        guard isAudio else {
            r.fadeInSeconds = 0; r.fadeOutSeconds = 0
            return r
        }
        let duration = durationSeconds(in: project)
        var (fi, fo) = Self.normalizedFades(fadeIn: fadeInSeconds, fadeOut: fadeOutSeconds, duration: .infinity)
        if fi + fo > duration {
            switch moved {
            case .leading:
                fo = min(fo, duration); fi = max(0, duration - fo)
            case .trailing:
                fi = min(fi, duration); fo = max(0, duration - fi)
            case nil:
                (fi, fo) = Self.normalizedFades(fadeIn: fi, fadeOut: fo, duration: duration)
            }
        }
        r.fadeInSeconds = fi
        r.fadeOutSeconds = fo
        return r
    }
}
