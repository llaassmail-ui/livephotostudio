import XCTest
@testable import LivePhotoStudio

/// The editor offers slider ranges from `TimingBounds`. These tests prove that every
/// value the UI can produce is accepted by `MediaTiming`, so a user never reaches the
/// export step only to be told the selection is invalid.
final class TimingBoundsTests: XCTestCase {
    private let durations: [Double] = [0.04, 0.5, 1, 3, 8, 15, 20, 30, 60, 300]
    private let speeds: [Double] = [0.5, 1, 1.5, 2]

    func testEverySpeedAndDurationAcceptsMaximumSelection() throws {
        for total in durations {
            for speed in speeds {
                let bounds = try TimingBounds(sourceDuration: total, speed: speed)
                var start = 0.0
                while start <= bounds.maxStart {
                    let length = try bounds.usableLength(from: start)
                    XCTAssertGreaterThan(length, 0, "no usable length at total \(total) speed \(speed) start \(start)")
                    // Must be accepted by the engine.
                    let timing = try MediaTiming(sourceDuration: total, start: start, duration: length, speed: speed)
                    XCTAssertLessThanOrEqual(timing.outputDuration, TimingBounds.maximumOutput + 1e-9)
                    // And the cover range derived from it must be valid.
                    let cover = try bounds.maxCover(for: length)
                    XCTAssertGreaterThanOrEqual(cover, 0)
                    XCTAssertNoThrow(try timing.clampedCoverTime(cover))
                    start += 1
                }
            }
        }
    }

    func testMaxLengthRespectsFifteenSecondOutput() throws {
        for speed in speeds {
            let bounds = try TimingBounds(sourceDuration: 300, speed: speed)
            let length = try bounds.usableLength(from: 0)
            let timing = try MediaTiming(sourceDuration: 300, start: 0, duration: length, speed: speed)
            XCTAssertLessThanOrEqual(timing.outputDuration, 15 + 1e-6)
        }
    }

    func testSlowSpeedStillCappedAtFifteenSecondsOutput() throws {
        // At 0.5x, 15 s of output only consumes 7.5 s of source.
        let bounds = try TimingBounds(sourceDuration: 60, speed: 0.5)
        let length = try bounds.usableLength(from: 0)
        XCTAssertEqual(length * 2, 15, accuracy: 1e-5)
    }

    func testStartAdvancesReduceUsableLength() throws {
        let bounds = try TimingBounds(sourceDuration: 10, speed: 1)
        XCTAssertGreaterThan(try bounds.usableLength(from: 0), try bounds.usableLength(from: 9))
        XCTAssertNoThrow(try bounds.usableLength(from: bounds.maxStart))
    }

    func testInvalidInputsRejected() {
        XCTAssertThrowsError(try TimingBounds(sourceDuration: 0, speed: 1))
        XCTAssertThrowsError(try TimingBounds(sourceDuration: .nan, speed: 1))
        XCTAssertThrowsError(try TimingBounds(sourceDuration: 0.01, speed: 1))
        XCTAssertThrowsError(try TimingBounds(sourceDuration: 10, speed: 1.25))
        XCTAssertThrowsError(try TimingBounds(sourceDuration: 10, speed: 0))
    }

    func testCoverNeverAtExclusiveEnd() throws {
        let bounds = try TimingBounds(sourceDuration: 4, speed: 1)
        for length in [0.1, 1.0, 2.0, 4.0] {
            let cover = try bounds.maxCover(for: length)
            let timing = try MediaTiming(sourceDuration: 4, start: 0, duration: length, speed: 1)
            XCTAssertLessThan(cover, timing.outputDuration)
        }
    }
}
