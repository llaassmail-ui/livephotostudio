import XCTest
@testable import LivePhotoStudio

/// These tests pin the top-left → bottom-left conversion that the renderer relies on.
/// They cannot prove CoreAnimation draws correctly, but they do catch the class of mistake
/// that makes exported layers mirrored or upside-down.
final class OverlayGeometryTests: XCTestCase {
    private let canvas = CGSize(width: 1080, height: 1920)

    func testCenterOfCanvasIsUnchanged() {
        let position = OverlayGeometry.layerPosition(center: CGPoint(x: 0.5, y: 0.5), canvas: canvas)
        XCTAssertEqual(position.x, 540, accuracy: 1e-9)
        XCTAssertEqual(position.y, 960, accuracy: 1e-9)
    }

    func testTopOfCanvasMapsToHighY() {
        // In editor terms y=0.1 is near the TOP. A bottom-left layer stores that as a LARGE y.
        let nearTop = OverlayGeometry.layerPosition(center: CGPoint(x: 0.5, y: 0.1), canvas: canvas)
        let nearBottom = OverlayGeometry.layerPosition(center: CGPoint(x: 0.5, y: 0.9), canvas: canvas)
        XCTAssertGreaterThan(nearTop.y, nearBottom.y)
        XCTAssertEqual(nearTop.y, 1728, accuracy: 1e-9)
        XCTAssertEqual(nearBottom.y, 192, accuracy: 1e-9)
    }

    func testLeftToRightIsNotMirrored() {
        let left = OverlayGeometry.layerPosition(center: CGPoint(x: 0.1, y: 0.5), canvas: canvas)
        let right = OverlayGeometry.layerPosition(center: CGPoint(x: 0.9, y: 0.5), canvas: canvas)
        XCTAssertLessThan(left.x, right.x)
    }

    func testRotationSignIsInverted() {
        XCTAssertEqual(OverlayGeometry.layerRotation(uiRotation: 0), 0)
        XCTAssertEqual(OverlayGeometry.layerRotation(uiRotation: 0.5), -0.5)
        XCTAssertEqual(OverlayGeometry.layerRotation(uiRotation: -.pi / 2), .pi / 2)
    }

    func testBoundsFollowNormalizedSize() {
        let bounds = OverlayGeometry.layerBounds(size: CGSize(width: 0.5, height: 0.25), canvas: canvas)
        XCTAssertEqual(bounds.width, 540, accuracy: 1e-9)
        XCTAssertEqual(bounds.height, 480, accuracy: 1e-9)
        XCTAssertEqual(bounds.origin.x, 0)
        XCTAssertEqual(bounds.origin.y, 0)
    }

    func testMatchingTheRendererFormula() {
        // Guards against the renderer drifting away from the shared mapping.
        for center in [CGPoint(x: 0, y: 0), CGPoint(x: 0.3, y: 0.7), CGPoint(x: 1, y: 1)] {
            let expected = CGPoint(x: center.x * canvas.width, y: (1 - center.y) * canvas.height)
            let actual = OverlayGeometry.layerPosition(center: center, canvas: canvas)
            XCTAssertEqual(actual.x, expected.x, accuracy: 1e-9)
            XCTAssertEqual(actual.y, expected.y, accuracy: 1e-9)
        }
    }
}
