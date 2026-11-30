import Foundation

/// One recorded position of a layer on the output timeline.
///
/// Coordinates are normalized to the canvas (0...1, top-left origin) so the same path works
/// for any render size. `time` is in OUTPUT seconds, not source seconds.
struct TrajectoryPoint: Equatable {
    var time: Double
    var x: Double
    var y: Double
}

/// Interpolates a hand-drawn movement path. The live preview and the CoreAnimation renderer
/// both call this, so a path drawn on the phone cannot disagree with the exported video.
enum TrajectoryPath {
    /// A path needs at least two points to describe movement.
    static let minimumPoints = 2

    enum PathError: LocalizedError, Equatable {
        case notEnoughPoints
        case invalidDuration
        var errorDescription: String? {
            switch self {
            case .notEnoughPoints: return "轨迹至少需要两个点"
            case .invalidDuration: return "时长无效，无法生成轨迹"
            }
        }
    }

    /// Sorts, clamps and de-duplicates recorded points so later maths cannot fail.
    /// Points with the same time are merged, keeping the most recently recorded one.
    static func usablePoints(_ points: [TrajectoryPoint], duration: Double) -> [TrajectoryPoint] {
        guard duration.isFinite, duration > 0 else { return [] }
        let clamped: [TrajectoryPoint] = points.compactMap { point in
            guard point.time.isFinite, point.x.isFinite, point.y.isFinite else { return nil }
            let time = min(max(point.time, 0), duration)
            return TrajectoryPoint(time: time,
                                   x: min(max(point.x, 0), 1),
                                   y: min(max(point.y, 0), 1))
        }
        let sorted = clamped.sorted { $0.time < $1.time }
        var merged: [TrajectoryPoint] = []
        for point in sorted {
            if let last = merged.last, abs(last.time - point.time) < 0.001 {
                merged[merged.count - 1] = point
            } else {
                merged.append(point)
            }
        }
        return merged
    }

    /// Position at the given OUTPUT time. Returns nil when there is no usable path, so callers
    /// can fall back to the layer's static centre.
    static func position(in points: [TrajectoryPoint],
                         at time: Double,
                         duration: Double) -> (x: Double, y: Double)? {
        let usable = usablePoints(points, duration: duration)
        guard usable.count >= minimumPoints else { return nil }
        let target = time.isFinite ? min(max(time, 0), duration) : 0
        if target <= usable[0].time { return (usable[0].x, usable[0].y) }
        if let last = usable.last, target >= last.time { return (last.x, last.y) }
        for index in 1..<usable.count {
            let previous = usable[index - 1]
            let next = usable[index]
            guard target <= next.time else { continue }
            let span = next.time - previous.time
            guard span > 0 else { return (next.x, next.y) }
            let ratio = (target - previous.time) / span
            return (previous.x + (next.x - previous.x) * ratio,
                    previous.y + (next.y - previous.y) * ratio)
        }
        let last = usable[usable.count - 1]
        return (last.x, last.y)
    }

    /// Points and normalized key times ready for `CAKeyframeAnimation`, with sentinels so the
    /// layer holds still before the first point and after the last. Key times are forced to
    /// start at 0, end at 1 and strictly increase, which CoreAnimation requires.
    static func keyframes(_ points: [TrajectoryPoint], duration: Double)
        throws -> (points: [TrajectoryPoint], times: [Double]) {
        guard duration.isFinite, duration > 0 else { throw PathError.invalidDuration }
        var usable = usablePoints(points, duration: duration)
        guard usable.count >= minimumPoints else { throw PathError.notEnoughPoints }

        var timed = usable.map { ($0.time / duration, $0) }
        // Hold the first position before the first recording, and the last one afterwards.
        if timed[0].0 > 0 { timed.insert((0, usable[0]), at: 0) }
        if let last = timed.last, last.0 < 1 { timed.append((1, usable[usable.count - 1])) }

        var times: [Double] = []
        times.reserveCapacity(timed.count)
        var previous = -1.0
        for entry in timed {
            var value = min(max(entry.0, 0), 1)
            if value <= previous { value = previous + .ulpOfOne }
            value = min(value, 1)
            times.append(value)
            previous = value
        }
        if let first = times.first, first != 0 { times[0] = 0 }
        if let lastIndex = times.indices.last, times[lastIndex] < 1 { times[lastIndex] = 1 }
        let values = timed.map { $0.1 }
        return (values, times)
    }
}
