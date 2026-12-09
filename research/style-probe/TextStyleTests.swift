import XCTest
import UIKit
@testable import StyleProbe

@MainActor
final class TextStyleTests: XCTestCase {
    func testRenderKeyIncludesAllFieldsTextAndResolution() {
        let base = TextStyle()
        let key = TextRenderKey(text: "中文 Abc", style: base, width: 360, height: 400)
        let equalKey = TextRenderKey(text: key.text, style: base, width: key.width, height: key.height)
        XCTAssertEqual(key, equalKey)
        XCTAssertEqual(key.hashValue, equalKey.hashValue)
        var keys: Set<TextRenderKey> = [key]
        XCTAssertFalse(keys.insert(equalKey).inserted)
        var variants: [TextStyle] = []
        var s = base; s.bold = true; variants.append(s)
        s = base; s.fontName = "Helvetica"; variants.append(s)
        s = base; s.fontSize = 32; variants.append(s)
        s = base; s.foreground = .black; variants.append(s)
        s = base; s.stroke = .white; variants.append(s)
        s = base; s.strokeWidth = 2; variants.append(s)
        s = base; s.shadow = .black; variants.append(s)
        s = base; s.shadowBlur = 3; variants.append(s)
        s = base; s.shadowX = 3; variants.append(s)
        s = base; s.shadowY = -3; variants.append(s)
        s = base; s.background = .black; variants.append(s)
        s = base; s.padding = 16; variants.append(s)
        s = base; s.cornerRadius = 12; variants.append(s)
        s = base; s.opacity = 0.5; variants.append(s)
        s = base; s.alignment = 0; variants.append(s)
        for variant in variants {
            let other = TextRenderKey(text: key.text, style: variant, width: key.width, height: key.height)
            XCTAssertNotEqual(key, other)
            XCTAssertTrue(keys.insert(other).inserted)
        }
        for other in [TextRenderKey(text: "不同内容", style: base, width: 360, height: 400),
                      TextRenderKey(text: key.text, style: base, width: 720, height: 400),
                      TextRenderKey(text: key.text, style: base, width: 360, height: 401)] {
            XCTAssertNotEqual(key, other)
            XCTAssertTrue(keys.insert(other).inserted)
        }
    }

    func testNamedFontSupportsBoldAndMissingFontFallsBack() throws {
        let renderer = StyledTextRenderer()
        var style = TextStyle()
        style.fontName = "Helvetica"; style.bold = true
        XCTAssertTrue(try renderer.resolvedFont(style).fontDescriptor.symbolicTraits.contains(.traitBold))
        style.fontName = "Definitely-Missing-Probe-Font"
        XCTAssertTrue(try renderer.resolvedFont(style).fontDescriptor.symbolicTraits.contains(.traitBold))
    }

    func testSRGBEightBitPremultipliedFormatAndCornerOrder() throws {
        let image = try SRGBRaster.image(width: 160, height: 120) { context in
            for (rect, color) in [(CGRect(x: 0, y: 0, width: 80, height: 60), RGBA(r: 1, g: 0, b: 0, a: 0.5)),
                                  (CGRect(x: 80, y: 0, width: 80, height: 60), RGBA(r: 0, g: 1, b: 0, a: 1)),
                                  (CGRect(x: 0, y: 60, width: 80, height: 60), RGBA(r: 0, g: 0, b: 1, a: 1))] {
                context.setFillColor(color.cgColor); context.fill(rect)
            }
        }
        let cg = try XCTUnwrap(image.cgImage)
        XCTAssertEqual(cg.width, 160); XCTAssertEqual(cg.height, 120)
        XCTAssertEqual(cg.bitsPerComponent, 8); XCTAssertEqual(cg.bitsPerPixel, 32)
        XCTAssertEqual(cg.alphaInfo, .premultipliedLast)
        XCTAssertEqual(cg.colorSpace?.name, CGColorSpace.sRGB)
        let pixels = try ProbePixels(image)
        XCTAssertEqual(pixels.rgba(20, 20), [128, 0, 0, 128])
        XCTAssertEqual(pixels.rgba(120, 20), [0, 255, 0, 255])
        XCTAssertEqual(pixels.rgba(20, 90), [0, 0, 255, 255])
        XCTAssertEqual(pixels.rgba(120, 90), [0, 0, 0, 0])
        for i in stride(from: 0, to: pixels.bytes.count, by: 4) {
            for c in 0..<3 { XCTAssertLessThanOrEqual(pixels.bytes[i + c], pixels.bytes[i + 3]) }
        }
    }

