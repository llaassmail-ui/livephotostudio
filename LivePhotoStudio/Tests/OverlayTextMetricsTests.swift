import XCTest
@testable import LivePhotoStudio

/// Pins the invariant that the preview and the renderer agree on text size.
final class OverlayTextMetricsTests: XCTestCase {
    private let render = CGSize(width: 1080, height: 1920)

    func testNoResizeKeepsBaseSize() {
        let size = OverlayTextMetrics.outputFontSize(base: 60, normalizedWidth: OverlayTextMetrics.referenceWidth)
        XCTAssertEqual(size, 60, accuracy: 1e-9)
    }

    func testResizingScalesFontProportionally() {
        XCTAssertEqual(OverlayTextMetrics.outputFontSize(base: 60, normalizedWidth: 0.4), 30, accuracy: 1e-9)
        XCTAssertEqual(OverlayTextMetrics.outputFontSize(base: 60, normalizedWidth: 1.6), 120, accuracy: 1e-9)
    }

    func testInvalidWidthFallsBackToReference() {
        for bad in [0.0, -1.0, Double.nan, Double.infinity] {
            let size = OverlayTextMetrics.outputFontSize(base: 60, normalizedWidth: bad)
            XCTAssertEqual(size, 60, accuracy: 1e-9, "width \(bad) should fall back")
        }
    }

    /// The core guarantee: scaling the preview font back up to video pixels reproduces the
    /// renderer's size exactly. If this fails, exported text looks bigger or smaller.
    func testPreviewAndOutputAgreeAtAnyScreenScale() {
        for screenWidth in [320.0, 390.0, 430.0, 768.0] {
            for width in [0.2, 0.4, 0.8, 1.2] {
                let output = OverlayTextMetrics.outputFontSize(base: 60, normalizedWidth: width)
                let preview = OverlayTextMetrics.previewFontSize(
                    outputFontSize: output, canvasWidth: screenWidth, renderWidth: Double(render.width)
                )
                let roundTrip = preview * Double(render.width) / screenWidth
                XCTAssertEqual(roundTrip, output, accuracy: 1e-9, "screen \(screenWidth) width \(width)")
            }
        }
    }

    func testPreviewDegenerateInputsAreSafe() {
        let size = OverlayTextMetrics.previewFontSize(outputFontSize: 60, canvasWidth: 0, renderWidth: 1080)
        XCTAssertEqual(size, 60, accuracy: 1e-9)
        let size2 = OverlayTextMetrics.previewFontSize(outputFontSize: 60, canvasWidth: 390, renderWidth: 0)
        XCTAssertEqual(size2, 60, accuracy: 1e-9)
        XCTAssertTrue(OverlayTextMetrics.previewFontSize(
            outputFontSize: 60, canvasWidth: .nan, renderWidth: .nan
        ).isFinite)
    }

    func testConvenienceOverloadMatchesTwoStep() {
        for width in [0.3, 0.8, 1.5] {
            let direct = OverlayTextMetrics.previewFontSize(
                base: 60, normalizedWidth: width, canvasWidth: 390, renderWidth: 1080
            )
            let output = OverlayTextMetrics.outputFontSize(base: 60, normalizedWidth: width)
            let twoStep = OverlayTextMetrics.previewFontSize(
                outputFontSize: output, canvasWidth: 390, renderWidth: 1080
            )
            XCTAssertEqual(direct, twoStep, accuracy: 1e-9)
        }
    }
}
