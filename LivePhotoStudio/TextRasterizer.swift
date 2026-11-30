import UIKit

/// Renders text once, identically for the on-screen preview and the exported video.
///
/// Keeping one renderer is what makes "what you see is what you export" true for the two
/// text effects: straight text and text laid along an arc. Results are cached because the
/// preview asks for the same layer on every playback frame.
enum TextRasterizer {
    /// Small enough to stay cheap per frame, large enough to look sharp in a 1080p export.
    private static let previewMaxWidth: CGFloat = 720
    private static let exportMaxWidth: CGFloat = 2400

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 24
        return cache
    }()

    /// - Parameters:
    ///   - arcSpan: total sweep in radians. `0` (or near zero) draws straight text.
    ///   - maxPixelWidth: caps raster size; preview and export use different caps.
    static func image(text: String, font: UIFont, color: UIColor,
                      size: CGSize, arcSpan: CGFloat,
                      forPreview: Bool = false) -> UIImage {
        let cap = forPreview ? previewMaxWidth : exportMaxWidth
        let width = max(1, min(size.width, cap))
        let scaleX = width / max(size.width, 1)
        let height = max(1, size.height * scaleX)
        let span = arcSpan.isFinite ? abs(arcSpan) : 0
        let key = "\(text)|\(font.pointSize)|\(color.description)|\(Int(width))x\(Int(height))|\(Int(span * 1000))"
            as NSString
        if let cached = cache.object(forKey: key) { return cached }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let scaledFont = font.withSize(font.pointSize * scaleX)
        let rendered = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            guard text.isEmpty == false else { return }
            if span <= 0.01 {
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .center
                (text as NSString).draw(in: bounds, withAttributes: attributes(font: scaledFont, color: color, paragraph: paragraph))
                return
            }
            drawAlongArc(text: text, font: scaledFont, color: color, bounds: bounds, arcSpan: span, context: context.cgContext)
        }
        cache.setObject(rendered, forKey: key)
        return rendered
    }

    static func clearCache() { cache.removeAllObjects() }

    private static func attributes(font: UIFont, color: UIColor, paragraph: NSParagraphStyle? = nil) -> [NSAttributedString.Key: Any] {
        var value: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if let paragraph { value[.paragraphStyle] = paragraph }
        return value
    }

    /// Places each character on a circle so the string follows the arc. Characters keep
    /// their own rotation so they stay upright relative to the curve.
    private static func drawAlongArc(text: String, font: UIFont, color: UIColor,
                                     bounds: CGRect, arcSpan: CGFloat, context: CGContext) {
        let characters = Array(text)
        let attrs = attributes(font: font, color: color)
        let widths = characters.map { (String($0) as NSString).size(withAttributes: attrs).width }
        let total = widths.reduce(0, +)
        guard total > 0, let radius = try? OrbitMath.radius(forWidth: Double(total), arcSpan: Double(arcSpan)) else { return }

        let centreX = bounds.midX
        // Arc apex sits on the top edge; glyphs flow downwards from there.
        let apexY = max(0, (bounds.height - font.lineHeight) / 2)
        var consumed: CGFloat = 0
        for (index, character) in characters.enumerated() {
            let glyphWidth = widths[index]
            let fraction = total > 0 ? Double((consumed + glyphWidth / 2) / total) : 0.5
            let place = OrbitMath.arcPlacement(fraction: fraction, radius: radius, arcSpan: Double(arcSpan))
            context.saveGState()
            context.translateBy(x: centreX + CGFloat(place.x), y: apexY + CGFloat(place.y))
            context.rotate(by: CGFloat(place.rotation))
            (String(character) as NSString).draw(at: CGPoint(x: -glyphWidth / 2, y: 0), withAttributes: attrs)
            context.restoreGState()
            consumed += glyphWidth
        }
    }
}
