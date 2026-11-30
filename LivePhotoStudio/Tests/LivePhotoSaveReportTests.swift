import XCTest
@testable import LivePhotoStudio

final class LivePhotoSaveReportTests: XCTestCase {
    func testMessageKeepsOutcomeWording() {
        let report = LivePhotoSaveReport(outcome: .confirmedLivePhoto)
        XCTAssertTrue(report.message.contains(LivePhotoSaveOutcome.confirmedLivePhoto.message))
    }

    func testMeasurementsAreFormattedWithTwoDecimals() {
        let report = LivePhotoSaveReport(outcome: .confirmedLivePhoto,
                                         composedSeconds: 10, storedSeconds: 9.96, markerSeconds: 5)
        XCTAssertTrue(report.measurementSummary.contains("成片 10.00 秒"))
        XCTAssertTrue(report.measurementSummary.contains("相册实测 9.96 秒"))
        XCTAssertTrue(report.measurementSummary.contains("封面标记 5.00 秒"))
    }

    func testMissingStoredDurationIsStatedNotHidden() {
        let report = LivePhotoSaveReport(outcome: .confirmedLivePhoto, composedSeconds: 10)
        XCTAssertTrue(report.measurementSummary.contains("相册时长未能读取"))
    }

    func testUnverifiedOutcomeDoesNotClaimStoredDuration() {
        let report = LivePhotoSaveReport(outcome: .savedUnverified, composedSeconds: 10)
        XCTAssertFalse(report.measurementSummary.contains("相册时长未能读取"))
    }

    func testEmptyReportHasNoTrailingSeparator() {
        let report = LivePhotoSaveReport(outcome: .savedUnverified)
        XCTAssertEqual(report.measurementSummary, "")
        XCTAssertEqual(report.message, LivePhotoSaveOutcome.savedUnverified.message)
    }

    func testTruncationDetectedOnlyBeyondTolerance() {
        XCTAssertTrue(LivePhotoSaveReport(outcome: .confirmedLivePhoto,
                                          composedSeconds: 10, storedSeconds: 1).isTruncated)
        XCTAssertFalse(LivePhotoSaveReport(outcome: .confirmedLivePhoto,
                                           composedSeconds: 10, storedSeconds: 9.9).isTruncated)
        XCTAssertFalse(LivePhotoSaveReport(outcome: .confirmedLivePhoto,
                                           composedSeconds: 3, storedSeconds: 2.85).isTruncated)
    }

    func testTruncationNeedsBothValues() {
        XCTAssertFalse(LivePhotoSaveReport(outcome: .confirmedLivePhoto, composedSeconds: 10).isTruncated)
        XCTAssertFalse(LivePhotoSaveReport(outcome: .confirmedLivePhoto, storedSeconds: 1).isTruncated)
        XCTAssertFalse(LivePhotoSaveReport(outcome: .confirmedLivePhoto,
                                           composedSeconds: .nan, storedSeconds: 1).isTruncated)
    }

    func testNonFiniteValuesAreIgnored() {
        let report = LivePhotoSaveReport(outcome: .confirmedLivePhoto,
                                         composedSeconds: .infinity, storedSeconds: -3, markerSeconds: 0)
        XCTAssertEqual(report.measurementSummary, "相册时长未能读取")
    }
}
