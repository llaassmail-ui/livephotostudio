import Foundation
import Photos
import AVFoundation
import UIKit
import ImageIO
import UniformTypeIdentifiers

/// Writes paired JPEG/MOV resources and submits them to Photos. Third-party recognition is not guaranteed.
final class LivePhotoMetadataBuilder {
    enum BuilderError: LocalizedError {
        case failedToLoadImage, failedToWriteImageMetadata, failedToCreateAssetWriter
        case failedToSaveToPhotoLibrary(Error?)
        case invalidMedia(String)
        var errorDescription: String? {
            switch self {
            case .failedToLoadImage: return "无法加载封面图片"
            case .failedToWriteImageMetadata: return "写入封面元数据失败"
            case .failedToCreateAssetWriter: return "无法创建媒体读写器"
            case .failedToSaveToPhotoLibrary(let e): return "保存相册失败: \(e?.localizedDescription ?? "无权限或未知错误")"
            case .invalidMedia(let s): return s
            }
        }
    }

    /// stillImageTime is in the already composed video's OUTPUT timeline. Source is never deleted.
    /// Completion is delivered once on main; paired temporary resources are removed on every exit.
    static func buildAndSaveLivePhoto(image: UIImage, videoURL: URL, stillImageTime: Double = 0,
                                      completion: @escaping (Result<LivePhotoSaveReport, Error>) -> Void) {
        let identifier = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("livephoto_\(identifier)", isDirectory: true)
        Task.detached(priority: .userInitiated) {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let jpeg = directory.appendingPathComponent("photo.jpg")
                let movie = directory.appendingPathComponent("paired.mov")
                try writeImage(image, to: jpeg, identifier: identifier)
                try await writeMovie(videoURL, to: movie, identifier: identifier, stillImageTime: stillImageTime)
                let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                guard status == .authorized || status == .limited else { throw BuilderError.failedToSaveToPhotoLibrary(nil) }
                let readStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
                let canReadLibrary = readStatus == .authorized || readStatus == .limited
                var createdIdentifier: String?
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    PHPhotoLibrary.shared().performChanges({
                        let request = PHAssetCreationRequest.forAsset()
                        request.addResource(with: .photo, fileURL: jpeg, options: nil)
                        request.addResource(with: .pairedVideo, fileURL: movie, options: nil)
                        createdIdentifier = request.placeholderForCreatedAsset?.localIdentifier
                    }, completionHandler: { success, error in
                        if success { continuation.resume() }
                        else { continuation.resume(throwing: error ?? BuilderError.failedToSaveToPhotoLibrary(nil)) }
                    })
                }
                try? FileManager.default.removeItem(at: directory)
                // Verify what Photos actually stored instead of always claiming success.
                // The report carries measured durations so the user sees numbers, not guesses.
                let composed = (try? await AVURLAsset(url: videoURL).load(.duration).seconds)
                let marker = ComposedVideoPolicy.coverTime(stillImageTime, duration: composed ?? 0)
                let report = await Self.inspect(createdIdentifier, canReadLibrary: canReadLibrary,
                                                composedSeconds: composed, markerSeconds: marker)
                DispatchQueue.main.async { completion(.success(report)) }
            } catch {
                try? FileManager.default.removeItem(at: directory)
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    /// Reads back the created asset so the app can report what Photos actually stored.
    /// Without read access the asset cannot be inspected, and the result stays honest.
    private static func inspect(_ identifier: String?, canReadLibrary: Bool,
                                composedSeconds: Double?, markerSeconds: Double?) async -> LivePhotoSaveReport {
        guard canReadLibrary else {
            return LivePhotoSaveReport(outcome: .savedUnverified,
                                       composedSeconds: composedSeconds, markerSeconds: markerSeconds)
        }
        guard let identifier,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            return LivePhotoSaveReport(outcome: .savedButNotFound,
                                       composedSeconds: composedSeconds, markerSeconds: markerSeconds)
        }
        let outcome = LivePhotoSaveOutcome.classify(canReadLibrary: true, found: true,
                                                    isLivePhoto: asset.mediaSubtypes.contains(.photoLive))
        let stored = outcome == .confirmedLivePhoto ? await storedVideoSeconds(of: asset) : nil
        return LivePhotoSaveReport(outcome: outcome, composedSeconds: composedSeconds,
                                   storedSeconds: stored, markerSeconds: markerSeconds)
    }