    func testForegroundAlphaAndCoverageAreAppliedOnlyOnce() throws {
        let renderer = StyledTextRenderer()
        var style = TextStyle(); style.fontSize = 90
        let opaque = try ProbePixels(renderer.image(TextRenderKey(text: "H", style: style, width: 360, height: 240)))
        XCTAssertEqual(stride(from: 3, to: opaque.bytes.count, by: 4).map { opaque.bytes[$0] }.max(), 255)
        var rows: [[String: Any]] = []
        for foregroundAlpha in [0.0, 0.25, 0.5, 1.0] {
            for opacity in [0.0, 0.4, 0.8, 1.0] {
                style.foreground = RGBA(r: 1, g: 1, b: 1, a: foregroundAlpha); style.opacity = opacity
                let actual = try ProbePixels(renderer.image(TextRenderKey(text: "H", style: style, width: 360, height: 240)))
                var maxError = 0; var maximumAlpha = 0
                for i in stride(from: 3, to: actual.bytes.count, by: 4) {
                    let expected = Double(opaque.bytes[i]) * foregroundAlpha * opacity
                    maxError = max(maxError, Int(abs(Double(actual.bytes[i]) - expected).rounded()))
                    maximumAlpha = max(maximumAlpha, Int(actual.bytes[i]))
                }
                XCTAssertLessThanOrEqual(maxError, 2, "f=\(foregroundAlpha), p=\(opacity)")
                XCTAssertEqual(Double(maximumAlpha), 255 * foregroundAlpha * opacity, accuracy: 2)
                rows.append(["foregroundAlpha": foregroundAlpha, "opacity": opacity, "maximumAlpha": maximumAlpha, "maximumErrorLSB": maxError])
            }
        }
        try keepJSON(rows, name: "alpha-matrix", in: self)
    }

    func testOpacityAppliesToTheCompleteCompositeGroup() throws {
        let renderer = StyledTextRenderer()
        var style = TextStyle()
        style.foreground = RGBA(r: 0.9, g: 0.6, b: 0.2, a: 0.6)
        style.background = RGBA(r: 0.1, g: 0.3, b: 0.7, a: 0.5)
        style.strokeWidth = 3; style.shadow = .black; style.shadowBlur = 5; style.shadowX = -3; style.shadowY = 3
        let full = try ProbePixels(renderer.image(TextRenderKey(text: "Group 组", style: style, width: 720, height: 400)))
        style.opacity = 0.4
        let faded = try ProbePixels(renderer.image(TextRenderKey(text: "Group 组", style: style, width: 720, height: 400)))
        var maxError = 0.0
        for i in full.bytes.indices { maxError = max(maxError, abs(Double(faded.bytes[i]) - Double(full.bytes[i]) * 0.4)) }
        XCTAssertLessThanOrEqual(maxError, 2)
        style.opacity = 0
        let clear = try ProbePixels(renderer.image(TextRenderKey(text: "Group 组", style: style, width: 720, height: 400)))
        XCTAssertTrue(clear.bytes.allSatisfy { $0 == 0 })
    }

