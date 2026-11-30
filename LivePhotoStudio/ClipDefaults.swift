import Foundation

/// Defaults for a freshly imported clip.
///
/// The product limit here is an OUTPUT length of 15 seconds, so the default keeps the whole
/// clip up to that cap instead of silently shortening it. How much of a saved Live Photo the
/// system actually plays back is device behaviour that must be verified on hardware; this file
/// deliberately makes no claim about it.
struct ClipDefaults {
    /// Product cap for the composed output. Kept equal to the engine's enforced limit so the
    /// editor can never offer a selection the exporter would reject.
    static let maximumClip: Double = ComposedVideoPolicy.maximumOutput

    /// Initial source length for a freshly loaded asset: everything up to the cap.
    static func initialLength(sourceDuration: Double) -> Double {
        guard sourceDuration.isFinite, sourceDuration > 0 else { return 0 }
        return min(sourceDuration, maximumClip)
    }

    /// Default still-frame time, in output seconds. The first frame is predictable and is the
    /// frame the user sees when scrubbing to the start; the cover control can move it later.
    static func initialStill(outputDuration: Double) -> Double {
        guard outputDuration.isFinite, outputDuration > 0 else { return 0 }
        return 0
    }
}
