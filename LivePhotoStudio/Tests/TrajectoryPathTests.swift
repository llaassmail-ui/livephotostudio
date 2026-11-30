import XCTest
@testable import LivePhotoStudio

final class TrajectoryPathTests: XCTestCase {
    private func point(_ t: Double, _ x: Double, _ y: Double) -> TrajectoryPoint {
        TrajectoryPoint(time: t, x: x, y: y)
    }

    func testUsablePointsSortsAndClamps() {
        let input = [point(2, 0.5, 0.5), point(-1, 1.4, -0.2), point(9, 0.2, 0.8)]
        let usable = TrajectoryPath.usablePoints(input, duration: 3)
        XCTAssertEqual(usable.count, 3)
        XCTAssertEqual(usable[0].time, 0)
        XCTAssertEqual(usable[0].x, 1)
        XCTAssertEqual(usable[0].y, 0)
        XCTAssertEqual(usable[2].time, 3)
    }

    func testNonFinitePointsAreDropped() {
        let input = [point(.nan, 0.5, 0.5), point(1, .infinity, 0.5), point(1, 0.4, 0.6)]
        XCTAssertEqual(TrajectoryPath.usablePoints(input, duration: 3).count, 1)
    }

    func testSameTimeKeepsTheLastPoint() {
        let input = [point(1, 0.1, 0.1), point(1.0005, 0.9, 0.9)]
        let usable = TrajectoryPath.usablePoints(input, duration: 3)
        XCTAssertEqual(usable.count, 1)
        XCTAssertEqual(usable[0].x, 0.9)
    }

    func testPositionInterpolatesLinearly() {
        let path = [point(0, 0.2, 0.2), point(4, 0.8, 0.6)]
        let middle = TrajectoryPath.position(in: path, at: 2, duration: 4)
        XCTAssertEqual(middle?.x ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(middle?.y ?? -1, 0.4, accuracy: 1e-9)
    }

    func testPositionHoldsAtBothEnds() {
        let path = [point(1, 0.3, 0.7), point(3, 0.9, 0.1)]
        XCTAssertEqual(TrajectoryPath.position(in: path, at: 0, duration: 4)?.x ?? -1, 0.3, accuracy: 1e-9)
        XCTAssertEqual(TrajectoryPath.position(in: path, at: 99, duration: 4)?.x ?? -1, 0.9, accuracy: 1e-9)
    }

    func testPositionNeedsTwoPoints() {
        XCTAssertNil(TrajectoryPath.position(in: [point(1, 0.5, 0.5)], at: 1, duration: 3))
        XCTAssertNil(TrajectoryPath.position(in: [], at: 1, duration: 3))
        XCTAssertNil(TrajectoryPath.position(in: [point(1, 0.5, 0.5), point(2, 0.5, 0.5)], at: 1, duration: 0))
    }

    func testKeyframesStartAtZeroAndEndAtOne() throws {
        let path = [point(1, 0.2, 0.2), point(2, 0.8, 0.8)]
        let frames = try TrajectoryPath.keyframes(path, duration: 4)
        XCTAssertEqual(frames.times.first, 0)
        XCTAssertEqual(frames.times.last, 1)
        XCTAssertEqual(frames.points.count, frames.times.count)
    }

    func testKeyframesAreStrictlyIncreasing() throws {
        let path = [point(0, 0.1, 0.1), point(0.5, 0.2, 0.2), point(4, 0.9, 0.9)]
        let frames = try TrajectoryPath.keyframes(path, duration: 4)
        for index in 1..<frames.times.count {
            XCTAssertGreaterThan(frames.times[index], frames.times[index - 1])
        }
    }

    func testKeyframesRejectUnusablePaths() {
        XCTAssertThrowsError(try TrajectoryPath.keyframes([point(1, 0.5, 0.5)], duration: 3))
        XCTAssertThrowsError(try TrajectoryPath.keyframes([point(1, 0.5, 0.5), point(2, 0.5, 0.5)], duration: 0))
    }

    func testKeyframesHoldPositionsOutsideRecordedRange() throws {
        let path = [point(1, 0.25, 0.25), point(3, 0.75, 0.75)]
        let frames = try TrajectoryPath.keyframes(path, duration: 4)
        XCTAssertEqual(frames.points.first?.x ?? -1, 0.25, accuracy: 1e-9)
        XCTAssertEqual(frames.points.last?.x ?? -1, 0.75, accuracy: 1e-9)
    }
}
