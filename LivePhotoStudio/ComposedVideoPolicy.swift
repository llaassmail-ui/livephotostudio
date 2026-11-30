import Foundation

/// Acceptance rules applied to an already-composed video before pairing it with a still.
///
/// The 15-second target is a product limit, but an encoded file's duration is not exact:
/// `AVAssetExportSession` rounds to whole frames, so a request for exactly 15 s can come
/// back a frame or two longer. Rejecting that with a microsecond tolerance would fail a
/// legitimate export at the very last step. The tolerance is therefore one frame at 30 fps,
/// which absorbs encoder rounding without meaningfully exceeding the limit.
struct ComposedVideoPolicy {
    static let maximumOutput: Double = 15
    static let frameDuration: Double = 1.0 / 30

    /// Compiled/rounded upper bound used when validating a real file.
    static var acceptedDuration: Double { maximumOutput + frameDuration }

    enum Rejection: LocalizedError, Equatable {
        case empty
        case tooLong(Double)
        var errorDescription: String? {
            switch self {
            case .empty: return "视频时长为 0，无法生成实况照片"
            case .tooLong(let seconds):
                return String(format: "视频时长 %.2f 秒超过 15 秒上限，请缩短片段或提高倍速", seconds)
            }
        }
    }

    /// Validates a real, encoded duration. Encoder rounding within one frame is accepted.
    static func validate(_ duration: Double) throws {
        guard duration.isFinite, duration > 0 else { throw Rejection.empty }
        guard duration <= acceptedDuration else { throw Rejection.tooLong(duration) }
    }

    /// True when the duration only exceeds the target because of encoder rounding.
    static func isWithinRoundingTolerance(_ duration: Double) -> Bool {
        duration.isFinite && duration > maximumOutput && duration <= acceptedDuration
    }

    /// Cover time restricted to frames that actually exist in the encoded file.
    static func coverTime(_ requested: Double, duration: Double) -> Double {
        guard duration.isFinite, duration > 0 else { return 0 }
        let lastUsable = max(0, duration - frameDuration)
        guard requested.isFinite else { return lastUsable }
        return min(max(0, requested), lastUsable)
    }
}
