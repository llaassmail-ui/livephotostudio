import XCTest
@testable import LivePhotoStudio

final class MediaTimingTests: XCTestCase {
    func testOutputLimitAfterSpeed() throws {
        XCTAssertEqual(try MediaTiming(sourceDuration: 40, duration: 30, speed: 2).outputDuration, 15)
        XCTAssertEqual(try MediaTiming(sourceDuration: 40, duration: 7.5, speed: 0.5).outputDuration, 15)
        XCTAssertThrowsError(try MediaTiming(sourceDuration: 40, duration: 8, speed: 0.5))
    }
    func testSpeedsAndRoundTrip() throws {
        for speed in [0.5, 1.0, 1.5, 2.0] {
            let t = try MediaTiming(sourceDuration: 40, start: 5, duration: 6, speed: speed)
            XCTAssertEqual(t.outputDuration, 6 / speed, accuracy: 0.000001)
            XCTAssertEqual(t.outputTime(forSourceTime: t.sourceTime(forOutputTime: 1.25)), 1.25, accuracy: 0.000001)
        }
    }
    func testInvalidValues() {
        for total in [0.0, -1, .nan, .infinity] { XCTAssertThrowsError(try MediaTiming(sourceDuration: total)) }
        XCTAssertThrowsError(try MediaTiming(sourceDuration: 4, start: -1, duration: 2))
        XCTAssertThrowsError(try MediaTiming(sourceDuration: 4, start: 3, duration: 2))
        XCTAssertThrowsError(try MediaTiming(sourceDuration: 4, duration: 0))
        XCTAssertThrowsError(try MediaTiming(sourceDuration: 4, speed: 0))
        XCTAssertThrowsError(try MediaTiming(sourceDuration: 4, speed: 1.25))
    }
    func testCoverAndBoundary() throws {
        let t = try MediaTiming(sourceDuration: 3)
        XCTAssertEqual(try t.clampedCoverTime(-1), 0)
        XCTAssertEqual(try t.clampedCoverTime(3), 3 - 1.0 / 30, accuracy: 0.000001)
        XCTAssertThrowsError(try t.clampedCoverTime(.nan))
        XCTAssertThrowsError(try t.clampedCoverTime(0, frameDuration: 0))
        XCTAssertEqual(try MediaTiming(sourceDuration: 0.01).clampedCoverTime(1), 0)
        XCTAssertNoThrow(try MediaTiming(sourceDuration: 15))
        XCTAssertThrowsError(try MediaTiming(sourceDuration: 15.001))
    }
    func testTrimStartOffsetMapping() throws {
        // A non-zero trim start must shift both directions of the time mapping.
        let t = try MediaTiming(sourceDuration: 60, start: 10, duration: 4, speed: 2)
        XCTAssertEqual(t.sourceTime(forOutputTime: 0), 10)
        XCTAssertEqual(t.sourceTime(forOutputTime: 1), 12)
        XCTAssertEqual(t.outputTime(forSourceTime: 10), 0)
        XCTAssertEqual(t.outputDuration, 2)
    }
    func testCoverClampsWithinComposedVideo() throws {
        // Cover is requested against the OUTPUT timeline and must stay inside the real file.
        let t = try MediaTiming(sourceDuration: 40, duration: 20, speed: 2)
        XCTAssertEqual(t.outputDuration, 10)
        XCTAssertLessThanOrEqual(try t.clampedCoverTime(99), 10)
        XCTAssertGreaterThanOrEqual(try t.clampedCoverTime(-5), 0)
    }
}
