import UIKit

/// All compositing in this probe is source-over in encoded sRGB, not linear light.
/// Keeping this explicit avoids mixing UIKit's automatic extended-range surfaces
/// with an untagged DeviceRGB bitmap. It is not a HDR/Display-P3 implementation.
enum SRGBRaster {
    static let maximumDimension = 4096
    static let maximumPixels = 8 * 1024 * 1024
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    static let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

    enum Failure: Error, Equatable {
        case invalidSize
        case allocationFailed
    }

    static func validate(width: Int, height: Int) throws {
        guard width > 0, height > 0,
              width <= maximumDimension, height <= maximumDimension,
              width <= maximumPixels / height else { throw Failure.invalidSize }
    }

    /// UIKit coordinates: origin at top left. The returned UIImage has scale 1 and orientation up.
    static func image(width: Int, height: Int, draw: (CGContext) throws -> Void) throws -> UIImage {
        try validate(width: width, height: height)
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: info) else {
            throw Failure.allocationFailed
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        try draw(context)
        guard let cgImage = context.makeImage() else { throw Failure.allocationFailed }
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
    }

    static func flatten(_ image: UIImage, on background: RGBA, width: Int? = nil, height: Int? = nil) throws -> UIImage {
        let w = width ?? Int(image.size.width)
        let h = height ?? Int(image.size.height)
        return try self.image(width: w, height: h) { context in
            let rect = CGRect(x: 0, y: 0, width: w, height: h)
            context.setFillColor(background.cgColor)
            context.fill(rect)
            image.draw(in: rect)
        }
    }
}