    func testBackgroundAlphaAndPreEncodingCompositing() throws {
        let renderer = StyledTextRenderer()
        var style = TextStyle()
        style.background = RGBA(r: 0.1, g: 0.3, b: 0.7, a: 0.5); style.opacity = 0.8
        let overlay = try renderer.image(TextRenderKey(text: "", style: style, width: 720, height: 360))
        let transparent = try ProbePixels(overlay)
        XCTAssertEqual(Double(transparent.rgba(360, 180)[3]), 102, accuracy: 1)
        var rows: [[String: Any]] = []
        for background in [RGBA.white, .black, RGBA(r: 0.2, g: 0.5, b: 0.8, a: 1)] {
            let actual = try ProbePixels(SRGBRaster.flatten(overlay, on: background))
            let center = actual.rgba(360, 180)
            let expected = zip([0.1, 0.3, 0.7], [background.r, background.g, background.b]).map { (color, base) in (color * 0.4 + base * 0.6) * 255 }
            for channel in 0..<3 { XCTAssertEqual(Double(center[channel]), expected[channel], accuracy: 2) }
            XCTAssertEqual(center[3], 255)
            rows.append(["background": [background.r, background.g, background.b], "centerRGBA": center, "expectedRGB": expected])
        }
        try keepJSON(rows, name: "background-alpha-and-flatten", in: self)
    }

    func testLongUnicodeAndLargeEffectsFitWithoutVisibleClipping() throws {
        let renderer = StyledTextRenderer()
        let strings = [String(repeating: "长中文边界验证，不要静默丢字。", count: 5),
                       "👩🏽‍💻 👨‍👩‍👧‍👦 🇨🇳 ❤️ e\u{301} A\u{30A}\nEmoji与组合字符", String(repeating: "LongNoSpace", count: 10)]
        var rows: [[String: Any]] = []
        for (index, text) in strings.enumerated() {
            var style = TextStyle(); style.fontSize = 26; style.strokeWidth = 3
            style.shadow = .black; style.shadowBlur = 5; style.shadowX = index % 2 == 0 ? -6 : 6; style.shadowY = index % 2 == 0 ? 7 : -7
            let metrics = try renderer.measure(text: text, style: style, width: 720)
            XCTAssertEqual(metrics.utf16Count, text.utf16.count)
            XCTAssertEqual(metrics.laidOutUTF16Count, text.utf16.count)
            let key = TextRenderKey(text: text, style: style, width: 720, height: metrics.requiredPixelHeight)
            try assertNoVisibleClipping(renderer: renderer, key: key, name: "unicode-\(index)")
            rows.append(["case": index, "utf16": metrics.utf16Count, "laidOut": metrics.laidOutUTF16Count, "lines": metrics.lineCount, "height": metrics.requiredPixelHeight])
        }
        var huge = TextStyle(); huge.fontSize = 64; huge.strokeWidth = 12
        huge.shadow = .black; huge.shadowBlur = 12; huge.shadowX = -14; huge.shadowY = 18; huge.padding = 4
        let metrics = try renderer.measure(text: "边界", style: huge, width: 720)
        try assertNoVisibleClipping(renderer: renderer, key: TextRenderKey(text: "边界", style: huge, width: 720, height: metrics.requiredPixelHeight), name: "large-effects")
        try keepJSON(rows, name: "unicode-layout", in: self)
    }

