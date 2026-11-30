import AVFoundation
import CoreImage
import CoreVideo
import Vision
import UIKit

/// Per-frame video renderer that puts the overlay layers BEHIND the foreground subject.
///
/// CoreAnimation can only stack layers; it cannot mask the subject back on top of text. So the
/// occlusion mode reads frames with AVAssetReader, combines them with Core Image, and writes
/// them with AVAssetWriter.
///
/// Deliberate v1 limits: 1280 px longest side, the subject mask is recomputed every few frames,
/// clips longer than 3 s are refused, and the result carries no audio. The caller surfaces those
/// limits instead of hiding them.
enum OccludedVideoRenderer {
    enum RenderError: LocalizedError, Equatable {
        case noVideoTrack
        case writerUnavailable
        case frameReadFailed
        case maskFailed
        case tooLong(Double)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "素材没有可用视频轨道"
            case .writerUnavailable: return "无法创建遮挡导出的写入器"
            case .frameReadFailed: return "写入视频帧失败"
            case .maskFailed: return "无法计算前景蒙版"
            case .tooLong(let seconds):
                return String(format: "遮挡模式暂只支持不超过 3 秒的片段（当前 %.1f 秒）", seconds)
            }
        }
    }

    /// Longest clip the occlusion pass accepts; about 90 frames keeps a phone export tolerable.
    static let maximumSeconds: Double = 3
    /// Recompute the subject mask every N output frames and reuse it in between.
    static let maskInterval = 3
    /// Output cap so per-frame Vision cost stays predictable.
    static let maximumDimension: CGFloat = 1280

    /// Renders `range` and returns the composed movie URL. The file deliberately has no audio.
    static func render(videoURL: URL, range: CMTimeRange, overlays: [OverlayLayerItem],
                       progress: ((Double) -> Void)? = nil) async throws -> URL {
        let asset = AVURLAsset(url: videoURL)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw RenderError.noVideoTrack
        }
        let seconds = range.duration.seconds
        guard seconds.isFinite, seconds > 0 else { throw RenderError.noVideoTrack }
        guard seconds <= maximumSeconds + 0.05 else { throw RenderError.tooLong(seconds) }

        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let rotated = CGRect(origin: .zero, size: natural).applying(transform)
        let sourceSize = CGSize(width: abs(rotated.width), height: abs(rotated.height))
        let canvas = fitted(sourceSize, limit: maximumDimension)

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("occluded_\(UUID().uuidString).mov")

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let videoOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ])
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw RenderError.writerUnavailable }
        reader.add(videoOutput)

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(canvas.width),
            AVVideoHeightKey: Int(canvas.height)
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: Int(canvas.width),
                kCVPixelBufferHeightKey as String: Int(canvas.height)
            ]
        )
        guard writer.canAdd(videoInput) else { throw RenderError.writerUnavailable }
        writer.add(videoInput)
        guard writer.startWriting() else { throw RenderError.writerUnavailable }
        writer.startSession(atSourceTime: .zero)
        guard reader.startReading() else { throw RenderError.frameReadFailed }

        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let clear = CIImage(color: .clear).cropped(to: CGRect(origin: .zero, size: canvas))
        var mask: CIImage?
        var index = 0
        let total = max(1, Int(seconds * 30))

        while let sample = videoOutput.copyNextSampleBuffer() {
            if reader.status == .failed || reader.status == .cancelled { break }
            while videoInput.isReadyForMoreMediaData == false {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            guard let buffer = sample.imageBuffer else { continue }
            let offset = CMTimeSubtract(sample.presentationTimeStamp, range.start)

            // One mask per few frames: cheaper, and stable enough while it is held.
            if mask == nil || index % maskInterval == 0 {
                mask = try foregroundMask(buffer)
            }
            guard let currentMask = mask else { throw RenderError.maskFailed }
            guard let destination = makeBuffer(canvas: canvas, pool: adaptor.pixelBufferPool) else {
                throw RenderError.frameReadFailed
            }

            let frame = CIImage(cvPixelBuffer: buffer)
            let overlay = overlayImage(overlays: overlays, at: offset.seconds,
                                       duration: seconds, canvas: canvas)
            // Text over the frame, then the masked subject back on top of both.
            let textOverFrame = overlay.composited(over: frame)
            let subject = frame.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: clear,
                kCIInputMaskImageKey: currentMask
            ])
            let composed = subject.composited(over: textOverFrame)
            ciContext.render(composed, to: destination, bounds: frame.extent,
                             colorSpace: CGColorSpaceCreateDeviceRGB())

            guard adaptor.append(destination, withPresentationTime: offset) else {
                throw RenderError.frameReadFailed
            }
            index += 1
            progress?(min(1, Double(index) / Double(total)))
        }

        videoInput.markAsFinished()
        reader.cancelReading()
        await finish(writer)
        guard writer.status == .completed else { throw RenderError.writerUnavailable }
        return outputURL
    }

    // MARK: - pieces

    private static func finish(_ writer: AVAssetWriter) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
    }

    private static func fitted(_ size: CGSize, limit: CGFloat) -> CGSize {
        guard size.width > 0, size.height > 0 else { return CGSize(width: 720, height: 1280) }
        let scale = min(1, limit / max(size.width, size.height))
        return CGSize(width: max(16, floor(size.width * scale)),
                      height: max(16, floor(size.height * scale)))
    }

    /// White-on-black subject matte for one frame, already scaled to the frame size.
    private static func foregroundMask(_ buffer: CVPixelBuffer) throws -> CIImage {
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let result = request.results?.first else { throw RenderError.maskFailed }
        let scaled = try result.generateScaledMaskForImage(forInstances: result.allInstances,
                                                          from: handler)
        return CIImage(cvPixelBuffer: scaled)
    }

    private static func makeBuffer(canvas: CGSize, pool: CVPixelBufferPool?) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool {
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            return buffer
        }
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: Int(canvas.width),
            kCVPixelBufferHeightKey as String: Int(canvas.height)
        ]
        CVPixelBufferCreate(nil, Int(canvas.width), Int(canvas.height),
                            kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
        return buffer
    }

    /// Draws every layer onto a transparent canvas at the given output time.
    private static func overlayImage(overlays: [OverlayLayerItem], at time: Double,
                                     duration: Double, canvas: CGSize) -> CIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            let ctx = context.cgContext
            for item in overlays {
                guard let picture = picture(of: item, at: time, canvas: canvas) else { continue }
                let centre = resolvedCenter(of: item, time: time, duration: duration)
                let bounds = CGSize(width: max(1, item.normalizedSize.width * canvas.width),
                                    height: max(1, item.normalizedSize.height * canvas.height))
                let aspect = picture.size.width > 0 ? picture.size.height / picture.size.width : 1
                var drawSize = bounds
                if drawSize.width / max(aspect, 0.0001) > drawSize.height {
                    drawSize = CGSize(width: drawSize.height / max(aspect, 0.0001), height: drawSize.height)
                } else {
                    drawSize = CGSize(width: drawSize.width, height: drawSize.width * aspect)
                }
                ctx.saveGState()
                ctx.translateBy(x: canvas.width * centre.x, y: canvas.height * centre.y)
                ctx.rotate(by: item.rotation)
                picture.draw(in: CGRect(x: -drawSize.width / 2, y: -drawSize.height / 2,
                                        width: drawSize.width, height: drawSize.height))
                ctx.restoreGState()
            }
        }
        if let ci = CIImage(image: image) { return ci }
        return CIImage(color: .clear).cropped(to: CGRect(origin: .zero, size: canvas))
    }

    private static func picture(of item: OverlayLayerItem, at time: Double,
                                canvas: CGSize) -> UIImage? {
        switch item.content {
        case .text(let string, let font, let color):
            return TextRasterizer.image(
                text: string, font: font, color: color,
                size: CGSize(width: max(1, item.normalizedSize.width * canvas.width),
                             height: max(1, item.normalizedSize.height * canvas.height)),
                arcSpan: item.arcSpan)
        case .image(let image):
            return image
        case .gif(let data):
            return gifFrame(data, at: time)
        }
    }

    private static func gifFrame(_ data: Data, at time: Double) -> UIImage? {
        guard data.count <= 30_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        var elapsed = 0.0
        for index in 0..<count {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
            let raw = (gif?[kCGImagePropertyGIFUnclampedDelayTime as String] as? NSNumber)?.doubleValue
                ?? (gif?[kCGImagePropertyGIFDelayTime as String] as? NSNumber)?.doubleValue ?? 0.1
            elapsed += raw.isFinite && raw > 0 ? raw : 0.1
            if time <= elapsed || index == count - 1 {
                guard let frame = CGImageSourceCreateImageAtIndex(source, index, nil) else { return nil }
                return UIImage(cgImage: frame)
            }
        }
        return nil
    }

    /// Static centre plus orbit offset, or the drawn trajectory when one exists.
    private static func resolvedCenter(of item: OverlayLayerItem, time: Double,
                                       duration: Double) -> CGPoint {
        if let point = TrajectoryPath.position(in: item.trajectory, at: time, duration: duration) {
            return CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
        }
        if item.orbitRadius > 0 {
            let angle = OrbitMath.angle(at: time, duration: duration, turns: item.orbitTurns)
            let offset = OrbitMath.orbitOffset(angle: angle,
                                               radiusX: Double(item.orbitRadius),
                                               radiusY: Double(item.orbitRadius))
            return CGPoint(x: item.normalizedCenter.x + CGFloat(offset.x),
                           y: item.normalizedCenter.y + CGFloat(offset.y))
        }
        return item.normalizedCenter
    }
}
