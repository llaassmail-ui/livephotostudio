import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers

/// Historical filename retained for project compatibility. Native PHPicker replaces
/// ZLPhotoBrowser: no unverified third-party API or library access permission is needed.
struct ZLPhotoPickerWrapper: UIViewControllerRepresentable {
    enum PickMode { case videoOnly, livePhotoOnly }
    let mode: PickMode
    let onResult: (Result<URL?, Error>) -> Void
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.selectionLimit = 1
        config.filter = mode == .videoOnly ? .videos : .livePhotos
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: ZLPhotoPickerWrapper
        init(parent: ZLPhotoPickerWrapper) { self.parent = parent }

        func finish(_ result: Result<URL?, Error>) {
            DispatchQueue.main.async { self.parent.onResult(result) }
        }

        /// The paired-video helpers work with a non-optional URL (a Live Photo has one),
        /// while `finish` takes `URL?` so cancellation can be reported as `.success(nil)`.
        /// Bridging here keeps every call site explicit instead of relying on optional
        /// promotion, which the Swift compiler rejects in generic `Result` parameters.
        func finishURL(_ outcome: Result<URL, Error>) {
            switch outcome {
            case .success(let url): finish(.success(url))
            case .failure(let error): finish(.failure(error))
            }
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let result = results.first, let provider = results.first?.itemProvider else {
                finish(.success(nil)); return
            }
            if parent.mode == .videoOnly {
                copyVideo(from: provider)
            } else {
                importLivePhoto(result: result, provider: provider)
            }
        }

        private func copyVideo(from provider: NSItemProvider) {
            provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, error in
                guard let url else {
                    self.finish(.failure(error ?? Self.failure("无法读取视频，请联网重试 iCloud 下载。")))
                    return
                }
                let name = "import-\(UUID().uuidString).\(url.pathExtension.isEmpty ? "mov" : url.pathExtension)"
                let target = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                do {
                    try FileManager.default.copyItem(at: url, to: target)
                    self.finish(.success(target))
                } catch {
                    self.finish(.failure(error))
                }
            }
        }

        /// Preferred: resolve the Photos asset by identifier and copy its paired video.
        /// This uses documented API and does not rely on the item provider vending a
        /// PHLivePhoto object, which it is not required to do.
        private func importLivePhoto(result: PHPickerResult, provider: NSItemProvider) {
            // fetchAssets/by-identifier requires photo-library READ access. With only the
            // add-only permission the app deliberately asks for, this would return nothing,
            // so check first instead of silently failing into the fallback.
            let readStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            let canReadLibrary = readStatus == .authorized || readStatus == .limited
            if !canReadLibrary, readStatus == .notDetermined {
                // First run: ask once so the documented asset path can be used.
                PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in
                    self.importLivePhotoAfterAuthorization(result: result, provider: provider)
                }
                return
            }
            if canReadLibrary,
               let identifier = result.assetIdentifier,
               let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject {
                writePairedVideo(of: asset) { outcome in
                    switch outcome {
                    case .success(let url):
                        self.finish(.success(url))
                    case .failure:
                        // Identifier route failed (for example a limited-access item);
                        // fall back to the provider's live photo object when offered.
                        if provider.canLoadObject(ofClass: PHLivePhoto.self) {
                            self.loadLivePhotoObject(from: provider, fallbackError: outcome)
                        } else {
                            self.finishURL(outcome)
                        }
                    }
                }
                return
            }
            guard provider.canLoadObject(ofClass: PHLivePhoto.self) else {
                finish(.failure(Self.failure("读取实况照片需要相册访问权限。请到系统设置 → 本应用 → 照片中允许访问，然后重新选择。")))
                return
            }
            loadLivePhotoObject(from: provider, fallbackError: .failure(Self.failure("无法读取实况照片的动态部分，请重试。")))
        }

        private func importLivePhotoAfterAuthorization(result: PHPickerResult, provider: NSItemProvider) {
            DispatchQueue.main.async { self.importLivePhoto(result: result, provider: provider) }
        }

        /// Ask for library read access BEFORE presenting the picker.
        ///
        /// `PHPickerResult.assetIdentifier` is only populated when the app already holds
        /// read access, so presenting the picker first leaves the identifier nil and the
        /// import silently degrades to the video-only fallback on the very first run.
        static func prepareLivePhotoAccess(_ completion: @escaping (Bool) -> Void) {
            let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            switch status {
            case .authorized, .limited:
                completion(true)
            case .notDetermined:
                PHPhotoLibrary.requestAuthorization(for: .readWrite) { newStatus in
                    let granted = newStatus == .authorized || newStatus == .limited
                    DispatchQueue.main.async { completion(granted) }
                }
            default:
                completion(false)
            }
        }

        private func writePairedVideo(of asset: PHAsset, completion: @escaping (Result<URL, Error>) -> Void) {
            guard let resource = PHAssetResource.assetResources(for: asset)
                .first(where: { $0.type == .pairedVideo || $0.type == .fullSizePairedVideo }) else {
                completion(.failure(Self.failure("这张照片没有动态片段，可能不是实况照片。")))
                return
            }
            let target = FileManager.default.temporaryDirectory
                .appendingPathComponent("live-import-\(UUID().uuidString).mov")
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            PHAssetResourceManager.default().writeData(for: resource, toFile: target, options: options) { error in
                if let error {
                    try? FileManager.default.removeItem(at: target)
                    completion(.failure(error))
                } else {
                    completion(.success(target))
                }
            }
        }

        private func loadLivePhotoObject(from provider: NSItemProvider, fallbackError: Result<URL, Error>) {
            provider.loadObject(ofClass: PHLivePhoto.self) { object, error in
                // Split into separate statements: one combined guard made the type checker
                // give up ("unable to type-check this expression in reasonable time").
                guard let photo = object as? PHLivePhoto else {
                    if let error { self.finish(.failure(error)) } else { self.finishURL(fallbackError) }
                    return
                }
                let resources: [PHAssetResource] = PHAssetResource.assetResources(for: photo)
                let paired: PHAssetResource? = resources.first(where: { (item: PHAssetResource) -> Bool in
                    item.type == .pairedVideo || item.type == .fullSizePairedVideo
                })
                guard let resource = paired else {
                    if let error { self.finish(.failure(error)) } else { self.finishURL(fallbackError) }
                    return
                }
                let target = FileManager.default.temporaryDirectory
                    .appendingPathComponent("live-import-\(UUID().uuidString).mov")
                let options = PHAssetResourceRequestOptions()
                options.isNetworkAccessAllowed = true
                PHAssetResourceManager.default().writeData(for: resource, toFile: target, options: options) { error in
                    if let error {
                        try? FileManager.default.removeItem(at: target)
                        self.finish(.failure(error))
                    } else {
                        self.finish(.success(target))
                    }
                }
            }
        }

        static func failure(_ text: String) -> Error {
            NSError(domain: "StudioPicker", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
        }
    }
}
