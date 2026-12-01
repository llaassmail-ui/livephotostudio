import UIKit

struct RGBA: Hashable {
    let r: Double, g: Double, b: Double, a: Double
    var uiColor: UIColor { UIColor(red: r, green: g, blue: b, alpha: a) }
    static let white = RGBA(r: 1, g: 1, b: 1, a: 1)
    static let black = RGBA(r: 0, g: 0, b: 0, a: 1)
    static let clear = RGBA(r: 0, g: 0, b: 0, a: 0)
}

/// Logical values, independent of export resolution. No UIImage in history states.
struct TextStyle: Hashable {
    var fontName = ""
    var fontSize: Double = 30
    var bold = false
    var foreground = RGBA.white
    var stroke = RGBA.black
    var strokeWidth: Double = 0
    var shadow = RGBA.clear
    var shadowBlur: Double = 0
    var shadowX: Double = 0
    var shadowY: Double = 0
    var background = RGBA.clear
    var padding: Double = 12
    var cornerRadius: Double = 8
    var opacity: Double = 1
    var alignment: Int = 1 // 0 left, 1 centre, 2 right
}

struct TextRenderKey: Hashable {
    let text: String
    let style: TextStyle
    let width: Int
    let height: Int
}

@MainActor
final class StyledTextRenderer {
    private final class Key: NSObject {
        let value: TextRenderKey
        init(_ value: TextRenderKey) { self.value = value }
        override var hash: Int { value.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? Key)?.value == value }
    }
    private let cache = NSCache<Key, UIImage>()
    private(set) var renders = 0
    init() { cache.totalCostLimit = 32 * 1024 * 1024; cache.countLimit = 32 }

    func image(_ key: TextRenderKey) -> UIImage {
        if let value = cache.object(forKey: Key(key)) { return value }
        precondition(key.width > 0 && key.height > 0)
        // A 360 logical-point canvas has identical geometry at any output resolution.
        let scale = CGFloat(key.width) / 360
        let logicalHeight = CGFloat(key.height) / scale
        let style = key.style
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: key.width, height: key.height), format: format).image { ctx in
            let cg = ctx.cgContext
            cg.scaleBy(x: scale, y: scale)
            cg.setAlpha(CGFloat(min(1, max(0, style.opacity))))
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            let rect = CGRect(x: 0, y: 0, width: 360, height: logicalHeight)
            // Conservative inset includes stroke, offset and three blur radii.
            let effect = style.strokeWidth + max(abs(style.shadowX), abs(style.shadowY)) + 3 * style.shadowBlur
            let inset = CGFloat(max(1, style.padding + effect))
            let backgroundRect = rect.insetBy(dx: 1, dy: 1)
            style.background.uiColor.setFill()
            UIBezierPath(roundedRect: backgroundRect, cornerRadius: CGFloat(style.cornerRadius)).fill()
            let descriptor = UIFont.systemFont(ofSize: CGFloat(style.fontSize), weight: style.bold ? .bold : .regular)
            let font = style.fontName.isEmpty ? descriptor : (UIFont(name: style.fontName, size: CGFloat(style.fontSize)) ?? descriptor)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = style.alignment == 0 ? .left : (style.alignment == 2 ? .right : .center)
            paragraph.lineBreakMode = .byWordWrapping
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: style.foreground.uiColor, .paragraphStyle: paragraph]
            if style.strokeWidth > 0 {
                attrs[.strokeColor] = style.stroke.uiColor
                // NSAttributedString uses a percentage of font size; negative draws fill + stroke.
                attrs[.strokeWidth] = -100 * style.strokeWidth / max(1, style.fontSize)
            }
            if style.shadow.a > 0 {
                let shadow = NSShadow()
                shadow.shadowColor = style.shadow.uiColor
                shadow.shadowOffset = CGSize(width: style.shadowX, height: style.shadowY)
                shadow.shadowBlurRadius = style.shadowBlur
                attrs[.shadow] = shadow
            }
            let textRect = rect.insetBy(dx: inset, dy: inset)
            (key.text as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil)
            // Paint the fill explicitly after the outlined/shadow pass. This prevents the
            // outline or shadow from visually consuming the interior of small glyphs.
            attrs.removeValue(forKey: .strokeWidth)
            attrs.removeValue(forKey: .strokeColor)
            attrs.removeValue(forKey: .shadow)
            (key.text as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil)
            cg.endTransparencyLayer()
        }
        renders += 1
        cache.setObject(image, forKey: Key(key), cost: key.width * key.height * 4)
        return image
    }
}
