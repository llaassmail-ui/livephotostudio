import Foundation

/// The clip defaults that decide what a saved Live Photo actually plays back.
///
/// iOS Live Photos are designed around roughly three seconds and are played as a short
/// window around the still frame, so a longer clip is not seen in full. These rules used to
/// live as literals inside the editor view; keeping them here makes them testable and
/// gives the UI one place to ask.
struct ClipDefaults {
    /// Clip length selected when the imported video is longer than this.
    static let standardClip: Double = 3

    /// Above this output length the editor warns that iOS may only play part of the clip.
    static let platformWindow: Double = 3.2

    /// Initial source length for a freshly loaded asset.
    static func initialLength(sourceDuration: Double) -> Double {
        guard sourceDuration.isFinite, sourceDuration > 0 else { return 0 }
        return min(sourceDuration, standardClip)
    }

    /// Output time to park the still frame: the middle of the clip, which is what makes the
    /// played window feel complete. Clamped to frames that exist in the encoded file.
    static func centeredStill(outputDuration: Double,
                              frameDuration: Double = ComposedVideoPolicy.frameDuration) -> Double {
        guard outputDuration.isFinite, outputDuration > 0 else { return 0 }
        let safeFrame = frameDuration.isFinite && frameDuration > 0
            ? frameDuration
            : ComposedVideoPolicy.frameDuration
        let limit = max(0, outputDuration - safeFrame)
        let middle = outputDuration / 2 - safeFrame / 2
        return min(max(0, middle), limit)
    }

    /// True when the clip is long enough that iOS may play only a portion of it.
    static func exceedsPlatformWindow(_ outputDuration: Double) -> Bool {
        outputDuration.isFinite && outputDuration > platformWindow
    }
}
