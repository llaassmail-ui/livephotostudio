import XCTest
@testable import LivePhotoStudio

final class GIFTimingTests: XCTestCase {
    func testEvenSpacing() throws {
        let t = try GIFTiming.keyTimes(delays: [0.1, 0.1, 0.1, 0.1])
        XCTAssertEqual(t.count, 5)
        XCTAssertEqual(t.first, 0)
        XCTAssertEqual(t.last, 1)
        XCTAssertEqual(t[2], 0.5, accuracy: 1e-12)
    }
    func testUnevenDelaysAreHonoured() throws {
        let t = try GIFTiming.keyTimes(delays: [0.5, 0.25, 0.25])
        XCTAssertEqual(t[1], 0.5, accuracy: 1e-12)
        XCTAssertEqual(t[2], 0.75, accuracy: 1e-12)
    }
    func testInvalidDelaysAreRepaired() throws {
        let t = try GIFTiming.keyTimes(delays: [0, -1, .nan, .infinity, 0.2])
        XCTAssertEqual(t.count, 6)
        XCTAssertTrue(zip(t, t.dropFirst()).allSatisfy { $0 < $1 })
        XCTAssertEqual(t.last, 1)
    }
    func testSingleFrame() throws {
        let t = try GIFTiming.keyTimes(delays: [0.3])
        XCTAssertEqual(t.count, 2)
        XCTAssertEqual(t.first, 0)
        XCTAssertEqual(t.last, 1)
    }
    func testEmptyThrows() {
        XCTAssertThrowsError(try GIFTiming.keyTimes(delays: []))
    }
    func testKeyTimesStayInRange() throws {
        for delays in [[0.1], [0.01, 0.02, 0.03], [1.0, 0.001, 0.5]] {
            let t = try GIFTiming.keyTimes(delays: delays)
            XCTAssertTrue(t.allSatisfy { $0 >= 0 && $0 <= 1 })
        }
    }
}

final class OverlayLayoutTests: XCTestCase {
    private let portrait = CGSize(width: 1080, height: 1920)
    func testSquareKeepsPixelAspect() throws {
        let s = try OverlayLayout.normalizedSize(aspect: 1, canvas: portrait)
        XCTAssertEqual(Double(s.width * portrait.width), Double(s.height * portrait.height), accuracy: 1e-6)
        XCTAssertLessThanOrEqual(s.width, 0.5)
        XCTAssertLessThanOrEqual(s.height, 0.5)
    }
    func testTallStickerClampedByHeight() throws {
        let s = try OverlayLayout.normalizedSize(aspect: 4, canvas: portrait)
        XCTAssertLessThanOrEqual(s.height, 0.5 + 1e-9)
    }
    func testWideStickerClampedByWidth() throws {
        let s = try OverlayLayout.normalizedSize(aspect: 0.25, canvas: portrait)
        XCTAssertLessThanOrEqual(s.width, 0.5 + 1e-9)
    }
    func testInvalidCanvasThrows() {
        XCTAssertThrowsError(try OverlayLayout.normalizedSize(aspect: 1, canvas: CGSize(width: 0, height: 100)))
        XCTAssertThrowsError(try OverlayLayout.normalizedSize(aspect: 1, canvas: CGSize(width: -5, height: 100)))
        XCTAssertThrowsError(try OverlayLayout.normalizedSize(aspect: 1, canvas: CGSize(width: CGFloat.nan, height: 100)))
    }
    func testBadAspectFallsBack() throws {
        for bad in [0.0, -2.0, Double.nan, Double.infinity] {
            let s = try OverlayLayout.normalizedSize(aspect: bad, canvas: portrait)
            XCTAssertTrue(s.width.isFinite && s.height.isFinite && s.width > 0 && s.height > 0)
        }
    }
}
