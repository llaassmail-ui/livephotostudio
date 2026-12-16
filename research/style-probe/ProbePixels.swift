import XCTest
import UIKit
@testable import StyleProbe

struct ProbePixels {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init(_ image: UIImage) throws {
        let cg = try XCTUnwrap(image.cgImage)
        let normalized = try SRGBRaster.image(width: cg.width, height: cg.height) { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        }
        let output = try XCTUnwrap(normalized.cgImage)
        let data = try XCTUnwrap(output.dataProvider?.data) as Data
        width = output.width; height = output.height
        var packed = [UInt8]()
        packed.reserveCapacity(width * height * 4)
        let raw = [UInt8](data)
        for row in 0..<height {
            packed.append(contentsOf: raw[(row * output.bytesPerRow)..<(row * output.bytesPerRow + width * 4)])
        }
        bytes = packed
    }

    func rgba(_ x: Int, _ y: Int) -> [UInt8] {
        let base = (y * width + x) * 4
        return Array(bytes[base..<(base + 4)])
    }

    enum Failure: Error { case mismatchedDimensions, invalidRegion }

    private func checked(_ rect: CGRect) throws -> CGRect {
        guard !rect.isNull, !rect.isInfinite, rect.minX >= 0, rect.minY >= 0,
              rect.maxX <= CGFloat(width), rect.maxY <= CGFloat(height),
              rect.width >= 1, rect.height >= 1,
              rect == rect.integral else { throw Failure.invalidRegion }
        return rect
    }

    func mean(in rect: CGRect) throws -> [Double] {
        let rect = try checked(rect)
        var total = [Double](repeating: 0, count: 3)
        var count = 0
        for y in Int(rect.minY)..<Int(rect.maxY) {
            for x in Int(rect.minX)..<Int(rect.maxX) {
                let base = (y * width + x) * 4
                for channel in 0..<3 { total[channel] += Double(bytes[base + channel]) }
                count += 1
            }
        }
        return total.map { $0 / Double(count) }
    }

    func differences(from expected: ProbePixels, in region: CGRect? = nil) throws -> (mean: Double, p99: Int, maximum: Int) {
        guard width == expected.width, height == expected.height else { throw Failure.mismatchedDimensions }
        let rect = try checked(region ?? CGRect(x: 0, y: 0, width: width, height: height))
        var histogram = [Int](repeating: 0, count: 256)
        var total = 0
        for y in Int(rect.minY)..<Int(rect.maxY) {
            for x in Int(rect.minX)..<Int(rect.maxX) {
                let index = (y * width + x) * 4
                for channel in 0..<3 {
                    let delta = abs(Int(bytes[index + channel]) - Int(expected.bytes[index + channel]))
                    histogram[delta] += 1
                    total += delta
                }
            }
        }
        let n = Int(rect.width) * Int(rect.height) * 3
        var accumulated = 0
        var p99 = 0
        for (delta, count) in histogram.enumerated() {
            accumulated += count
            if Double(accumulated) >= Double(n) * 0.99 { p99 = delta; break }
        }
        return (Double(total) / Double(n), p99, histogram.lastIndex(where: { $0 > 0 }) ?? 0)
    }
}

@MainActor
func keepPNG(_ image: UIImage, name: String, in test: XCTestCase) throws {
    // Store actual PNG bytes. XCTAttachment(image:) can export lossy JPEG/WebP.
    let attachment = XCTAttachment(data: try XCTUnwrap(image.pngData()), uniformTypeIdentifier: "public.png")
    attachment.name = name + ".png"
    attachment.lifetime = .keepAlways
    test.add(attachment)
}

@MainActor
func keepJSON(_ object: Any, name: String, in test: XCTestCase) throws {
    let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]), uniformTypeIdentifier: "public.json")
    attachment.name = name + ".json"
    attachment.lifetime = .keepAlways
    test.add(attachment)
}
