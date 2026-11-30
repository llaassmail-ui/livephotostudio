import Foundation

/// Single source of truth for the trim/cover ranges the editor exposes.
///
/// The UI must never offer a combination the engine later rejects, so every bound is
/// derived here and `MediaTiming` is the authority that validates it. Keeping this pure
/// Foundation lets the guarantee be tested off-device.
struct TimingBounds: Equatable {
    let sourceDuration: Double
    let speed: Double

    /// Smallest clip the UI should allow (one frame at 30 fps keeps a cover frame valid).
    static let minimumLength: Double = 1.0 / 30
    static let maximumOutput: Double = 15

    init(sourceDuration: Double, speed: Double) throws {
        guard sourceDuration.isFinite, sourceDuration > Self.minimumLength else {
            throw MediaTiming.ValidationError.invalidDuration
        }
        guard [0.5, 1, 1.5, 2].contains(speed) else {
            throw MediaTiming.ValidationError.unsupportedSpeed
        }
        self.sourceDuration = sourceDuration
        self.speed = speed
    }

    /// Latest trim start that still leaves a legal clip behind it.
    var maxStart: Double { max(0, sourceDuration - Self.minimumLength) }

    /// Longest source clip whose OUTPUT stays within the 15 s product limit.
    var maxLength: Double { min(sourceDuration, Self.maximumOutput * speed) }

    /// Longest source clip usable from `start`.
    func maxLength(from start: Double) -> Double {
        min(maxLength, max(0, sourceDuration - start))
    }

    /// Longest source clip usable from `start` that the engine will accept.
    /// The epsilon mirrors `MediaTiming`'s inclusive upper bound so the slider can sit
    /// exactly at full length without the export failing on a rounding difference.
    func usableLength(from start: Double) throws -> Double {
        let limit = maxLength(from: start)
        // Round down to a microsecond so float error cannot push us past the bound.
        let rounded = (limit * 1_000_000).rounded(.down) / 1_000_000
        _ = try MediaTiming(sourceDuration: sourceDuration, start: start, duration: rounded, speed: speed)
        return rounded
    }

    /// Longest legal cover time on the OUTPUT timeline.
    func maxCover(for length: Double) throws -> Double {
        let timing = try MediaTiming(sourceDuration: sourceDuration, start: 0, duration: length, speed: speed)
        return try timing.clampedCoverTime(.greatestFiniteMagnitude)
    }
}
