import UIKit

struct RGBA: Hashable {
    let r: Double, g: Double, b: Double, a: Double
    var cgColor: CGColor {
        CGColor(colorSpace: SRGBRaster.space, components: [CGFloat(r), CGFloat(g), CGFloat(b), CGFloat(a)])!
    }
    var uiColor: UIColor { UIColor(cgColor: cgColor) }
    var isValid: Bool { [r, g, b, a].allSatisfy { $0.isFinite && (0...1).contains($0) } }
    static let white = RGBA(r: 1, g: 1, b: 1, a: 1)
    static let black = RGBA(r: 0, g: 0, b: 0, a: 1)
    static let clear = RGBA(r: 0, g: 0, b: 0, a: 0)
}

/// Logical values on a 360-point-wide canvas. History stores values, not UIImages.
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

struct TextLayoutMetrics {
    let requiredPixelHeight: Int
    let utf16Count: Int
    let laidOutUTF16Count: Int
    let lineCount: Int
    let origin: CGPoint
    let inkBounds: CGRect
}

@MainActor
final class StyledTextRenderer {
    enum Failure: Error, Equatable {
        case invalidStyle
        case noTextArea
        case incompleteLayout
        case textTooLong
        case doesNotFit(requiredHeight: Int)
    }

    private final class Key: NSObject {
        let value: TextRenderKey
        init(_ value: TextRenderKey) { self.value = value }
        override var hash: Int { value.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? Key)?.value == value }
    }
    private struct Layout {
        let storage: NSTextStorage
        let manager: NSLayoutManager
        let container: NSTextContainer
        let glyphs: NSRange
        let metrics: TextLayoutMetrics
    }

    private let cache = NSCache<Key, UIImage>()
    private(set) var renders = 0
    init() { cache.totalCostLimit = 32 * 1024 * 1024; cache.countLimit = 32 }

    func resolvedFont(_ style: TextStyle) throws -> UIFont {
        try validate(style)
        let system = UIFont.systemFont(ofSize: CGFloat(style.fontSize), weight: style.bold ? .bold : .regular)
        guard !style.fontName.isEmpty,
              let named = UIFont(name: style.fontName, size: CGFloat(style.fontSize)) else { return system }
        guard style.bold else { return named }
        guard let descriptor = named.fontDescriptor.withSymbolicTraits(named.fontDescriptor.symbolicTraits.union(.traitBold)) else {
            return system // Explicit fallback when the selected font cannot supply bold.
        }
        return UIFont(descriptor: descriptor, size: CGFloat(style.fontSize))
    }

    func measure(text: String, style: TextStyle, width: Int) throws -> TextLayoutMetrics {
        try SRGBRaster.validate(width: width, height: 1)
        return try layout(text: text, style: style, width: width).metrics
    }

    func image(_ key: TextRenderKey) throws -> UIImage {
        try SRGBRaster.validate(width: key.width, height: key.height)
        try validate(key.style)
        if let value = cache.object(forKey: Key(key)) { return value }
        let layout = try checkedLayout(key)
        let result = try render(key, layout: layout, bleed: 0)
        renders += 1
        if let image = result.cgImage {
            cache.setObject(result, forKey: Key(key), cost: image.bytesPerRow * image.height)
        }
        return result
    }

    /// Diagnostic reference: identical line layout, but room to reveal clipped effect tails.
    /// It deliberately bypasses the cache and is never used as an automatic fit operation.
    func imageWithBleed(_ key: TextRenderKey, pixels: Int) throws -> UIImage {
        guard (0...256).contains(pixels) else { throw SRGBRaster.Failure.invalidSize }
        try SRGBRaster.validate(width: key.width, height: key.height)
        return try render(key, layout: checkedLayout(key), bleed: pixels)
    }

    private func checkedLayout(_ key: TextRenderKey) throws -> Layout {
        let result = try layout(text: key.text, style: key.style, width: key.width)
        guard key.height >= result.metrics.requiredPixelHeight else {
            throw Failure.doesNotFit(requiredHeight: result.metrics.requiredPixelHeight)
        }
        return result
    }

    private func validate(_ style: TextStyle) throws {
        let numbers = [style.fontSize, style.strokeWidth, style.shadowBlur, style.shadowX,
                       style.shadowY, style.padding, style.cornerRadius, style.opacity]
        guard numbers.allSatisfy({ $0.isFinite }), style.fontSize > 0, style.fontSize <= 256,
              style.strokeWidth >= 0, style.shadowBlur >= 0, style.padding >= 0,
              style.cornerRadius >= 0, (0...1).contains(style.opacity), (0...2).contains(style.alignment),
              [style.foreground, style.stroke, style.shadow, style.background].allSatisfy({ $0.isValid }) else {
            throw Failure.invalidStyle
        }
    }

    private func layout(text: String, style: TextStyle, width: Int) throws -> Layout {
        guard text.utf16.count <= 4096 else { throw Failure.textTooLong }
        let font = try resolvedFont(style)
        let shadowExtent = style.shadow.a > 0
            ? max(abs(style.shadowX), abs(style.shadowY)) + 3 * style.shadowBlur : 0
        let strokeExtent = style.stroke.a > 0 ? style.strokeWidth : 0
        // This is a conservative layout margin, NOT a universal blur-support guarantee.
        // The tests compare against same-layout bleed references at alpha > 1/255.
        let inset = CGFloat(ceil(max(2, style.padding + shadowExtent + strokeExtent + 2)))
        let textWidth = 360 - 2 * inset
        guard textWidth >= 1 else { throw Failure.noTextArea }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = style.alignment == 0 ? .left : (style.alignment == 2 ? .right : .center)
        paragraph.lineBreakMode = .byWordWrapping
        let storage = NSTextStorage(string: text, attributes: [.font: font, .foregroundColor: style.foreground.uiColor, .paragraphStyle: paragraph])
        let manager = NSLayoutManager()
        manager.usesFontLeading = true
        let container = NSTextContainer(size: CGSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        let glyphs = manager.glyphRange(for: container)
        let characters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        guard characters.location == 0, NSMaxRange(characters) == storage.length else { throw Failure.incompleteLayout }
        let used = manager.usedRect(for: container)
        let ink = glyphs.length == 0 ? CGRect.zero : manager.boundingRect(forGlyphRange: glyphs, in: container)
        let extra = manager.extraLineFragmentTextContainer === container ? manager.extraLineFragmentRect : .zero
        let top = min(0, ink.minY)
        let bottom = max(used.maxY, max(ink.maxY, extra.maxY))
        let scale = CGFloat(width) / 360
        let pixelHeight = ceil((2 * inset + max(0, bottom - top)) * scale)
        guard pixelHeight.isFinite, pixelHeight <= CGFloat(SRGBRaster.maximumDimension) else { throw SRGBRaster.Failure.invalidSize }
        // Reject unusually wide fallback glyphs rather than silently losing their ink.
        guard ink.minX >= -inset + CGFloat(shadowExtent + strokeExtent),
              ink.maxX <= textWidth + inset - CGFloat(shadowExtent + strokeExtent) else { throw Failure.noTextArea }
        var lines = 0
        manager.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, _, _ in lines += 1 }
        let metrics = TextLayoutMetrics(requiredPixelHeight: max(1, Int(pixelHeight)), utf16Count: storage.length,
                                        laidOutUTF16Count: characters.length, lineCount: lines,
                                        origin: CGPoint(x: inset, y: inset - top), inkBounds: ink)
        return Layout(storage: storage, manager: manager, container: container, glyphs: glyphs, metrics: metrics)
    }

    private func render(_ key: TextRenderKey, layout: Layout, bleed: Int) throws -> UIImage {
        let style = key.style
        let scale = CGFloat(key.width) / 360
        return try SRGBRaster.image(width: key.width + 2 * bleed, height: key.height + 2 * bleed) { context in
            context.translateBy(x: CGFloat(bleed), y: CGFloat(bleed))
            context.scaleBy(x: scale, y: scale)
            context.setAlpha(CGFloat(style.opacity))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            let rect = CGRect(x: 1, y: 1, width: 358, height: CGFloat(key.height) / scale - 2)
            context.setFillColor(style.background.cgColor)
            UIBezierPath(roundedRect: rect, cornerRadius: CGFloat(style.cornerRadius)).fill()

            context.saveGState()
            if style.shadow.a > 0 {
                // Measured on the iOS simulator (run 48245136108): CGContext shadow offset and blur
                // are NOT transformed by the CTM. Scale them explicitly, otherwise 360/720 renders
                // differ. The bitmap is flipped to UIKit coordinates, so +shadowY (down) needs -y.
                context.setShadow(offset: CGSize(width: CGFloat(style.shadowX) * scale, height: -CGFloat(style.shadowY) * scale),
                                  blur: CGFloat(style.shadowBlur) * scale, color: style.shadow.cgColor)
            }
            // One shadow for the complete text, not one shadow per drawing pass.
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            let all = NSRange(location: 0, length: layout.storage.length)
            if style.strokeWidth > 0 && style.stroke.a > 0 {
                // Positive is outline ONLY. Never negative fill+stroke followed by another fill.
                layout.storage.addAttributes([.strokeColor: style.stroke.uiColor,
                                               .strokeWidth: 100 * style.strokeWidth / style.fontSize], range: all)
                layout.manager.drawGlyphs(forGlyphRange: layout.glyphs, at: layout.metrics.origin)
                layout.storage.removeAttribute(.strokeWidth, range: all)
                layout.storage.removeAttribute(.strokeColor, range: all)
            }
            layout.manager.drawGlyphs(forGlyphRange: layout.glyphs, at: layout.metrics.origin)
            context.endTransparencyLayer()
            context.restoreGState()
            context.endTransparencyLayer()
        }
    }
}
