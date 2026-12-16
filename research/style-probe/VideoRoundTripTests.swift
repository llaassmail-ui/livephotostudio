import XCTest
import UIKit
import AVFoundation
import CoreImage
import CoreVideo
@testable import StyleProbe

/// An isolated SDR test path, not the app's production export pipeline.
///
/// Two error budgets are measured separately, because they have different causes:
///  1. conversion: sRGB reference -> Rec.709 CGContext -> read back to sRGB.
///  2. codec:      that readback -> tagged H.264 -> decoded sRGB.
/// Conflating them (the first version of this file) made a colour-space conversation
/// look like encoder damage.
@MainActor
final class VideoRoundTripTests: XCTestCase {
    private let width = 720
    private let height = 360
    private let fps: Int32 = 30

    private enum ProbeError: Error {
        case missingColorSpace, cannotAddInput, cannotStartWriter, missingPool
        case pixelBuffer(OSStatus), missingPixels, bitmap, writerStalled, append, finish, reader, readback
    }

    /// Same scene and codec for every policy; only drawing space + transfer tags change.
    /// Gray levels isolate the transfer curve from chroma and matrix effects.
    func testSDRColorPolicyComparison() async throws {
        let grays = [0, 8, 16, 26, 38, 64, 128, 204, 235, 255]
        let colors: [[Int]] = [[204, 26, 26], [26, 204, 26], [26, 26, 204], [204, 204, 26]]
        let chart = try SRGBRaster.image(width: width, height: height) { context in
            for (index, level) in grays.enumerated() {
                let value = Double(level) / 255
                context.setFillColor(RGBA(r: value, g: value, b: value, a: 1).cgColor)
                context.fill(CGRect(x: index * 72, y: 0, width: 72, height: 180))
            }
            for (index, rgb) in colors.enumerated() {
                context.setFillColor(RGBA(r: Double(rgb[0]) / 255, g: Double(rgb[1]) / 255, b: Double(rgb[2]) / 255, a: 1).cgColor)
                context.fill(CGRect(x: index * 180, y: 180, width: 180, height: 180))
            }
        }
        let grayRects = grays.indices.map { CGRect(x: $0 * 72 + 16, y: 60, width: 40, height: 60) }
        let colorRects = colors.indices.map { CGRect(x: $0 * 180 + 60, y: 240, width: 60, height: 60) }
        let source = try ProbePixels(chart)
        var policies: [SDRColorPolicy] = [.legacyITU709, .matched709, .mismatchedSRGB709]
        if #available(iOS 18.0, *) { policies.append(.taggedSRGB) }
        var rows: [[String: Any]] = []
        var grayErrors: [SDRColorPolicy: Double] = [:]
        for policy in policies {
            let space = try policy.drawingSpace()
            let buffer = try makeProbeBuffer(image: chart, colorSpace: space)
            policy.attach(to: buffer)
            // No codec: same-space inverse proves the drawing step itself, CI shows tag interpretation.
            let inverse = try ProbePixels(try rawImage(buffer, space: space))
            let interpreted = try ProbePixels(try makeReadback(buffer))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
            defer { try? FileManager.default.removeItem(at: url) }
            try await writeVideo([chart, chart, chart], to: url, frameCount: 30, policy: policy)
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let formats = try await track.load(.formatDescriptions)
            let format = try XCTUnwrap(formats.first)
            let extensions = try XCTUnwrap(CMFormatDescriptionGetExtensions(format)) as NSDictionary
            let generator = AVAssetImageGenerator(asset: asset)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let cg = try generator.copyCGImage(at: CMTime(value: 15, timescale: fps), actualTime: nil)
            let decoded = try ProbePixels(UIImage(cgImage: cg))

            func patchError(_ pixels: ProbePixels, _ rects: [CGRect], _ expected: [[Int]]) throws -> (mean: Double, maximum: Double, values: [[Double]]) {
                var total = 0.0; var maximum = 0.0; var values: [[Double]] = []
                for (rect, target) in zip(rects, expected) {
                    let mean = try pixels.mean(in: rect)
                    values.append(mean.map { ($0 * 10).rounded() / 10 })
                    for channel in 0..<3 {
                        let delta = abs(mean[channel] - Double(target[channel]))
                        total += delta; maximum = max(maximum, delta)
                    }
                }
                return (total / Double(rects.count * 3), maximum, values)
            }
            let grayTargets = grays.map { [$0, $0, $0] }
            let inverseGray = try patchError(inverse, grayRects, grayTargets)
            let interpretedGray = try patchError(interpreted, grayRects, grayTargets)
            let decodedGray = try patchError(decoded, grayRects, grayTargets)
            let decodedColor = try patchError(decoded, colorRects, colors)
            let whole = try decoded.differences(from: source)
            grayErrors[policy] = decodedGray.mean
            // The drawing step must be reversible in its own space, for every arm.
            XCTAssertLessThanOrEqual(inverseGray.maximum, 2, "\(policy.rawValue) same-space inverse")
            rows.append(["policy": policy.rawValue,
                         "drawingSpace": (space.name as String?) ?? "unnamed",
                         "drawingSpaceICCBytes": (space.copyICCData() as Data?)?.count ?? 0,
                         "trackTransfer": extensions[kCMFormatDescriptionExtension_TransferFunction] as? String ?? "missing",
                         "trackPrimaries": extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String ?? "missing",
                         "trackMatrix": extensions[kCMFormatDescriptionExtension_YCbCrMatrix] as? String ?? "missing",
                         "decodedColorSpace": (cg.colorSpace?.name as String?) ?? "unnamed",
                         "inverseGrayMeanError": inverseGray.mean, "interpretedGrayMeanError": interpretedGray.mean,
                         "decodedGrayMeanError": decodedGray.mean, "decodedGrayMaxError": decodedGray.maximum,
                         "decodedColorMeanError": decodedColor.mean, "decodedColorMaxError": decodedColor.maximum,
                         "decodedWholeMean": whole.mean, "decodedWholeP99": whole.p99,
                         "grayLevels": grays, "decodedGrayRGB": decodedGray.values, "interpretedGrayRGB": interpretedGray.values,
                         "decodedColorRGB": decodedColor.values])
        }
        try keepJSON(["source": "sRGB chart", "rows": rows], name: "sdr-policy-comparison", in: self)
        // The negative control must be detectably wrong; otherwise the measurement is blind.
        let control = try XCTUnwrap(grayErrors[.mismatchedSRGB709])
        let best = try XCTUnwrap(grayErrors.values.min())
        XCTAssertGreaterThan(control, best + 3, "negative control must be measurably worse than the best policy")
    }

