import Foundation

/// Pure frame-timing math for animated GIF overlays.
///
/// Lives outside the renderer so it can be compiled and exercised on Linux, where
/// ImageIO and CoreAnimation do not exist. The renderer supplies decoded frame delays
/// and uses the returned normalized key times verbatim.
struct GIFTiming {
    enum TimingError: LocalizedError, Equatable {
        case emptyAnimation
        case nonPositiveTotalDuration
        var errorDescription: String? {
            switch self {
            case .emptyAnimation: return "GIF 没有可用帧"
            case .nonPositiveTotalDuration: return "GIF 帧延迟全部无效"
            }
        }
    }

    /// Normalized durations used to sanitize decoded delays.
    static let fallbackDelay: Double = 0.1

    /// Replaces missing, non-finite, zero or negative delays with a usable default so a
    /// malformed GIF still animates instead of collapsing to one frame or dividing by zero.
    static func sanitizedDelays(_ raw: [Double]) -> [Double] {
        raw.map { value in
            (value.isFinite && value > 0) ? value : fallbackDelay
        }
    }

    /// Cumulative key times in `0...1` for `CAKeyframeAnimation`, one per frame plus a final
    /// `1.0` entry. The caller must append the last frame again so `values.count` matches.
    ///
    /// A delay that rounds to zero would produce a repeated key time, which CoreAnimation
    /// treats as invalid, so cumulative positions are forced to strictly increase.
    static func keyTimes(delays: [Double]) throws -> [Double] {
        guard !delays.isEmpty else { throw TimingError.emptyAnimation }
        let cleaned = sanitizedDelays(delays)
        let total = cleaned.reduce(0, +)
        guard total.isFinite, total > 0 else { throw TimingError.nonPositiveTotalDuration }

        var times: [Double] = []
        times.reserveCapacity(cleaned.count + 1)
        var elapsed = 0.0
        var previous = -1.0
        for delay in cleaned {
            var position = elapsed / total
            if position <= previous { position = previous + .ulpOfOne }
            position = min(max(position, 0), 1)
            times.append(position)
            previous = position
            elapsed += delay
        }
        times.append(1)
        return times
    }
}
