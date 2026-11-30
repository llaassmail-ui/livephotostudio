import XCTest
@testable import LivePhotoStudio

final class OrbitMathTests: XCTestCase {
    func testAngleProgressAndWrap() {
        XCTAssertEqual(OrbitMath.angle(at: 0, duration: 4, turns: 1), 0)
        XCTAssertEqual(OrbitMath.angle(at: 2, duration: 4, turns: 1), .pi, accuracy: 1e-9)
        XCTAssertEqual(OrbitMath.angle(at: 4, duration: 4, turns: 1), 2 * .pi, accuracy: 1e-9)
        XCTAssertEqual(OrbitMath.angle(at: 8, duration: 4, turns: 2), 8 * .pi, accuracy: 1e-9)
    }

    func testAngleDegenerateInputs() {
        for badDuration in [0.0, -1.0, .nan] {
            XCTAssertEqual(OrbitMath.angle(at: 1, duration: badDuration), 0)
        }
        XCTAssertEqual(OrbitMath.angle(at: .nan, duration: 3), 0)
        // Bad turns fall back to one revolution rather than producing NaN.
        XCTAssertTrue(OrbitMath.angle(at: 1, duration: 3, turns: .nan).isFinite)
        XCTAssertTrue(OrbitMath.angle(at: 1, duration: 3, turns: 0).isFinite)
    }

    func testOrbitOffsetStartsAtTop() {
        let top = OrbitMath.orbitOffset(angle: 0, radiusX: 0.2, radiusY: 0.2)
        XCTAssertEqual(top.x, 0, accuracy: 1e-9)
        XCTAssertEqual(top.y, -0.2, accuracy: 1e-9, "angle 0 should sit above the centre")
    }

    func testOrbitOffsetQuarterTurn() {
        let quarter = OrbitMath.orbitOffset(angle: .pi / 2, radiusX: 0.3, radiusY: 0.1)
        XCTAssertEqual(quarter.x, 0.3, accuracy: 1e-9)
        XCTAssertEqual(quarter.y, 0, accuracy: 1e-9)
    }

    func testOrbitOffsetHonoursIndependentAxes() {
        let half = OrbitMath.orbitOffset(angle: .pi, radiusX: 0.4, radiusY: 0.15)
        XCTAssertEqual(half.x, 0, accuracy: 1e-9)
        XCTAssertEqual(half.y, 0.15, accuracy: 1e-9)
    }

    func testOrbitOffsetSurvivesNonFiniteRadius() {
        let offset = OrbitMath.orbitOffset(angle: .pi, radiusX: .nan, radiusY: .infinity)
        XCTAssertTrue(offset.x.isFinite && offset.y.isFinite)
    }

    func testArcPlacementIsSymmetric() {
        let start = OrbitMath.arcPlacement(fraction: 0, radius: 100, arcSpan: .pi)
        let end = OrbitMath.arcPlacement(fraction: 1, radius: 100, arcSpan: .pi)
        let middle = OrbitMath.arcPlacement(fraction: 0.5, radius: 100, arcSpan: .pi)
        XCTAssertEqual(start.x, -end.x, accuracy: 1e-9)
        XCTAssertEqual(start.y, end.y, accuracy: 1e-9)
        XCTAssertEqual(middle.x, 0, accuracy: 1e-9)
        XCTAssertEqual(middle.rotation, 0, accuracy: 1e-9)
    }

    func testArcPlacementClampsOutOfRangeFractions() {
        let below = OrbitMath.arcPlacement(fraction: -5, radius: 50, arcSpan: .pi)
        let above = OrbitMath.arcPlacement(fraction: 5, radius: 50, arcSpan: .pi)
        let start = OrbitMath.arcPlacement(fraction: 0, radius: 50, arcSpan: .pi)
        let end = OrbitMath.arcPlacement(fraction: 1, radius: 50, arcSpan: .pi)
        XCTAssertEqual(below.x, start.x, accuracy: 1e-9)
        XCTAssertEqual(above.x, end.x, accuracy: 1e-9)
    }

    func testRadiusForWidth() throws {
        XCTAssertEqual(try OrbitMath.radius(forWidth: 200, arcSpan: .pi), 200 / .pi, accuracy: 1e-9)
        // Negative span is treated by magnitude so the text still bends the same way.
        XCTAssertEqual(try OrbitMath.radius(forWidth: 200, arcSpan: -.pi), 200 / .pi, accuracy: 1e-9)
    }

    func testRadiusRejectsUnusableInput() {
        XCTAssertThrowsError(try OrbitMath.radius(forWidth: 0, arcSpan: .pi))
        XCTAssertThrowsError(try OrbitMath.radius(forWidth: 100, arcSpan: 0))
        XCTAssertThrowsError(try OrbitMath.radius(forWidth: .nan, arcSpan: .pi))
    }
}
