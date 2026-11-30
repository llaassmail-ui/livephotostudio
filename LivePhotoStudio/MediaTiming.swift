import Foundation

/// All values are seconds. Source selection and output timeline are deliberately separate.
struct MediaTiming: Equatable {
    enum ValidationError: LocalizedError, Equatable {
        case invalidDuration, invalidRange, unsupportedSpeed, exceedsOutputLimit, invalidCoverTime
        var errorDescription: String? {
            switch self {
            case .invalidDuration: return "素材时长无效"
            case .invalidRange: return "裁剪区间超出素材范围"
            case .unsupportedSpeed: return "仅支持 0.5、1、1.5、2 倍速"
            case .exceedsOutputLimit: return "输出超过 15 秒，请缩短裁剪区间"
            case .invalidCoverTime: return "封面时间无效"
            }
        }
    }
    let sourceStart: Double
    let sourceDuration: Double
    let speed: Double
    var outputDuration: Double { sourceDuration / speed }

    /// Rejects out-of-bounds or overlong selections instead of silently changing user intent.
    init(sourceDuration total: Double, start: Double = 0, duration: Double? = nil, speed: Double = 1) throws {
        guard total.isFinite, total > 0 else { throw ValidationError.invalidDuration }
        guard [0.5, 1, 1.5, 2].contains(speed) else { throw ValidationError.unsupportedSpeed }
        let length = duration ?? (total - start)
        guard start.isFinite, length.isFinite, start >= 0, length > 0, start < total,
              length <= total - start + 0.000001 else { throw ValidationError.invalidRange }
        guard length / speed <= 15 else { throw ValidationError.exceedsOutputLimit }
        self.sourceStart = start; self.sourceDuration = length; self.speed = speed
    }

    func sourceTime(forOutputTime time: Double) -> Double { sourceStart + time * speed }
    func outputTime(forSourceTime time: Double) -> Double { (time - sourceStart) / speed }
    func clampedCoverTime(_ requested: Double, frameDuration: Double = 1.0 / 30) throws -> Double {
        guard requested.isFinite, frameDuration.isFinite, frameDuration > 0 else { throw ValidationError.invalidCoverTime }
        return min(max(0, requested), max(0, outputDuration - frameDuration))
    }
}
