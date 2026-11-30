import Foundation

/// Pure geometry for placing an imported sticker/GIF on the render canvas.
///
/// Kept free of UIKit so the sizing math can be tested on Linux. Sizes are normalized to
/// the canvas (0...1), matching `OverlayLayerItem.normalizedSize`, so a sticker occupies the
/// same fraction of the frame regardless of the source video resolution.
struct OverlayLayout {
    /// Fraction of canvas width/height a sticker may occupy at most.
    static let maxExtent: Double = 0.5
    static let fallbackAspect: Double = 1

    /// Returns a normalized size honoring the sticker's aspect ratio and staying inside
    /// the canvas. `aspect` is height/width.
    static func normalizedSize(aspect: Double, canvas: CGSize) throws -> CGSize {
        guard canvas.width > 0, canvas.height > 0,
              canvas.width.isFinite, canvas.height.isFinite else {
            throw LayoutError.invalidCanvas
        }
        let safeAspect = (aspect.isFinite && aspect > 0) ? aspect : fallbackAspect

        // Width constrained so the resulting height also fits the canvas.
        let widthByCanvas = maxExtent
        let widthByHeight = maxExtent * Double(canvas.height) / (Double(canvas.width) * safeAspect)
        let width = min(widthByCanvas, widthByHeight)
        let height = width * Double(canvas.width) * safeAspect / Double(canvas.height)

        guard width.isFinite, height.isFinite, width > 0, height > 0 else {
            throw LayoutError.unrepresentableSize
        }
        return CGSize(width: width, height: height)
    }

    enum LayoutError: LocalizedError, Equatable {
        case invalidCanvas
        case unrepresentableSize
        var errorDescription: String? {
            switch self {
            case .invalidCanvas: return "画布尺寸无效"
            case .unrepresentableSize: return "贴纸尺寸无法计算"
            }
        }
    }
}
