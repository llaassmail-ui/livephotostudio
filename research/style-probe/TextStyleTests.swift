import XCTest
import UIKit
import AVFoundation
@testable import StyleProbe

@MainActor
final class TextStyleTests: XCTestCase {
    func testCacheIncludesEveryStyleField() {
        let renderer = StyledTextRenderer()
        let base = TextStyle()
        let key = TextRenderKey(text: "中文 Abc", style: base, width: 360, height: 180)
        let first = renderer.image(key)
        XCTAssertTrue(first === renderer.image(key))
        var variants: [TextStyle] = []
        var s = base; s.bold = true; variants.append(s)
        s = base; s.fontName = "Helvetica"; variants.append(s)
        s = base; s.strokeWidth = 2; variants.append(s)
        s = base; s.shadowBlur = 3; variants.append(s)
        s = base; s.background = .black; variants.append(s)
        s = base; s.opacity = 0.5; variants.append(s)
        s = base; s.alignment = 0; variants.append(s)
        for variant in variants {
            XCTAssertFalse(first === renderer.image(TextRenderKey(text: key.text, style: variant, width: 360, height: 180)))
        }
        XCTAssertEqual(renderer.renders, variants.count + 1)
    }

    func testTextStylesAndVideoRoundTrip() async throws {
        let renderer = StyledTextRenderer()
        var style = TextStyle()
        style.strokeWidth = 2
        style.shadow = .black; style.shadowBlur = 3; style.shadowX = 3; style.shadowY = 3
        style.background = RGBA(r: 0.1, g: 0.3, b: 0.7, a: 0.5)
        style.opacity = 0.8
        let image = renderer.image(TextRenderKey(text: "中文描边\nShadow & Background", style: style, width: 720, height: 360))
        let attachment = XCTAttachment(image: image); attachment.name = "styled-text-export"; attachment.lifetime = .keepAlways; add(attachment)
        let preview = renderer.image(TextRenderKey(text: "中文描边\nShadow & Background", style: style, width: 360, height: 180))
        let previewAttachment = XCTAttachment(image: preview); previewAttachment.name = "styled-text-preview"; previewAttachment.lifetime = .keepAlways; add(previewAttachment)
        let flat = UIGraphicsImageRenderer(size: CGSize(width: 720, height: 360), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { _ in
            UIColor.white.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 720, height: 360))
            preview.draw(in: CGRect(x: 0, y: 0, width: 720, height: 360))
        }
        let flatAttachment = XCTAttachment(image: flat); flatAttachment.name = "preview-on-white"; flatAttachment.lifetime = .keepAlways; add(flatAttachment)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 720, AVVideoHeightKey: 360])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: 720, kCVPixelBufferHeightKey as String: 360, kCVPixelBufferCGImageCompatibilityKey as String: true, kCVPixelBufferCGBitmapContextCompatibilityKey as String: true])
        writer.add(input); XCTAssertTrue(writer.startWriting()); writer.startSession(atSourceTime: .zero)
        for frame in 0..<30 {
            var waited = 0
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 10_000_000); waited += 1
                if waited > 1000 { XCTFail("Writer readiness timeout"); return }
            }
            var buffer: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer), kCVReturnSuccess)
            let pixel = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixel, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: 720, height: 360, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
            context.setFillColor(UIColor.white.cgColor); context.fill(CGRect(x: 0, y: 0, width: 720, height: 360))
            context.draw(image.cgImage!, in: CGRect(x: 0, y: 0, width: 720, height: 360))
            CVPixelBufferUnlockBaseAddress(pixel, [])
            XCTAssertTrue(adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)))
        }
        input.markAsFinished()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in writer.finishWriting { c.resume() } }
        XCTAssertEqual(writer.status, .completed)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 1, accuracy: 0.05)
        let generator = AVAssetImageGenerator(asset: asset)
        let frame = try generator.copyCGImage(at: CMTime(value: 15, timescale: 30), actualTime: nil)
        XCTAssertEqual(frame.width, 720); XCTAssertEqual(frame.height, 360)
        let result = XCTAttachment(image: UIImage(cgImage: frame)); result.name = "decoded-video-frame"; result.lifetime = .keepAlways; add(result)
        // Attachments are for visual comparison, not a claim of pixel equivalence after H264.
    }
}
