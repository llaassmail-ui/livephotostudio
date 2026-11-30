import Foundation

/// Font-size mapping shared by the editor preview and the CoreAnimation renderer.
///
/// The editor stores one normalized text layer whose font size depends on how wide the
/// user made the layer. The preview draws that layer at screen scale while the renderer
/// draws it at the video's pixel size, so both must derive the size through the same
/// factors or exported text comes out visibly larger or smaller than previewed.
struct OverlayTextMetrics {
    /// Default normalized width of a freshly added text layer. Font size scales relative
    /// to it, so "no resize" means "no change in font size".
    static let referenceWidth: Double = 0.8

    /// Font size used when rendering into the video canvas.
    static func outputFontSize(base: Double, normalizedWidth: Double) -> Double {
        let width = normalizedWidth.isFinite && normalizedWidth > 0 ? normalizedWidth : referenceWidth
        return base * width / referenceWidth
    }

    /// Font size used when drawing the same layer in an on-screen preview of `canvasWidth`.
    /// Passing the rendered video width keeps the two visually identical.
    static func previewFontSize(outputFontSize: Double, canvasWidth: Double, renderWidth: Double) -> Double {
        guard renderWidth.isFinite, renderWidth > 0, canvasWidth.isFinite, canvasWidth > 0 else {
            return outputFontSize
        }
        return outputFontSize * canvasWidth / renderWidth
    }

    /// Convenience for callers that only have the normalized width.
    static func previewFontSize(base: Double, normalizedWidth: Double, canvasWidth: Double, renderWidth: Double) -> Double {
        previewFontSize(
            outputFontSize: outputFontSize(base: base, normalizedWidth: normalizedWidth),
            canvasWidth: canvasWidth,
            renderWidth: renderWidth
        )
    }
}
