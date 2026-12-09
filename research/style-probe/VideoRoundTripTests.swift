import XCTest
import UIKit
import AVFoundation
import CoreVideo
@testable import StyleProbe

/// An isolated SDR test path, not the app's production export pipeline.
/// sRGB reference -> color-managed Rec.709 RGB -> tagged H.264 -> decoded sRGB.
@MainActor
final class VideoRoundTripTests: XCTestCase {
    private let width = 720
    private let height = 360
    private let fps: Int32 = 30

    private enum ProbeError: Error {
        case missingColorSpace, cannotAddInput, cannotStartWriter, missingPool
        case pixelBuffer(OSStatus), missingPixels, bitmap, writerStalled, append, finish, reader
    }

    func testThreeSecondVideoFirstMiddleLast() async throws { try await roundTrip(seconds: 3) }
    func testTenSecondVideoFirstMiddleLast() async throws { try await roundTrip(seconds: 10) }
    func testFifteenSecondVideoFirstMiddleLast() async throws { try await roundTrip(seconds: 15) }

    /// Guards the pre-encode step separately from codec and color tolerances:
    /// top-left red, top-right green, bottom-left blue, bottom-right yellow, opaque alpha.
    func testPreEncodingBufferOrientationAndOpacity() throws {
        let reference = try makeReferences()[0]
        guard let rec709 = CGColorSpace(name: CGColorSpace.itur_709) else { throw ProbeError.missingColorSpace }
        let buffer = try makeProbeBuffer(image: reference, colorSpace: rec709)
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), kCVPixelFormatType_32BGRA)
        XCTAssertEqual(CVPixelBufferGetWidth(buffer), width)
        XCTAssertEqual(CVPixelBufferGetHeight(buffer), height)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        func bgra(_ x: Int, _ y: Int) -> [UInt8] {
            let offset = y * rowBytes + x * 4
            return [base[offset + 2], base[offset + 1], base[offset], base[offset + 3]]
        }
        XCTAssertEqual(bgra(40, 40), [204, 26, 26, 255])
        XCTAssertEqual(bgra(680, 40), [26, 204, 26, 255])
        XCTAssertEqual(bgra(40, 320), [26, 26, 204, 255])
        XCTAssertEqual(bgra(680, 320), [204, 204, 26, 255])
        for y in stride(from: 0, to: height, by: 17) {
            for x in stride(from: 0, to: width, by: 17) {
                XCTAssertEqual(bgra(x, y)[3], 255, "opaque alpha at \(x),\(y)")
            }
        }
        let transfer = CVBufferGetAttachment(buffer, kCVImageBufferTransferFunctionKey, nil)?.takeUnretainedValue() as? NSString
        XCTAssertEqual(transfer.map(String.init), kCVImageBufferTransferFunction_ITU_R_709_2 as String)
    }

    private func roundTrip(seconds: Int) async throws {
        let frameCount = seconds * Int(fps)
        let references = try makeReferences()
        let textFreeReferences = try makeTextFreeReferences()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeVideo(references, to: url, frameCount: frameCount)

        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize)
        let rate = try await track.load(.nominalFrameRate)
        XCTAssertEqual(duration, Double(seconds), accuracy: 1 / Double(fps))
        XCTAssertEqual(Int(size.width), width)
        XCTAssertEqual(Int(size.height), height)
        XCTAssertEqual(rate, Float(fps), accuracy: 0.01)
        let formatDescriptions = try await track.load(.formatDescriptions)
        let format = try XCTUnwrap(formatDescriptions.first)
        let extensions = try XCTUnwrap(CMFormatDescriptionGetExtensions(format)) as NSDictionary
        XCTAssertEqual(extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String, kCVImageBufferColorPrimaries_ITU_R_709_2 as String)
        XCTAssertEqual(extensions[kCMFormatDescriptionExtension_TransferFunction] as? String, kCVImageBufferTransferFunction_ITU_R_709_2 as String)
        XCTAssertEqual(extensions[kCMFormatDescriptionExtension_YCbCrMatrix] as? String, kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String)

        let samples = try inspectSamples(asset: asset, track: track)
        XCTAssertEqual(samples.count, frameCount)
        XCTAssertEqual(samples.first, 0, accuracy: 0.001)
        XCTAssertEqual(samples.last, Double(frameCount - 1) / Double(fps), accuracy: 0.001)
        XCTAssertTrue(samples.strictlyIncreasing)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var evidence: [[String: Any]] = []
        let patches = [CGRect(x: 24, y: 24, width: 32, height: 32),
                       CGRect(x: 664, y: 24, width: 32, height: 32),
                       CGRect(x: 24, y: 304, width: 32, height: 32),
                       CGRect(x: 664, y: 304, width: 32, height: 32),
                       CGRect(x: 330, y: 24, width: 60, height: 32)]
        for (position, index) in zip(["first", "middle", "last"], [0, frameCount / 2, frameCount - 1]) {
            let phase = min(2, index * 3 / frameCount)
            let requested = CMTime(value: Int64(index), timescale: fps)
            var actualTime = CMTime.invalid
            let cg = try generator.copyCGImage(at: requested, actualTime: &actualTime)
            let decoded = UIImage(cgImage: cg)
            let expectedPixels = try ProbePixels(references[phase])
            let decodedPixels = try ProbePixels(decoded)
            XCTAssertEqual(decodedPixels.width, width)
            XCTAssertEqual(decodedPixels.height, height)
            guard decodedPixels.width == width, decodedPixels.height == height else { throw ProbeError.bitmap }
            XCTAssertEqual(actualTime.seconds, requested.seconds, accuracy: 0.001)
            let difference = try decodedPixels.differences(from: expectedPixels)
            let textRegion = CGRect(x: 110, y: 100, width: 500, height: 190)
            let textDifference = try decodedPixels.differences(from: expectedPixels, in: textRegion)
            XCTAssertLessThanOrEqual(textDifference.mean, 5.0, "text region mean RGB error")
            XCTAssertLessThanOrEqual(textDifference.p99, 30, "text region p99 RGB error")
            // Negative control: a decode that lost the text must FAIL the text-region bound,
            // otherwise the bound above proves nothing about sparse overlay damage.
            let textFreePixels = try ProbePixels(textFreeReferences[phase])
            let falsePass = try decodedPixels.differences(from: textFreePixels, in: textRegion)
            XCTAssertGreaterThan(falsePass.mean, 5.0, "text-region bound must reject a text-free frame")
            // Defined before execution: H.264 is lossy, so exact pixel equality is not expected.
            XCTAssertLessThanOrEqual(difference.mean, 3.0, "\(seconds)s \(position) mean RGB error")
            XCTAssertLessThanOrEqual(difference.p99, 24, "\(seconds)s \(position) 99th percentile RGB error")
            var patchResults: [[String: Any]] = []
            for (patchIndex, rect) in patches.enumerated() {
                let expected = try expectedPixels.mean(in: rect)
                let actual = try decodedPixels.mean(in: rect)
                for channel in 0..<3 {
                    XCTAssertEqual(actual[channel], expected[channel], accuracy: 5, "\(seconds)s \(position) patch \(patchIndex) channel \(channel)")
                }
                patchResults.append(["index": patchIndex, "expectedRGB": expected, "decodedRGB": actual])
            }
            evidence.append(["position": position, "frameIndex": index, "scenePhase": phase,
                             "requestedSeconds": requested.seconds, "actualSeconds": actualTime.seconds,
                             "meanRGBError": difference.mean, "p99RGBError": difference.p99,
                             "maximumRGBError": difference.maximum, "textRegionMeanRGBError": textDifference.mean,
                             "textRegionP99RGBError": textDifference.p99, "textFreeControlMeanRGBError": falsePass.mean,
                             "decodedColorSpace": cg.colorSpace?.name as String? ?? "unknown", "patches": patchResults])
            try keepPNG(references[phase], name: "\(seconds)s-\(position)-reference-sRGB", in: self)
            try keepPNG(SRGBRaster.flatten(decoded, on: .black), name: "\(seconds)s-\(position)-decoded-sRGB", in: self)
        }
        let movie = XCTAttachment(contentsOfFile: url)
        movie.name = "\(seconds)s-rec709-roundtrip.mov"
        movie.lifetime = .keepAlways
        add(movie)
        try keepJSON(["seconds": seconds, "duration": duration, "width": Int(size.width), "height": Int(size.height),
                      "fps": rate, "sampleCount": samples.count, "firstPTS": samples.first, "lastPTS": samples.last,
                      "strictlyIncreasingPTS": samples.strictlyIncreasing,
                      "colorPolicy": "sRGB -> color-managed Rec.709 RGB -> tagged Rec.709 H.264 -> sRGB",
                      "limits": ["meanRGBError": 3, "p99RGBError": 24, "solidPatchChannelError": 5],
                      "frames": evidence] as [String: Any], name: "\(seconds)s-video-metrics", in: self)
    }

    private func makeReferences() throws -> [UIImage] { try makeScenes(includeText: true) }

    private func makeTextFreeReferences() throws -> [UIImage] { try makeScenes(includeText: false) }

    private func makeScenes(includeText: Bool) throws -> [UIImage] {
        var style = TextStyle()
        style.fontSize = 26
        style.foreground = RGBA(r: 1, g: 0.82, b: 0.25, a: 0.5)
        style.strokeWidth = 2
        style.shadow = RGBA(r: 0, g: 0, b: 0, a: 0.7)
        style.shadowBlur = 3; style.shadowX = 3; style.shadowY = 3
        style.background = RGBA(r: 0.18, g: 0.32, b: 0.62, a: 0.5)
        style.padding = 8; style.opacity = 0.8
        let renderer = StyledTextRenderer()
        let overlay = try renderer.image(TextRenderKey(text: "中文描边 · 半透明\nShadow & alpha 50%", style: style, width: 540, height: 240))
        let backgrounds: [RGBA] = [.white, .black, RGBA(r: 0.18, g: 0.34, b: 0.56, a: 1)]
        return try backgrounds.enumerated().map { phase, background in
            try SRGBRaster.image(width: width, height: height) { context in
                context.setFillColor(background.cgColor)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                if includeText { overlay.draw(in: CGRect(x: 90, y: 86, width: 540, height: 240)) }
                let colors = [RGBA(r: 0.8, g: 0.1, b: 0.1, a: 1), RGBA(r: 0.1, g: 0.8, b: 0.1, a: 1),
                              RGBA(r: 0.1, g: 0.1, b: 0.8, a: 1), RGBA(r: 0.8, g: 0.8, b: 0.1, a: 1)]
                let rectangles = [CGRect(x: 16, y: 16, width: 48, height: 48), CGRect(x: 656, y: 16, width: 48, height: 48),
                                  CGRect(x: 16, y: 296, width: 48, height: 48), CGRect(x: 656, y: 296, width: 48, height: 48)]
                for (rect, color) in zip(rectangles, colors) { context.setFillColor(color.cgColor); context.fill(rect) }
                context.setFillColor(RGBA(r: 0.7, g: 0.2, b: 0.8, a: 1).cgColor)
                context.fill(CGRect(x: 164 + phase * 72, y: 24, width: 40, height: 32))
            }
        }
    }

    private func writeVideo(_ references: [UIImage], to url: URL, frameCount: Int) async throws {
        guard let rec709 = CGColorSpace(name: CGColorSpace.itur_709) else { throw ProbeError.missingColorSpace }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                       AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                       AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000,
                                               AVVideoExpectedSourceFrameRateKey: fps,
                                               AVVideoMaxKeyFrameIntervalKey: fps,
                                               AVVideoAllowFrameReorderingKey: false]]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        input.mediaTimeScale = fps
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true])
        guard writer.canAdd(input) else { throw ProbeError.cannotAddInput }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ProbeError.cannotStartWriter }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw ProbeError.missingPool }
        for index in 0..<frameCount {
            let deadline = Date().addingTimeInterval(15)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? ProbeError.writerStalled }
                guard Date() < deadline else { throw ProbeError.writerStalled }
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            try autoreleasepool {
                let phase = min(2, index * 3 / frameCount)
                let buffer = try makeBuffer(image: references[phase], pool: pool, colorSpace: rec709)
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: fps)) else {
                    throw writer.error ?? ProbeError.append
                }
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(frameCount), timescale: fps))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? ProbeError.finish }
    }

    private func makeBuffer(image: UIImage, pool: CVPixelBufferPool, colorSpace: CGColorSpace) throws -> CVPixelBuffer {
        var optional: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &optional)
        guard status == kCVReturnSuccess, let buffer = optional else { throw ProbeError.pixelBuffer(status) }
        try fill(buffer, with: image, colorSpace: colorSpace)
        return buffer
    }

    /// Standalone buffer for the orientation/alpha guard, independent of the writer pool.
    private func makeProbeBuffer(image: UIImage, colorSpace: CGColorSpace) throws -> CVPixelBuffer {
        var optional: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                         [kCVPixelBufferCGImageCompatibilityKey as String: true,
                                          kCVPixelBufferCGBitmapContextCompatibilityKey as String: true] as CFDictionary, &optional)
        guard status == kCVReturnSuccess, let buffer = optional else { throw ProbeError.pixelBuffer(status) }
        try fill(buffer, with: image, colorSpace: colorSpace)
        return buffer
    }

    private func fill(_ buffer: CVPixelBuffer, with image: UIImage, colorSpace: CGColorSpace) throws {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let address = CVPixelBufferGetBaseAddress(buffer) else { throw ProbeError.missingPixels }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(data: address, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: colorSpace, bitmapInfo: info),
              let cgImage = image.cgImage else { throw ProbeError.bitmap }
        // CGContext performs the sRGB -> Rec.709 transfer-function conversion here.
        // Raw CGImage copying uses the unflipped bitmap CTM. UIKit drawing would need a flip.
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }

    private func inspectSamples(asset: AVAsset, track: AVAssetTrack) throws -> (count: Int, first: Double, last: Double, strictlyIncreasing: Bool) {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        guard reader.canAdd(output) else { throw ProbeError.reader }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? ProbeError.reader }
        var count = 0; var first = Double.nan; var last = -Double.infinity; var increasing = true
        while let sample = output.copyNextSampleBuffer() {
            let seconds = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if count == 0 { first = seconds } else if seconds <= last { increasing = false }
            last = seconds
            count += CMSampleBufferGetNumSamples(sample)
        }
        guard reader.status == .completed else { throw reader.error ?? ProbeError.reader }
        return (count, first, last, increasing)
    }
}