    func testOversizeInvalidStyleAndNoSpaceFailExplicitly() throws {
        let renderer = StyledTextRenderer()
        let base = TextStyle()
        for width in [0, -1, Int.max, 4097] {
            XCTAssertThrowsError(try renderer.image(TextRenderKey(text: "x", style: base, width: width, height: 200)))
        }
        XCTAssertThrowsError(try renderer.image(TextRenderKey(text: "x", style: base, width: 4096, height: 4096)))
        var invalid = base; invalid.fontSize = .nan
        XCTAssertThrowsError(try renderer.image(TextRenderKey(text: "x", style: invalid, width: 360, height: 200)))
        invalid = base; invalid.opacity = .infinity
        XCTAssertThrowsError(try renderer.image(TextRenderKey(text: "x", style: invalid, width: 360, height: 200)))
        invalid = base; invalid.padding = -1
        XCTAssertThrowsError(try renderer.image(TextRenderKey(text: "x", style: invalid, width: 360, height: 200)))
        invalid = base; invalid.foreground = RGBA(r: .nan, g: 1, b: 1, a: 1)
        XCTAssertThrowsError(try renderer.image(TextRenderKey(text: "x", style: invalid, width: 360, height: 200)))
        invalid = base; invalid.shadow = .black; invalid.shadowBlur = 60
        XCTAssertThrowsError(try renderer.image(TextRenderKey(text: "x", style: invalid, width: 360, height: 200))) { error in
            XCTAssertEqual(error as? StyledTextRenderer.Failure, .noTextArea)
        }
        let measured = try renderer.measure(text: "最后一行不可被裁掉\n第二行", style: base, width: 360)
        XCTAssertThrowsError(try renderer.image(TextRenderKey(text: "最后一行不可被裁掉\n第二行", style: base, width: 360, height: measured.requiredPixelHeight - 1))) { error in
            XCTAssertEqual(error as? StyledTextRenderer.Failure, .doesNotFit(requiredHeight: measured.requiredPixelHeight))
        }
        XCTAssertThrowsError(try renderer.image(TextRenderKey(text: String(repeating: "文", count: 4097), style: base, width: 360, height: 200))) { error in
            XCTAssertEqual(error as? StyledTextRenderer.Failure, .textTooLong)
        }
    }

    func testInactiveShadowDoesNotConsumeLayoutSpace() throws {
        let renderer = StyledTextRenderer()
        var style = TextStyle()
        let initial = try renderer.measure(text: "透明阴影", style: style, width: 360)
        style.shadowBlur = 100; style.shadowX = -100; style.shadowY = 100
        let result = try renderer.measure(text: "透明阴影", style: style, width: 360)
        XCTAssertEqual(initial.requiredPixelHeight, result.requiredPixelHeight)
        _ = try renderer.image(TextRenderKey(text: "透明阴影", style: style, width: 360, height: initial.requiredPixelHeight))
    }

    func testHorizontalShadowDirectionAndPixelScaling() throws {
        try assertShadowDirectionAndPixelScaling(horizontal: true)
    }

    func testVerticalShadowDirectionAndPixelScaling() throws {
        try assertShadowDirectionAndPixelScaling(horizontal: false)
    }

    private func assertShadowDirectionAndPixelScaling(horizontal: Bool) throws {
        let renderer = StyledTextRenderer()
        let distance = 64.0 // Separate the shadow from the 40-point H on either axis.
        var style = TextStyle()
        style.fontSize = 40; style.foreground = .white
        style.shadow = RGBA(r: 1, g: 0, b: 0, a: 1); style.shadowBlur = 0
        var baselineStyle = style
        baselineStyle.shadow = .clear
        // Active shadows add max(abs(x), abs(y)) to the layout inset. Match that
        // margin explicitly so layout movement cannot masquerade as a shadow offset.
        baselineStyle.padding += distance
        var referenceOffsets: [Double] = []
        var rows: [[String: Any]] = []
        for width in [360, 720] {
            let scale = Double(width) / 360
            let height = Int(240 * scale)
            let baseline = try ProbePixels(renderer.image(TextRenderKey(text: "H", style: baselineStyle, width: width, height: height)))
            let white = try inkCentroid(baseline, redShadow: false)
            var offsets: [Double] = []
            for sign in [-1.0, 1.0] {
                style.shadowX = horizontal ? sign * distance : 0
                style.shadowY = horizontal ? 0 : sign * distance
                let pixels = try ProbePixels(renderer.image(TextRenderKey(text: "H", style: style, width: width, height: height)))
                let foreground = try inkCentroid(pixels, redShadow: false)
                let shadow = try inkCentroid(pixels, redShadow: true)
                let dx = shadow.x - white.x
                let dy = shadow.y - white.y
                let label = "width=\(width), offset=(\(style.shadowX), \(style.shadowY))"
                // Coverage-weighted centroids allow edge antialiasing differences.
                XCTAssertEqual(foreground.x, white.x, accuracy: 1, label)
                XCTAssertEqual(foreground.y, white.y, accuracy: 1, label)
                XCTAssertEqual(dx, style.shadowX * scale, accuracy: 1, label)
                XCTAssertEqual(dy, style.shadowY * scale, accuracy: 1, label)
                XCTAssertTrue(stride(from: 0, to: pixels.bytes.count, by: 4).contains {
                    pixels.bytes[$0] == 255 && pixels.bytes[$0 + 1] == 0 && pixels.bytes[$0 + 3] == 255
                }, label + " must contain an opaque red shadow interior")
                offsets.append(horizontal ? dx : dy)
                rows.append(["width": width, "shadowX": style.shadowX, "shadowY": style.shadowY,
                             "centroidDeltaX": dx, "centroidDeltaY": dy])
            }
            XCTAssertEqual(offsets[1] - offsets[0], 2 * distance * scale, accuracy: 2)
            if referenceOffsets.isEmpty {
                referenceOffsets = offsets
            } else {
                for index in offsets.indices {
                    XCTAssertEqual(offsets[index] / scale, referenceOffsets[index], accuracy: 0.75,
                                   "360/720 logical shadow displacement must agree")
                }
            }
        }
        try keepJSON(rows, name: horizontal ? "shadow-x-centroids" : "shadow-y-centroids", in: self)
    }

