import Foundation

/// 稳健基线：中位数当中心，MAD 当离散度。
///
/// 原来的算术平均有两个问题：一次异常读数会同时污染中心和当天判定；
/// 而且固定的 ±% 阈值对所有人一视同仁。HRV 是单点采样，Apple Watch
/// 一天只有几条、时点随机，噪声本来就大。
///
/// 换成中位数后离群值不再拉动中心；再用 MAD 度量「这个人平时波动多大」，
/// 同样是低于基线 15%，对波动小的人是信号，对波动大的人只是噪声。
public struct RobustBaseline: Equatable, Sendable {
    /// 归一化常数：正态分布下 MAD × 1.4826 ≈ 标准差，
    /// 于是 `robustZ` 可以按「几个标准差」来读。
    public static let madToStandardDeviation = 1.4826

    public let center: Double
    /// 归一化后的 MAD。读数完全一致时为 0。
    public let scale: Double
    public let sampleCount: Int

    public init?(values: [Double]) {
        guard let center = Self.median(values) else { return nil }
        self.center = center
        let deviations = values.map { abs($0 - center) }
        scale = (Self.median(deviations) ?? 0) * Self.madToStandardDeviation
        sampleCount = values.count
    }

    public init?(values: [Int]) {
        self.init(values: values.map(Double.init))
    }

    /// 相对中位数的偏离比例，用于可解释文案（「低于中位数 18%」）。
    public func relativeDelta(_ value: Double) -> Double? {
        guard center > 0 else { return nil }
        return (value - center) / center
    }

    /// 以这个人自身波动为单位的偏离量。
    /// 基线读数完全一致时 scale 为 0，无从计算，返回 nil。
    public func robustZ(_ value: Double) -> Double? {
        guard scale > 0 else { return nil }
        return (value - center) / scale
    }

    /// 偏离是否超出这个人自身的日常波动。
    ///
    /// scale 为 0 时没有波动可参照（基线太短或读数恒定），不拿这一关
    /// 卡住判定——此时固定百分比阈值仍然是唯一的门槛。
    public func exceedsOwnVariation(_ value: Double, minimumZ: Double) -> Bool {
        guard let z = robustZ(value) else { return true }
        return abs(z) >= minimumZ
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }
}
