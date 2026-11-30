import XCTest
@testable import LivePhotoStudio

final class LivePhotoSaveOutcomeTests: XCTestCase {
    func testNoReadAccessIsNeverReportedAsConfirmed() {
        // Without read access we cannot inspect the asset, so must not claim success.
        XCTAssertEqual(
            LivePhotoSaveOutcome.classify(canReadLibrary: false, found: true, isLivePhoto: true),
            .savedUnverified
        )
        XCTAssertEqual(
            LivePhotoSaveOutcome.classify(canReadLibrary: false, found: false, isLivePhoto: false),
            .savedUnverified
        )
    }

    func testFoundLivePhotoIsConfirmed() {
        XCTAssertEqual(
            LivePhotoSaveOutcome.classify(canReadLibrary: true, found: true, isLivePhoto: true),
            .confirmedLivePhoto
        )
    }

    func testFoundStillImageIsNotClaimedAsLivePhoto() {
        // This is the failure this check exists for: a pairing mistake yields a still.
        XCTAssertEqual(
            LivePhotoSaveOutcome.classify(canReadLibrary: true, found: true, isLivePhoto: false),
            .savedAsStillImage
        )
    }

    func testMissingAssetIsReported() {
        XCTAssertEqual(
            LivePhotoSaveOutcome.classify(canReadLibrary: true, found: false, isLivePhoto: false),
            .savedButNotFound
        )
        XCTAssertEqual(
            LivePhotoSaveOutcome.classify(canReadLibrary: true, found: false, isLivePhoto: true),
            .savedButNotFound
        )
    }

    func testMessagesNeverClaimUnverifiedSuccess() {
        let confirmed = LivePhotoSaveOutcome.confirmedLivePhoto.message
        XCTAssertTrue(confirmed.contains("已保存"), "confirmed message should state success")

        for outcome in [LivePhotoSaveOutcome.savedAsStillImage, .savedUnverified, .savedButNotFound] {
            XCTAssertNotEqual(outcome.message, confirmed, "unverified outcomes must not reuse the success claim")
        }
        // The unverified wording must not assert it is a Live Photo.
        XCTAssertFalse(LivePhotoSaveOutcome.savedUnverified.message.contains("实况照片已保存"))
        XCTAssertTrue(LivePhotoSaveOutcome.savedAsStillImage.message.contains("未识别"))
    }

    func testEveryOutcomeHasNonEmptyMessage() {
        for outcome in [LivePhotoSaveOutcome.confirmedLivePhoto, .savedAsStillImage, .savedUnverified, .savedButNotFound] {
            XCTAssertFalse(outcome.message.isEmpty)
        }
    }
}
