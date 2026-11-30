import Foundation

/// How confident the app is that the asset it just wrote is a real Live Photo.
///
/// Saving "successfully" is not the same as producing a Live Photo. A pairing mistake
/// yields an ordinary still image, and the user only discovers it after uploading. This
/// classifies the post-save check so the UI can report honestly instead of always
/// claiming success.
enum LivePhotoSaveOutcome: Equatable {
    /// Asset found in Photos and it really carries a Live Photo subtype.
    case confirmedLivePhoto
    /// Asset found, but Photos stored it as a still image (or another subtype).
    case savedAsStillImage
    /// Asset could not be inspected because library read access is unavailable.
    case savedUnverified
    /// Photos reported success but the asset could not be found afterwards.
    case savedButNotFound

    /// User-facing wording. Never claims a Live Photo unless it was actually verified.
    var message: String {
        switch self {
        case .confirmedLivePhoto:
            return "实况照片已保存到系统照片。"
        case .savedAsStillImage:
            return "已保存，但系统未识别为实况照片。请确认素材是实况照片或视频片段后重试。"
        case .savedUnverified:
            return "已保存。为确认它是否为实况照片，请到设置中允许本应用读取照片后重新导入检查。"
        case .savedButNotFound:
            return "已提交保存，但未在相册中找到新照片。请打开“照片”确认，或检查相册权限。"
        }
    }

    /// Classifies the result of the post-save inspection.
    /// - Parameters:
    ///   - canReadLibrary: whether READ access was granted, which inspection requires.
    ///   - found: whether the newly created asset could be located.
    ///   - isLivePhoto: whether the located asset reports the Live Photo subtype.
    static func classify(canReadLibrary: Bool, found: Bool, isLivePhoto: Bool) -> LivePhotoSaveOutcome {
        guard canReadLibrary else { return .savedUnverified }
        guard found else { return .savedButNotFound }
        return isLivePhoto ? .confirmedLivePhoto : .savedAsStillImage
    }
}
