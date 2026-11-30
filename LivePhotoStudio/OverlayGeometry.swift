import Foundation

/// Converts editor coordinates (top-left origin, clockwise rotation) into the geometry the
/// CoreAnimation renderer needs (bottom-left origin, counter-clockwise rotation).
///
/// The preview is SwiftUI with a top-left origin, while `AVVideoCompositionCoreAnimationTool`
/// draws into a bottom-left-origin layer tree. Getting the Y flip or the rotation sign
/// wrong makes exported stickers appear mirrored or rotated the wrong way even though the
/// on-screen preview looked right. That mapping is defined once here and reused.
struct OverlayGeometry {
    /// CALayer position for a normalized center expressed with a top-left origin.
    static func layerPosition(center: CGPoint, canvas: CGSize) -> CGPoint {
        CGPoint(x: center.x * canvas.width, y: (1 - center.y) * canvas.height)
    }

    /// CALayer bounds for a normalized size.
    static func layerBounds(size: CGSize, canvas: CGSize) -> CGRect {
        CGRect(x: 0, y: 0, width: size.width * canvas.width, height: size.height * canvas.height)
    }

    /// Rotation for the layer. UIKit/SwiftUI rotate clockwise for positive angles; a
    /// bottom-left-origin layer needs the opposite sign to look the same.
    static func layerRotation(uiRotation: CGFloat) -> CGFloat {
        -uiRotation
    }
}