    private func rawImage(_ buffer: CVPixelBuffer, space: CGColorSpace) throws -> UIImage {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let address = CVPixelBufferGetBaseAddress(buffer),
              let context = CGContext(data: address, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space, bitmapInfo: info),
              let image = context.makeImage() else { throw ProbeError.readback }
        return UIImage(cgImage: image)
    }

    func testThreeSecondVideoFirstMiddleLast() async throws { try await roundTrip(seconds: 3) }
    func testTenSecondVideoFirstMiddleLast() async throws { try await roundTrip(seconds: 10) }
    func testFifteenSecondVideoFirstMiddleLast() async throws { try await roundTrip(seconds: 15) }

    /// Guards the pre-encode step on its own: orientation, opaque alpha, and the
    /// measured colour-conversion shift (reported, not hidden).
    func testPreEncodingBufferOrientationAndOpacity() throws {
        let reference = try makeReferences()[0]
        guard let rec709 = CGColorSpace(name: CGColorSpace.itur_709) else { throw ProbeError.missingColorSpace }
        let buffer = try makeProbeBuffer(image: reference, colorSpace: rec709)
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), kCVPixelFormatType_32BGRA)
        XCTAssertEqual(CVPixelBufferGetWidth(buffer), width)
        XCTAssertEqual(CVPixelBufferGetHeight(buffer), height)

        let transfer = CVBufferGetAttachment(buffer, kCVImageBufferTransferFunctionKey, nil)?.takeUnretainedValue() as? NSString
        XCTAssertEqual(transfer.map(String.init), kCVImageBufferTransferFunction_ITU_R_709_2 as String)

        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        let readback: UIImage
        let alphaSamples: [Int]
        do {
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
            let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
            func bgra(_ x: Int, _ y: Int) -> [UInt8] {
                let offset = y * rowBytes + x * 4
                return [base[offset + 2], base[offset + 1], base[offset], base[offset + 3]]
            }
            // Orientation and alpha are exact facts about the buffer, so they are hard
            // assertions. Only the colour magnitude is a measured quantity.
            // Markers: red, green, blue, yellow (red+green). Each lists its dominant channels.
            let corners: [(Int, Int, String, [Int])] = [(40, 40, "top-left", [0]), (680, 40, "top-right", [1]),
                                                        (40, 320, "bottom-left", [2]), (680, 320, "bottom-right", [0, 1])]
            for (x, y, name, dominant) in corners {
                let pixel = bgra(x, y)
                XCTAssertEqual(pixel[3], 255, "\(name) must be opaque")
                let others = (0..<3).filter { !dominant.contains($0) }.map { Int(pixel[$0]) }
                for channel in dominant {
                    XCTAssertGreaterThan(Int(pixel[channel]), others.max()! + 64, "\(name) must be dominated by channel \(channel)")
                }
            }
            var alphas: [Int] = []
            for y in stride(from: 0, to: height, by: 23) {
                for x in stride(from: 0, to: width, by: 23) { alphas.append(Int(bgra(x, y)[3])) }
            }
            alphaSamples = alphas
            readback = try makeReadback(buffer)
        }
        XCTAssertEqual(Set(alphaSamples), [255], "every sampled buffer pixel must be opaque")

        let expected = try ProbePixels(reference)
        let actual = try ProbePixels(readback)
        let shift = try actual.differences(from: expected)
        var patches: [[String: Any]] = []
        for (index, rect) in Self.patchRects.enumerated() {
            let before = try expected.mean(in: rect)
            let after = try actual.mean(in: rect)
            patches.append(["index": index, "referenceRGB": before, "preEncodeRGB": after])
        }
        try keepJSON(["conversionMeanRGBError": shift.mean, "conversionP99RGBError": shift.p99,
                      "conversionMaximumRGBError": shift.maximum, "patches": patches],
                     name: "conversion-shift", in: self)
        try keepPNG(readback, name: "preencode-readback-sRGB", in: self)
    }

    private func roundTrip(seconds: Int) async throws {
        let frameCount = seconds * Int(fps)
        let frameDuration = 1.0 / Double(fps)
        let references = try makeReferences()
        let textFreeReferences = try makeTextFreeReferences()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
        let textFreeURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
        // AVAssetImageGenerator may retain the file briefly after frame extraction.
        // Use unique temp names and let the OS clean these up after XCTest exits.
        let selectedPolicy: SDRColorPolicy = .matched709
        try await writeVideo(references, to: url, frameCount: frameCount, policy: selectedPolicy)
        // Same codec, same colours, no overlay: the control for "did the overlay survive?".
        try await writeVideo(textFreeReferences, to: textFreeURL, frameCount: frameCount, policy: selectedPolicy)

        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize)
        let rate = try await track.load(.nominalFrameRate)
        // Duration is frameCount/fps; the last frame's PTS is one frame earlier. Assert the
        // relationship instead of a value that depends on how the writer rounds the session end.
        XCTAssertEqual(duration, Double(frameCount) / Double(fps), accuracy: 0.001)
        XCTAssertEqual(Int(size.width), width)
        XCTAssertEqual(Int(size.height), height)
        XCTAssertEqual(rate, Float(fps), accuracy: 0.01)
        let formatDescriptions = try await track.load(.formatDescriptions)
        let format = try XCTUnwrap(formatDescriptions.first)
        let extensions = try XCTUnwrap(CMFormatDescriptionGetExtensions(format)) as NSDictionary
        XCTAssertEqual(extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String, kCVImageBufferColorPrimaries_ITU_R_709_2 as String)
        XCTAssertEqual(extensions[kCMFormatDescriptionExtension_TransferFunction] as? String, selectedPolicy.cvTransfer as String)
        XCTAssertEqual(extensions[kCMFormatDescriptionExtension_YCbCrMatrix] as? String, kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String)

        let samples = try inspectSamples(asset: asset, track: track)
        XCTAssertEqual(samples.count, frameCount)
        XCTAssertEqual(samples.first, 0, accuracy: 0.001)
        XCTAssertEqual(samples.last, Double(frameCount - 1) / Double(fps), accuracy: 0.001)
        XCTAssertTrue(samples.strictlyIncreasing)

        let generator = AVAssetImageGenerator(asset: asset)
        let controlGenerator = AVAssetImageGenerator(asset: AVURLAsset(url: textFreeURL))
        for generator in [generator, controlGenerator] {
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
        }

        var evidence: [[String: Any]] = []
        let positions = ["first", "middle", "last"]
        let indices = [0, frameCount / 2, frameCount - 1]
        for (position, index) in zip(positions, indices) {
            let phase = min(2, index * 3 / frameCount)
            let requested = CMTime(value: Int64(index), timescale: fps)
            var actualTime = CMTime.invalid
            let cg = try generator.copyCGImage(at: requested, actualTime: &actualTime)
            let decodedPixels = try ProbePixels(UIImage(cgImage: cg))
            XCTAssertEqual(decodedPixels.width, width)
            XCTAssertEqual(decodedPixels.height, height)
            guard decodedPixels.width == width, decodedPixels.height == height else { throw ProbeError.bitmap }
            XCTAssertEqual(actualTime.seconds, requested.seconds, accuracy: 0.001)

            // Budget 1: conversion. Reference sRGB vs the exact pre-encode samples.
            let rec709 = try selectedPolicy.drawingSpace()
            let preBuffer = try makeProbeBuffer(image: references[phase], colorSpace: rec709)
            selectedPolicy.attach(to: preBuffer)
            let preEncode = try ProbePixels(try makeReadback(preBuffer))
            let sourcePixels = try ProbePixels(references[phase])
            let conversion = try preEncode.differences(from: sourcePixels)
            // The selected policy must not add a systematic color shift before the codec.
            XCTAssertLessThanOrEqual(conversion.mean, 1.0, "\(seconds)s \(position) source-to-pre-encode mean RGB error")
            XCTAssertLessThanOrEqual(conversion.p99, 3, "\(seconds)s \(position) source-to-pre-encode p99 RGB error")
            // User-visible end-to-end result: source image versus decoded movie frame.
            let endToEnd = try decodedPixels.differences(from: sourcePixels)
            XCTAssertLessThanOrEqual(endToEnd.mean, 3.0, "\(seconds)s \(position) source-to-decoded mean RGB error")
            XCTAssertLessThanOrEqual(endToEnd.p99, 16, "\(seconds)s \(position) source-to-decoded p99 RGB error")

            // Budget 2: codec only. Decoded vs what the encoder was actually given.
            let codec = try decodedPixels.differences(from: preEncode)
            let codecText = try decodedPixels.differences(from: preEncode, in: Self.textRegion)
            XCTAssertLessThanOrEqual(codec.mean, 3.0, "\(seconds)s \(position) codec mean RGB error")
            XCTAssertLessThanOrEqual(codec.p99, 16, "\(seconds)s \(position) codec p99 RGB error")
            XCTAssertLessThanOrEqual(codecText.mean, 4.0, "\(seconds)s \(position) text-region codec mean RGB error")

            // Overlay survival must be proven against a text-free encode of the same scene.
            let controlCG = try controlGenerator.copyCGImage(at: requested, actualTime: nil)
            let controlPixels = try ProbePixels(UIImage(cgImage: controlCG))
            let overlaySignal = try controlPixels.differences(from: decodedPixels, in: Self.textRegion)
            XCTAssertGreaterThan(overlaySignal.mean, 4 * codecText.mean + 2,
                                 "\(seconds)s \(position) overlay must be clearly present, not codec noise")

            var patchResults: [[String: Any]] = []
            for (patchIndex, rect) in Self.patchRects.enumerated() {
                let expected = try preEncode.mean(in: rect)
                let actual = try decodedPixels.mean(in: rect)
                for channel in 0..<3 {
                    XCTAssertEqual(actual[channel], expected[channel], accuracy: 6,
                                   "\(seconds)s \(position) patch \(patchIndex) channel \(channel)")
                }
                patchResults.append(["index": patchIndex, "preEncodeRGB": expected, "decodedRGB": actual])
            }
            evidence.append(["position": position, "frameIndex": index, "scenePhase": phase,
                             "requestedSeconds": requested.seconds, "actualSeconds": actualTime.seconds,
                             "conversionMeanRGBError": conversion.mean, "conversionP99RGBError": conversion.p99,
                             "codecMeanRGBError": codec.mean, "codecP99RGBError": codec.p99,
                             "codecMaximumRGBError": codec.maximum, "textRegionCodecMeanRGBError": codecText.mean,
                             "sourceToDecodedMeanRGBError": endToEnd.mean, "sourceToDecodedP99RGBError": endToEnd.p99,
                             "sourceToDecodedMaximumRGBError": endToEnd.maximum,
                             "overlaySignalMeanRGB": overlaySignal.mean,
                             "decodedColorSpace": cg.colorSpace?.name as String? ?? "unknown",
                             "patches": patchResults])
            try keepPNG(references[phase], name: "\(seconds)s-\(position)-reference-sRGB", in: self)
            try keepPNG(SRGBRaster.flatten(UIImage(cgImage: cg), on: .black), name: "\(seconds)s-\(position)-decoded-sRGB", in: self)
            try keepPNG(SRGBRaster.flatten(UIImage(cgImage: controlCG), on: .black), name: "\(seconds)s-\(position)-textfree-control", in: self)
        }
        for (file, label) in [(url, "overlay"), (textFreeURL, "textfree-control")] {
            let movie = XCTAttachment(contentsOfFile: file)
            movie.name = "\(seconds)s-\(label)-\(selectedPolicy.rawValue).mov"
            movie.lifetime = .keepAlways
            add(movie)
        }
        try keepJSON(["seconds": seconds, "duration": duration, "width": Int(size.width), "height": Int(size.height),
                      "fps": rate, "sampleCount": samples.count, "firstPTS": samples.first, "lastPTS": samples.last,
                      "expectedLastPTS": duration - frameDuration, "strictlyIncreasingPTS": samples.strictlyIncreasing,
                      "colorPolicy": selectedPolicy.rawValue,
                      "colorPolicyDescription": "sRGB source -> CVImageBuffer attachment-derived 709 CGContext -> tagged 709 H.264 -> sRGB",
                      "codecLimits": ["meanRGBError": 3, "p99RGBError": 16, "textRegionMeanRGBError": 4, "solidPatchChannelError": 6],
                      "sourceLimits": ["preEncodeMeanRGBError": 1, "preEncodeP99RGBError": 3,
                                       "decodedMeanRGBError": 3, "decodedP99RGBError": 16],
                      "frames": evidence] as [String: Any], name: "\(seconds)s-video-metrics", in: self)
    }

    private static let textRegion = CGRect(x: 110, y: 100, width: 500, height: 190)

    private static let patchRects = [CGRect(x: 24, y: 24, width: 32, height: 32),
                                     CGRect(x: 664, y: 24, width: 32, height: 32),
                                     CGRect(x: 24, y: 304, width: 32, height: 32),
                                     CGRect(x: 664, y: 304, width: 32, height: 32)]

    /// Read the pre-encode buffer back through Core Image into sRGB, so the encoder input
    /// can be compared with what came out of the decoder.
    private func makeReadback(_ buffer: CVPixelBuffer) throws -> UIImage {
        let image = CIImage(cvPixelBuffer: buffer)
        let context = CIContext(options: [.workingColorSpace: SRGBRaster.space])
        guard let cg = context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: SRGBRaster.space) else {
            throw ProbeError.readback
        }
        return UIImage(cgImage: cg)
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

    private func writeVideo(_ references: [UIImage], to url: URL, frameCount: Int, policy: SDRColorPolicy = .legacyITU709) async throws {
        let rec709 = try policy.drawingSpace()
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: policy.videoProperties,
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
            let deadline = Date().addingTimeInterval(120)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? ProbeError.writerStalled }
                guard Date() < deadline else { throw ProbeError.writerStalled }
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            try autoreleasepool {
                let phase = min(2, index * 3 / frameCount)
                let buffer = try makeBuffer(image: references[phase], pool: pool, colorSpace: rec709)
                policy.attach(to: buffer)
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
        // CGContext performs the sRGB -> Rec.709 conversion here; the test measures it.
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
            // Run 48248886632 showed a trailing zero-sample marker buffer stamped at the track end.
            // It is not a frame, so it must not count as the last presentation time.
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            let seconds = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if count == 0 { first = seconds } else if seconds <= last { increasing = false }
            last = seconds
            count += CMSampleBufferGetNumSamples(sample)
        }
        guard reader.status == .completed else { throw reader.error ?? ProbeError.reader }
        return (count, first, last, increasing)
    }
}
