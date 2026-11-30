import XCTest
@testable import LivePhotoStudio

final class ComposedVideoPolicyTests: XCTestCase {
    func testRejectsEmptyAndNonFinite() {
        for bad in [0.0, -1.0, Double.nan, Double.infinity] {
            XCTAssertThrowsError(try ComposedVideoPolicy.validate(bad), "should reject \(bad)")
        }
    }

    func testAcceptsNormalDurations() {
        for good in [0.5, 1.0, 3.0, 10.0, 15.0] {
            XCTAssertNoThrow(try ComposedVideoPolicy.validate(good))
        }
    }

    func testAcceptsEncoderRoundingJustOverFifteen() {
        // A 15 s request commonly returns ~15.0-15.03 s after frame rounding.
        XCTAssertNoThrow(try ComposedVideoPolicy.validate(15.02))
        XCTAssertNoThrow(try ComposedVideoPolicy.validate(ComposedVideoPolicy.acceptedDuration))
        XCTAssertTrue(ComposedVideoPolicy.isWithinRoundingTolerance(15.02))
    }

    func testRejectsMateriallyTooLong() {
        XCTAssertThrowsError(try ComposedVideoPolicy.validate(16.0))
        XCTAssertThrowsError(try ComposedVideoPolicy.validate(ComposedVideoPolicy.acceptedDuration + 0.0001))
        XCTAssertFalse(ComposedVideoPolicy.isWithinRoundingTolerance(16.0))
        // Exactly 15 s is not "over the target", so not a rounding case.
        XCTAssertFalse(ComposedVideoPolicy.isWithinRoundingTolerance(15.0))
    }

    func testCoverTimeNeverLandsOnExclusiveEnd() {
        let duration = 3.0
        XCTAssertEqual(ComposedVideoPolicy.coverTime(0, duration: duration), 0)
        XCTAssertLessThan(ComposedVideoPolicy.coverTime(3, duration: duration), duration)
        XCTAssertLessThan(ComposedVideoPolicy.coverTime(100, duration: duration), duration)
        XCTAssertLessThan(ComposedVideoPolicy.coverTime(.nan, duration: duration), duration)
        XCTAssertEqual(ComposedVideoPolicy.coverTime(-5, duration: duration), 0)
    }

    func testCoverTimeDegenerateDuration() {
        XCTAssertEqual(ComposedVideoPolicy.coverTime(2, duration: 0), 0)
        XCTAssertEqual(ComposedVideoPolicy.coverTime(2, duration: .nan), 0)
    }

    func testCoverTimeVeryShortVideo() {
        // Shorter than one frame: must not return a negative time.
        let cover = ComposedVideoPolicy.coverTime(5, duration: 0.01)
        XCTAssertGreaterThanOrEqual(cover, 0)
        XCTAssertLessThan(cover, 0.01)
    }
}
