import Foundation

/// What the app can honestly say after saving, including the numbers read back from Photos.
///
/// "Saved" is not enough information: a Live Photo whose paired video is shorter than the
/// composition looks fine in the library yet plays for a second. Reporting both the composed
/// length and the length Photos actually stored turns that into a measurable fact instead of
/// a guess. Formatting lives here so it can be unit-tested without a photo library.
struct LivePhotoSaveReport: Equatable {
    let outcome: LivePhotoSaveOutcome
    /// Duration of the composed movie handed to Photos, in seconds.
    let composedSeconds: Double?
    /// Duration of the paired video as Photos stored it, when it could be read back.
    let storedSeconds: Double?
    /// Where the still-image-time marker was written, on the composed timeline.
    let markerSeconds: Double?

    init(outcome: LivePhotoSaveOutcome,
         composedSeconds: Double? = nil,
         storedSeconds: Double? = nil,
         markerSeconds: Double? = nil) {
        self.outcome = outcome
        self.composedSeconds = composedSeconds
        self.storedSeconds = storedSeconds
        self.markerSeconds = markerSeconds
    }

    /// User-facing text: the classification plus measured durations.
    var message: String {
        var text = outcome.message
        let details = measurementSummary
        if details.isEmpty == false { text += "｜" + details }
        return text
    }

    /// Compact "成片 10.00 秒 → 相册 1.02 秒" style line. Empty when nothing was measured.
    var measurementSummary: String {
        var parts: [String] = []
        if let composed = Self.usable(composedSeconds) {
            parts.append(String(format: "成片 %.2f 秒", composed))
        }
        if let stored = Self.usable(storedSeconds) {
            parts.append(String(format: "相册实测 %.2f 秒", stored))
        } else if outcome == .confirmedLivePhoto {
            parts.append("相册时长未能读取")
        }
        if let marker = Self.usable(markerSeconds) {
            parts.append(String(format: "封面标记 %.2f 秒", marker))
        }
        return parts.joined(separator: " · ")
    }

    /// True when Photos stored a video noticeably shorter than what was composed, which
    /// means the Live Photo will play less than the user built.
    var isTruncated: Bool {
        guard let composed = Self.usable(composedSeconds),
              let stored = Self.usable(storedSeconds) else { return false }
        return stored + 0.2 < composed
    }

    private static func usable(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }
}
