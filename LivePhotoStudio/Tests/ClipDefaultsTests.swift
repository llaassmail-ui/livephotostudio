import XCTest
@testable import LivePhotoStudio

final class ClipDefaultsTests: XCTestCase {
    func testLongVideoShortensToStandardClip() {
        XCTAssertEqual(ClipDefaults.initialLength(sourceDuration: 10), ClipDefaults.standardClip)
        XCTAssertEqual(ClipDefaults.initialLength(sourceDuration: 3), 3)
    }

    func testShortVideoKeepsItsOwnLength() {
        XCTAssertEqual(ClipDefaults.initialLength(sourceDuration: 1.5), 1.5, accuracy: 1e-9)
        XCTAssertEqual(ClipDefaults.initialLength(sourceDuration: 0.8), 0.8, accuracy: 1e-9)
    }

    func testUnusableSourceLengthsYieldZero() {
        XCTAssertEqual(ClipDefaults.initialLength(sourceDuration: 0), 0)
        XCTAssertEqual(ClipDefaults.initialLength(sourceDuration: -2), 0)
        XCTAssertEqual(ClipDefaults.initialLength(sourceDuration: .nan), 0)
        XCTAssertEqual(ClipDefaults.initialLength(sourceDuration: .infinity), 0)
    }

    func testCenteredStillSitsInTheMiddle() {
        let still = ClipDefaults.centeredStill(outputDuration: 3, frameDuration: 1.0 / 30)
        XCTAssertEqual(still, 1.5 - 1.0 / 60, accuracy: 1e-9)
        XCTAssertGreaterThan(still, 0)
    }

    func testCenteredStillStaysInsideEncodedFrames() {
        for duration in [0.05, 0.1, 0.5, 1, 3, 15] {
            let still = ClipDefaults.centeredStill(outputDuration: duration, frameDuration: 1.0 / 30)
            XCTAssertGreaterThanOrEqual(still, 0, "duration \(duration)")
            XCTAssertLessThanOrEqual(still, duration, "duration \(duration)")
        }
    }

    func testCenteredStillSurvivesDegenerateInput() {
        XCTAssertEqual(ClipDefaults.centeredStill(outputDuration: 0), 0)
        XCTAssertEqual(ClipDefaults.centeredStill(outputDuration: .nan), 0)
        // A bad frame duration must not produce a negative or out-of-range result.
        let still = ClipDefaults.centeredStill(outputDuration: 3, frameDuration: -1)
        XCTAssertGreaterThanOrEqual(still, 0)
        XCTAssertLessThanOrEqual(still, 3)
    }

    func testPlatformWindowBoundary() {
        XCTAssertFalse(ClipDefaults.exceedsPlatformWindow(3.0))
        XCTAssertFalse(ClipDefaults.exceedsPlatformWindow(ClipDefaults.platformWindow))
        XCTAssertTrue(ClipDefaults.exceedsPlatformWindow(3.21))
        XCTAssertTrue(ClipDefaults.exceedsPlatformWindow(15))
        XCTAssertFalse(ClipDefaults.exceedsPlatformWindow(.nan))
    }
}
