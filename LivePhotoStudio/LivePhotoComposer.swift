import Foundation
import AVFoundation
import UIKit
import ImageIO

/// Top-left normalized coordinates; positive rotation is clockwise. Font sizes are output pixels.
struct OverlayLayerItem {
    enum Content { case text(String, font: UIFont, color: UIColor), image(UIImage), gif(Data) }
    let content: Content
    let normalizedCenter: CGPoint
    let normalizedSize: CGSize
    let rotation: CGFloat
    /// Total sweep of text along an arc, in radians. 0 draws straight text.
    var arcSpan: CGFloat = 0
    /// Orbit radius as a fraction of the canvas; 0 disables orbiting.
    var orbitRadius: CGFloat = 0
    var orbitTurns: Double = 1
    /// Hand-drawn movement path on the output timeline. Takes precedence over the orbit.
    var trajectory: [TrajectoryPoint] = []
}

final class LivePhotoComposer {
    enum MediaError: LocalizedError {
        case invalid(String)
        var errorDescription: String? { if case .invalid(let message) = self { return message }; return nil }
    }
    /// timeRange is SOURCE time; stillImageTime is OUTPUT time after trim/speed.
    /// Completion is on main. Caller owns successful temporary MOV; failures remove it.
    static func compose(videoURL: URL, timeRange: CMTimeRange? = nil, stillImageTime: Double = 0,
                        muteAudio: Bool = false, playbackSpeed: Float = 1,
                        occlusion: Bool = false, overlays: [OverlayLayerItem],
                        completion: @escaping (Result<(image: UIImage, videoURL: URL, coverTime: Double), Error>) -> Void) {
        Task.detached(priority: .userInitiated) {
            let output = FileManager.default.temporaryDirectory.appendingPathComponent("composed_\(UUID().uuidString).mov")
            do {
                guard [Float(0.5), 1, 1.5, 2].contains(playbackSpeed), stillImageTime.isFinite else { throw MediaError.invalid("无效倍速或封面时间") }
                if occlusion {
                    // Occlusion is a different pipeline: per-frame masking cannot be baked
                    // into a Core Animation layer tree.
                    guard let range = timeRange else {
                        throw MediaError.invalid("遮挡模式需要明确的片段范围")
                    }
                    guard abs(Double(playbackSpeed) - 1) < 0.0001 else {
                        throw MediaError.invalid("遮挡模式暂只支持 1× 速度，请把倍速改回 1×")
                    }
                    let rendered = try await OccludedVideoRenderer.render(
                        videoURL: videoURL, range: range, overlays: overlays)
                    let renderedAsset = AVURLAsset(url: rendered)
                    let actual = try await renderedAsset.load(.duration)
                    try ComposedVideoPolicy.validate(actual.seconds)
                    let cover = ComposedVideoPolicy.coverTime(stillImageTime, duration: actual.seconds)
                    let generator = AVAssetImageGenerator(asset: renderedAsset)
                    generator.appliesPreferredTrackTransform = true
                    generator.requestedTimeToleranceBefore = .zero
                    generator.requestedTimeToleranceAfter = .zero
                    let cgImage = try generator.copyCGImage(
                        at: CMTime(seconds: cover, preferredTimescale: 60000), actualTime: nil)
                    DispatchQueue.main.async {
                        completion(.success((UIImage(cgImage: cgImage), rendered, cover)))
                    }
                    return
                }
                let asset = AVURLAsset(url: videoURL)
                guard let source = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.invalid("无视频轨道") }
                let duration = try await asset.load(.duration)
                let available = CMTimeRangeGetIntersection(try await source.load(.timeRange), otherRange: CMTimeRange(start: .zero, duration: duration))
                let requested = timeRange ?? available
                guard requested.start.seconds.isFinite, requested.duration.seconds.isFinite, requested.start.seconds >= 0, requested.duration.seconds > 0 else { throw MediaError.invalid("无效裁剪区间") }
                let timing = try MediaTiming(sourceDuration: available.duration.seconds,
                                             start: requested.start.seconds - available.start.seconds,
                                             duration: requested.duration.seconds, speed: Double(playbackSpeed))
                let selected = requested
                let outputDuration = CMTime(seconds: timing.outputDuration, preferredTimescale: 60000)
                let composition = AVMutableComposition()
                guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw MediaError.invalid("无法创建视频轨道") }
                try video.insertTimeRange(selected, of: source, at: .zero)
                if !muteAudio {
                    for track in try await asset.loadTracks(withMediaType: .audio) {
                        let range = CMTimeRangeGetIntersection(selected, otherRange: try await track.load(.timeRange))
                        if range.duration.seconds > 0 {
                            guard let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw MediaError.invalid("无法创建音频轨道") }
                            try audio.insertTimeRange(range, of: track, at: CMTimeSubtract(range.start, selected.start))
                        }
                    }
                }
                // Scale all tracks together, including late audio start offsets.
                composition.scaleTimeRange(CMTimeRange(start: .zero, duration: selected.duration), toDuration: outputDuration)
                let natural = try await source.load(.naturalSize)
                let preferred = try await source.load(.preferredTransform)
                let bounds = CGRect(origin: .zero, size: natural).applying(preferred)
                let size = CGSize(width: ceil(abs(bounds.width) / 2) * 2, height: ceil(abs(bounds.height) / 2) * 2)
                guard size.width > 0, size.height > 0 else { throw MediaError.invalid("无效视频尺寸") }
                let parent = CALayer(); parent.frame = CGRect(origin: .zero, size: size)
                let picture = CALayer(); picture.frame = parent.bounds; parent.addSublayer(picture)
                for item in overlays { parent.addSublayer(try buildLayer(item, canvas: size, duration: outputDuration.seconds)) }
                let instruction = AVMutableVideoCompositionInstruction()
                instruction.timeRange = CMTimeRange(start: .zero, duration: outputDuration)
                let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
                layerInstruction.setTransform(preferred.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)), at: .zero)
                instruction.layerInstructions = [layerInstruction]
                let rendered = AVMutableVideoComposition()
                rendered.renderSize = size; rendered.frameDuration = CMTime(value: 1, timescale: 30)
                rendered.instructions = [instruction]
                rendered.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: picture, in: parent)
                guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else { throw MediaError.invalid("无法创建导出会话") }
                exporter.outputURL = output; exporter.outputFileType = .mov; exporter.videoComposition = rendered
                exporter.audioTimePitchAlgorithm = .timeDomain
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in exporter.exportAsynchronously { c.resume() } }
                guard exporter.status == .completed else { throw exporter.error ?? MediaError.invalid("导出失败或取消") }
                let finalAsset = AVURLAsset(url: output)
                let actualDuration = try await finalAsset.load(.duration)
                // Report a truncated render instead of handing back a suspicious file.
                let expected = outputDuration.seconds
                if actualDuration.seconds + 0.05 < expected * 0.8 {
                    throw MediaError.invalid(String(format: "成片时长异常：期望 %.2f 秒，实际 %.2f 秒。请重试。", expected, actualDuration.seconds))
                }
                // Audio can be dropped by the render pipeline; a silent Live Photo must not be
                // reported as success. Verify the real file when the source had sound.
                if !muteAudio {
                    let sourceAudio = try await asset.loadTracks(withMediaType: .audio)
                    if !sourceAudio.isEmpty {
                        let outputAudio = try await finalAsset.loadTracks(withMediaType: .audio)
                        if outputAudio.isEmpty {
                            throw MediaError.invalid("音频丢失：素材有声音，但成片没有音轨。请确认没有开启“静音”，然后重试；若仍失败请换一个带声音的视频。")
                        }
                    }
                }
                // Clamp against the REAL encoded duration so the extracted frame and the
                // metadata marker written later refer to exactly the same instant.
                // A cover outside the encoded range would otherwise silently drift.
                let cover = ComposedVideoPolicy.coverTime(stillImageTime, duration: actualDuration.seconds)
                let generator = AVAssetImageGenerator(asset: finalAsset)
                generator.appliesPreferredTrackTransform = true
                generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
                generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
                let frame = try await generator.image(at: CMTime(seconds: cover, preferredTimescale: 60000))
                let image = UIImage(cgImage: frame.image)
                DispatchQueue.main.async { completion(.success((image, output, cover))) }
            } catch {
                try? FileManager.default.removeItem(at: output)
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    private static func buildLayer(_ item: OverlayLayerItem, canvas: CGSize, duration: Double) throws -> CALayer {
        guard [item.normalizedCenter.x, item.normalizedCenter.y, item.normalizedSize.width, item.normalizedSize.height, item.rotation].allSatisfy({ $0.isFinite }), item.normalizedSize.width > 0, item.normalizedSize.height > 0 else { throw MediaError.invalid("无效叠层坐标") }
        let layer = CALayer()
        layer.bounds = OverlayGeometry.layerBounds(size: item.normalizedSize, canvas: canvas)
        layer.position = OverlayGeometry.layerPosition(center: item.normalizedCenter, canvas: canvas)
        layer.setAffineTransform(CGAffineTransform(rotationAngle: OverlayGeometry.layerRotation(uiRotation: item.rotation)))
        layer.contentsGravity = .resizeAspect
        switch item.content {
        case .text(let string, let font, let color):
            // One renderer serves both preview and export, including arc layout.
            layer.contents = TextRasterizer.image(text: string, font: font, color: color,
                                                  size: layer.bounds.size, arcSpan: item.arcSpan).cgImage
        case .image(let image):
            guard image.size.width > 0, image.size.height > 0 else { throw MediaError.invalid("无效贴纸") }
            let format = UIGraphicsImageRendererFormat(); format.scale = 1
            layer.contents = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: image.size)) }.cgImage
        case .gif(let data):
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { throw MediaError.invalid("GIF 无法解码") }
            var frames: [CGImage] = []; var delays: [Double] = []
            for index in 0..<CGImageSourceGetCount(source) {
                guard let frame = CGImageSourceCreateImageAtIndex(source, index, nil) else { throw MediaError.invalid("GIF 帧损坏") }
                let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
                let gif = properties?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
                let raw = (gif?[kCGImagePropertyGIFUnclampedDelayTime as String] as? NSNumber)?.doubleValue
                    ?? (gif?[kCGImagePropertyGIFDelayTime as String] as? NSNumber)?.doubleValue
                    ?? GIFTiming.fallbackDelay
                frames.append(frame); delays.append(raw)
            }
            // Timing math lives in GIFTiming so it can be unit-tested off-device. It also
            // repairs invalid delays and guarantees strictly increasing key times.
            let delays2 = GIFTiming.sanitizedDelays(delays)
            let duration = delays2.reduce(0, +)
            let times = try GIFTiming.keyTimes(delays: delays2)
            let animation = CAKeyframeAnimation(keyPath: "contents")
            animation.values = frames + [frames[frames.count - 1]]
            animation.keyTimes = times.map { NSNumber(value: $0) }
            animation.calculationMode = .discrete; animation.duration = duration
            animation.repeatCount = .infinity; animation.beginTime = AVCoreAnimationBeginTimeAtZero
            animation.isRemovedOnCompletion = false; layer.contents = frames[0]
            layer.add(animation, forKey: "gif")
        }
        // A drawn trajectory wins over the circular orbit; the two are mutually exclusive.
        if item.trajectory.count >= TrajectoryPath.minimumPoints,
           let frames = try? TrajectoryPath.keyframes(item.trajectory, duration: duration),
           frames.points.count >= TrajectoryPath.minimumPoints,
           frames.times.count == frames.points.count,
           duration.isFinite, duration > 0 {
            let positions = frames.points.map { point in
                CGPoint(x: canvas.width * CGFloat(point.x),
                        y: canvas.height * (1 - CGFloat(point.y)))
            }
            let pathAnimation = CAKeyframeAnimation(keyPath: "position")
            pathAnimation.values = positions
            pathAnimation.keyTimes = frames.times.map { NSNumber(value: $0) }
            pathAnimation.duration = duration
            pathAnimation.beginTime = AVCoreAnimationBeginTimeAtZero
            pathAnimation.isRemovedOnCompletion = false
            layer.add(pathAnimation, forKey: "trajectory")
        } else if item.orbitRadius.isFinite, item.orbitRadius > 0, duration.isFinite, duration > 0 {
            let base = OverlayGeometry.layerPosition(center: item.normalizedCenter, canvas: canvas)
            let rx = item.orbitRadius * canvas.width
            let ry = item.orbitRadius * canvas.height
            let path = UIBezierPath()
            let steps = 72
            for step in 0...steps {
                let angle = 2 * CGFloat.pi * CGFloat(step) / CGFloat(steps)
                let point = CGPoint(x: base.x + rx * sin(angle), y: base.y + ry * cos(angle))
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.close()
            let orbit = CAKeyframeAnimation(keyPath: "position")
            orbit.path = path.cgPath
            orbit.duration = duration
            orbit.repeatCount = 1
            orbit.calculationMode = .paced
            orbit.beginTime = AVCoreAnimationBeginTimeAtZero
            orbit.isRemovedOnCompletion = false
            layer.add(orbit, forKey: "orbit")
        }
        return layer
    }
}
