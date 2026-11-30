import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/// Decoding is off-main and bounded. Playback is driven only by the editor's output time.
@MainActor
struct AnimatedGIFPreview: View {
    let data: Data
    let playbackTime: Double
    @State private var decoded: GIFPreviewFrames?
    @State private var failed = false

    var body: some View {
        Group {
            if let decoded, let frame = decoded.frame(at: playbackTime) {
                Image(uiImage: frame).resizable().scaledToFit()
            } else if failed {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            } else {
                ProgressView()
            }
        }
        .task(id: data) {
            decoded = nil; failed = false
            let bytes = data
            let result = await Task.detached(priority: .userInitiated) {
                GIFPreviewFrames.decode(bytes)
            }.value
            guard !Task.isCancelled else { return }
            decoded = result
            failed = result == nil
        }
    }
}

private struct GIFPreviewFrames: @unchecked Sendable {
    let images: [UIImage]
    let ends: [Double]
    let duration: Double

    func frame(at time: Double) -> UIImage? {
        guard !images.isEmpty, duration > 0 else { return nil }
        let position = (time.isFinite ? max(0, time) : 0).truncatingRemainder(dividingBy: duration)
        let index = ends.firstIndex(where: { position < $0 }) ?? (images.count - 1)
        return images[index]
    }

    static func decode(_ data: Data) -> GIFPreviewFrames? {
        guard data.count <= 30_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0, count <= 300 else { return nil }
        var images: [UIImage] = []
        var ends: [Double] = []
        var elapsed = 0.0
        var decodedBytes = 0
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        for index in 0..<count {
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { return nil }
            decodedBytes += image.bytesPerRow * image.height
            guard decodedBytes <= 64 * 1024 * 1024 else { return nil }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
            let raw = (gif?[kCGImagePropertyGIFUnclampedDelayTime as String] as? NSNumber)?.doubleValue
                ?? (gif?[kCGImagePropertyGIFDelayTime as String] as? NSNumber)?.doubleValue ?? 0.1
            elapsed += raw.isFinite && raw > 0 ? raw : 0.1
            images.append(UIImage(cgImage: image))
            ends.append(elapsed)
        }
        return GIFPreviewFrames(images: images, ends: ends, duration: elapsed)
    }
}
