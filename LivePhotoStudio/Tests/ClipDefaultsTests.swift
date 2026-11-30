import XCTest
@testable import LivePhotoStudio

final class ClipDefaultsTests: XCTestCase {
    func testLongVideoKeepsWholeClipUpToTheCap() {
        // A 10 s source must not be silently shortened: the product cap is on output.
        XCTAssertEqual(ClipDefaults.initialLength(sourceDuration: 10), 10, accuracy: 1e-9)
        XCTAssertEqual(ClipDefaults.initialLength(sourceDuration: 20), ClipDefaults.maximumClip)
        XCTAssertEqual(ClipDefaults.initialLength(sourceDuration: 15), 15, accuracy: 1e-9)
    }

    func testCapMatchesEngineLimit() {
        XCTAssertEqual(ClipDefaults.maximumClip, ComposedVideoPolicy.maximumOutput)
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

    func testDefaultStillIsTheFirstFrame() {
        XCTAssertEqual(ClipDefaults.initialStill(outputDuration: 10), 0)
        XCTAssertEqual(ClipDefaults.initialStill(outputDuration: 3), 0)
    }

    func testDefaultStillSurvivesDegenerateInput() {
        XCTAssertEqual(ClipDefaults.initialStill(outputDuration: 0), 0)
        XCTAssertEqual(ClipDefaults.initialStill(outputDuration: .nan), 0)
        XCTAssertEqual(ClipDefaults.initialStill(outputDuration: -1), 0)
    }
}