    /// Duration of the paired video as Photos stored it. Reading it back is the only way to
    /// tell a real long Live Photo from one the system trimmed.
    private static func storedVideoSeconds(of asset: PHAsset) async -> Double? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { (continuation: CheckedContinuation<Double?, Never>) in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                let seconds = avAsset?.duration.seconds
                continuation.resume(returning: (seconds?.isFinite ?? false) ? seconds : nil)
            }
        }
    }

    private static func writeImage(_ image: UIImage, to url: URL, identifier: String) throws {
        guard image.size.width > 0, image.size.height > 0 else { throw BuilderError.failedToLoadImage }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let normalized = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
        guard let cgImage = normalized.cgImage else { throw BuilderError.failedToLoadImage }
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw BuilderError.failedToWriteImageMetadata }
        // Apple MakerNote key 17 pairs the JPEG with QuickTime's content identifier.
        let properties: [String: Any] = [kCGImagePropertyMakerAppleDictionary as String: ["17": identifier], kCGImageDestinationLossyCompressionQuality as String: 0.95]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw BuilderError.failedToWriteImageMetadata }
    }

    private static func writeMovie(_ sourceURL: URL, to outputURL: URL, identifier: String, stillImageTime: Double) async throws {
        guard stillImageTime.isFinite else { throw BuilderError.invalidMedia("无效封面时间") }
        let asset = AVURLAsset(url: sourceURL)
        let duration = try await asset.load(.duration)
        try ComposedVideoPolicy.validate(duration.seconds)
        let videos = try await asset.loadTracks(withMediaType: .video)
        guard !videos.isEmpty else { throw BuilderError.invalidMedia("配对视频没有画面") }
        let tracks = videos + (try await asset.loadTracks(withMediaType: .audio))
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        var finished = false
        defer { if !finished { reader.cancelReading(); writer.cancelWriting() } }
        let contentID = AVMutableMetadataItem()
        contentID.identifier = .quickTimeMetadataContentIdentifier
        contentID.value = identifier as NSString
        contentID.dataType = kCMMetadataBaseDataType_UTF8 as String
        writer.metadata = [contentID]
        var pipes: [(AVAssetReaderTrackOutput, AVAssetWriterInput)] = []
        for track in tracks {
            let descriptions = try await track.load(.formatDescriptions)
            guard let hint = descriptions.first else { throw BuilderError.invalidMedia("媒体轨道格式缺失") }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            let input = AVAssetWriterInput(mediaType: track.mediaType, outputSettings: nil, sourceFormatHint: hint)
            input.expectsMediaDataInRealTime = false
            if track.mediaType == .video { input.transform = try await track.load(.preferredTransform) }
            guard reader.canAdd(output), writer.canAdd(input) else { throw BuilderError.failedToCreateAssetWriter }
            reader.add(output); writer.add(input); pipes.append((output, input))
        }
        var metadataFormat: CMFormatDescription?
        let specifications: [[String: Any]] = [[kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: "mdta/com.apple.quicktime.still-image-time", kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: kCMMetadataBaseDataType_SInt8 as String]]
        let formatStatus = CMMetadataFormatDescriptionCreateWithMetadataSpecifications(allocator: kCFAllocatorDefault, metadataType: kCMMetadataFormatType_Boxed, metadataSpecifications: specifications as CFArray, formatDescriptionOut: &metadataFormat)
        guard formatStatus == noErr, let metadataFormat else { throw BuilderError.failedToCreateAssetWriter }
        let metadataInput = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: metadataFormat)
        let adaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: metadataInput)
        guard writer.canAdd(metadataInput) else { throw BuilderError.failedToCreateAssetWriter }
        writer.add(metadataInput)
        guard writer.startWriting() else { throw writer.error ?? BuilderError.failedToCreateAssetWriter }
        writer.startSession(atSourceTime: .zero)
        guard reader.startReading() else { throw reader.error ?? BuilderError.failedToCreateAssetWriter }
        let marker = AVMutableMetadataItem()
        marker.keySpace = .quickTimeMetadata
        marker.key = "com.apple.quicktime.still-image-time" as NSString
        marker.dataType = kCMMetadataBaseDataType_SInt8 as String
        marker.value = NSNumber(value: Int8(0))
        let frameDuration = min(1.0 / 30, duration.seconds)
        let cover = ComposedVideoPolicy.coverTime(stillImageTime, duration: duration.seconds)
        let group = AVTimedMetadataGroup(items: [marker], timeRange: CMTimeRange(start: CMTime(seconds: cover, preferredTimescale: 60000), duration: CMTime(seconds: frameDuration, preferredTimescale: 60000)))
        var pending = Set(pipes.indices)
        var metadataPending = true
        let deadline = Date().addingTimeInterval(180)
        // Cooperative background pump: never block main, never wait indefinitely for writer readiness.
        while !pending.isEmpty || metadataPending {
            guard Date() < deadline else { throw BuilderError.invalidMedia("媒体封装超时") }
            guard writer.status == .writing, reader.status != .failed, reader.status != .cancelled else { throw writer.error ?? reader.error ?? BuilderError.invalidMedia("媒体封装中断") }
            var advanced = false
            if metadataPending && metadataInput.isReadyForMoreMediaData {
                guard adaptor.append(group) else { throw writer.error ?? BuilderError.invalidMedia("封面时间元数据写入失败") }
                metadataInput.markAsFinished(); metadataPending = false; advanced = true
            }
            for index in Array(pending) where pipes[index].1.isReadyForMoreMediaData {
                let (output, input) = pipes[index]
                if let sample = output.copyNextSampleBuffer() {
                    guard input.append(sample) else { throw writer.error ?? BuilderError.invalidMedia("媒体样本写入失败") }
                } else {
                    guard reader.status != .failed else { throw reader.error ?? BuilderError.invalidMedia("媒体读取失败") }
                    input.markAsFinished(); pending.remove(index)
                }
                advanced = true
            }
            if !advanced { try await Task.sleep(nanoseconds: 2_000_000) }
        }
        writer.endSession(atSourceTime: duration)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in writer.finishWriting { c.resume() } }
        guard writer.status == .completed else { throw writer.error ?? BuilderError.invalidMedia("媒体封装未完成") }
        // Verify the mux kept the audio instead of silently shipping a silent asset.
        if tracks.contains(where: { $0.mediaType == .audio }) {
            let writtenAudio = try await AVURLAsset(url: outputURL).loadTracks(withMediaType: .audio)
            if writtenAudio.isEmpty {
                throw BuilderError.invalidMedia("封装后音频丢失：请重试，或换一个带声音的素材。")
            }
        }
        finished = true
    }
}
