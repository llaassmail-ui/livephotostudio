import Foundation

/// Pure geometry shared by the live preview and the CoreAnimation renderer for the two
/// text effects: text laid out along an arc, and text orbiting during playback.
///
/// Kept free of UIKit so the maths can be exercised on Linux. Both surfaces must use the
/// same formulas or the preview would disagree with the exported Live Photo.
struct OrbitMath {
    enum GeometryError: LocalizedError, Equatable {
        case invalidDuration
        case emptyArc
        var errorDescription: String? {
            switch self {
            case .invalidDuration: return "时长无效，无法计算环绕轨迹"
            case .emptyArc: return "没有可排布的文字"
            }
        }
    }

    /// Angle in radians for a given OUTPUT time. Wraps so a looping player stays in range.
    static func angle(at time: Double, duration: Double, turns: Double = 1) -> Double {
        guard duration.isFinite, duration > 0, time.isFinite else { return 0 }
        let safeTurns = turns.isFinite && turns > 0 ? turns : 1
        let progress = time / duration
        return 2 * Double.pi * safeTurns * progress
    }

    /// Offset from the layer's base centre. Normalized units (fraction of canvas), so it
    /// scales with any render size. `angle` 0 sits at the top of the circle.
    static func orbitOffset(angle: Double, radiusX: Double, radiusY: Double) -> (x: Double, y: Double) {
        let rx = radiusX.isFinite ? radiusX : 0
        let ry = radiusY.isFinite ? radiusY : 0
        return (x: rx * sin(angle), y: -ry * cos(angle))
    }

    /// Placement for one glyph whose centre sits at `fraction` (0...1) of the arc length.
    /// `arcSpan` is the total sweep in radians. Returns position on the circle plus the
    /// rotation the glyph needs to stay tangent, both relative to the arc's centre.
    static func arcPlacement(fraction: Double, radius: Double, arcSpan: Double)
        -> (x: Double, y: Double, rotation: Double) {
        let f = fraction.isFinite ? min(max(fraction, 0), 1) : 0.5
        let r = radius.isFinite && radius > 0 ? radius : 1
        let span = arcSpan.isFinite ? arcSpan : 0
        let angle = (f - 0.5) * span
        return (x: r * sin(angle), y: -r * cos(angle) + r, rotation: angle)
    }

    /// Radius that places `totalWidth` of text along `arcSpan` radians. Falls back to a
    /// straight line when the span is zero, which callers treat as "no arc".
    static func radius(forWidth totalWidth: Double, arcSpan: Double) throws -> Double {
        guard totalWidth.isFinite, totalWidth > 0 else { throw GeometryError.emptyArc }
        guard arcSpan.isFinite else { throw GeometryError.emptyArc }
        guard abs(arcSpan) > 0.0001 else { throw GeometryError.emptyArc }
        return totalWidth / abs(arcSpan)
    }
}