    private func inkCentroid(_ pixels: ProbePixels, redShadow: Bool) throws -> (x: Double, y: Double) {
        var mass = 0.0; var weightedX = 0.0; var weightedY = 0.0
        for y in 0..<pixels.height {
            for x in 0..<pixels.width {
                let index = (y * pixels.width + x) * 4
                // White contributes equally to R/G; subtract it to isolate red.
                // Green alone measures the white text against transparent/red pixels.
                let green = Int(pixels.bytes[index + 1])
                let weight = Double(redShadow ? max(0, Int(pixels.bytes[index]) - green) : green)
                mass += weight
                weightedX += (Double(x) + 0.5) * weight
                weightedY += (Double(y) + 0.5) * weight
            }
        }
        XCTAssertGreaterThan(mass, 255, "Expected visible \(redShadow ? "red shadow" : "white text") coverage")
        return try XCTUnwrap(mass > 0 ? (x: weightedX / mass, y: weightedY / mass) : nil)
    }

    private func assertNoVisibleClipping(renderer: StyledTextRenderer, key: TextRenderKey, name: String) throws {
        let image = try renderer.image(key)
        let normal = try ProbePixels(image)
        let bleed = 64
        let expanded = try ProbePixels(renderer.imageWithBleed(key, pixels: bleed))
        var outsideMaximum = 0; var insideMaximumDifference = 0
        for y in 0..<expanded.height {
            for x in 0..<expanded.width {
                let alpha = Int(expanded.bytes[(y * expanded.width + x) * 4 + 3])
                if x < bleed || y < bleed || x >= bleed + normal.width || y >= bleed + normal.height {
                    outsideMaximum = max(outsideMaximum, alpha)
                } else {
                    let normalAlpha = Int(normal.bytes[((y - bleed) * normal.width + x - bleed) * 4 + 3])
                    insideMaximumDifference = max(insideMaximumDifference, abs(normalAlpha - alpha))
                }
            }
        }
        XCTAssertLessThanOrEqual(outsideMaximum, 1, name + " visible ink or effect outside canvas")
        XCTAssertLessThanOrEqual(insideMaximumDifference, 1, name + " changed inside canvas")
        XCTAssertTrue(stride(from: 3, to: normal.bytes.count, by: 4).contains { normal.bytes[$0] > 128 })
        try keepPNG(SRGBRaster.flatten(image, on: .white), name: name, in: self)
    }
}
