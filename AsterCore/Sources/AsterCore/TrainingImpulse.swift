import Foundation

/// Banister TRIMP（Training Impulse, 1975）——用心率把一次训练的负荷算出来。
///
/// `TRIMP = 时长(min) × ΔHR_ratio × 0.64 × e^(k · ΔHR_ratio)`
/// 其中 `ΔHR_ratio = (运动心率 − 静息心率) / (最大心率 − 静息心率)`，
/// `k` 男 1.92 / 女 1.67（Banister 原文按性别分别拟合）。
///
/// **逐样本积分，不用平均心率。** `e^x` 是凸函数，按 Jensen 不等式，
/// 拿整段平均心率代进去会系统性低估间歇训练——30 分钟 120bpm 加 30 分钟
/// 180bpm 的真实负荷，远高于 60 分钟 150bpm。GoldenCheetah 的
/// `TRIMPPoints.cpp` 用的是平均心率（历史包袱，它另开了一个 Zonal 变体来补），
/// 我们有逐点序列，直接积分。
///
/// 算不出来时返回 `nil` 而不是 0：0 的意思是「练了但没负荷」，
/// 算不出来是「不知道」。这两件事在基线统计里必须分开。
public enum TrainingImpulse {
    /// 改算法必须升版本号：旧记录按时长档位估的负荷和 TRIMP 不可比，
    /// 混进同一条基线做 7 天/21 天对比就是错的。同 `hrvMethod` 的道理。
    public static let algorithmVersion = "banister-trimp.v1"

    /// 不影响结果、但需要如实告诉用户的情况。
    public enum QualityFlag: String, Codable, Equatable, Sendable {
        /// 心率样本之间出现超过 `maximumSampleGap` 的空档（设备掉线），
        /// 空档按上限截断计入，负荷因此偏低。
        case heartRateGaps
        /// 有样本低于静息心率，这部分按 0 计（不让公式出负数）。
        case samplesBelowResting
        /// 最大心率是按年龄公式推的，不是实测。
        case estimatedMaximumHeartRate
    }

    public struct Result: Equatable, Sendable {
        /// 原始 Banister TRIMP 值。
        public let trimp: Double
        /// 归一化刻度：在乳酸阈心率下练满 1 小时 = 100。
        /// 裸 TRIMP 值对用户没有意义（「87」是多少？），这个有。
        /// 取自 GoldenCheetah 的 TRIMP(100)。
        public let normalizedTo100: Double?
        /// 真正参与积分的时长，可能小于训练时长（心率有空档时）。
        public let coveredMinutes: Double
        public let qualityFlags: Set<QualityFlag>
        public let algorithmVersion: String
    }

    /// 相邻两个心率样本间隔超过这个值，就当作设备掉线：那段时间按这个上限
    /// 计入而不是原样累加，否则中途丢 20 分钟信号会被当成「一直保持那个心率」。
    public static let maximumSampleGap: TimeInterval = 60

    /// Banister 的性别系数。`unspecified` 取男性值——这是保守选择：
    /// 1.92 > 1.67，同样心率算出的负荷更高，宁可高估负荷（提示多休息）
    /// 也不低估（鼓励继续练）。
    static func sexCoefficient(_ sex: BiologicalSex) -> Double {
        switch sex {
        case .female: 1.67
        case .male, .unspecified: 1.92
        }
    }

    /// Tanaka 2001：`208 − 0.7 × 年龄`。比老的 `220 − 年龄` 准，
    /// 但个体误差仍有 ±10bpm 上下，所以有实测值时一律优先实测。
    public static func estimatedMaximumHeartRate(age: Int) -> Int? {
        guard age > 0, age < 120 else { return nil }
        return Int((208.0 - 0.7 * Double(age)).rounded())
    }

    /// 最大心率：实测优先，公式兜底。
    ///
    /// 取两者较大值，因为从没练到过高强度的人，历史实测最大值会明显偏低，
    /// 用它当分母会让所有 TRIMP 虚高。
    public static func maximumHeartRate(
        observedPeaks: [Int],
        age: Int?
    ) -> (value: Int, isEstimated: Bool)? {
        let observed = observedPeaks.filter { $0 > 0 }.max()
        let formula = age.flatMap(estimatedMaximumHeartRate(age:))
        switch (observed, formula) {
        case let (observed?, formula?):
            return observed >= formula ? (observed, false) : (formula, true)
        case let (observed?, nil): return (observed, false)
        case let (nil, formula?): return (formula, true)
        case (nil, nil): return nil
        }
    }

    /// - Returns: `nil` 表示算不出来——没有样本、最大心率不高于静息心率、
    ///   或者有效时长为 0。**不要把 nil 当成 0。**
    public static func compute(
        samples: [WorkoutHeartRateSample],
        restingHeartRate: Int,
        maximumHeartRate: Int,
        isMaximumHeartRateEstimated: Bool = false,
        biologicalSex: BiologicalSex
    ) -> Result? {
        // GoldenCheetah 同款守卫：分母不成立就不给值，而不是给 0。
        guard maximumHeartRate > restingHeartRate, restingHeartRate > 0 else {
            return nil
        }
        let ordered = samples.sorted { $0.timestamp < $1.timestamp }
        guard ordered.count >= 2 else { return nil }

        let reserve = Double(maximumHeartRate - restingHeartRate)
        let k = sexCoefficient(biologicalSex)
        var flags: Set<QualityFlag> = isMaximumHeartRateEstimated
            ? [.estimatedMaximumHeartRate] : []

        var total = 0.0
        var coveredSeconds = 0.0
        for (current, next) in zip(ordered, ordered.dropFirst()) {
            let rawGap = next.timestamp.timeIntervalSince(current.timestamp)
            guard rawGap > 0 else { continue }
            let seconds = min(rawGap, maximumSampleGap)
            if rawGap > maximumSampleGap { flags.insert(.heartRateGaps) }

            // 梯形积分：对被积函数取两端平均，而不是对心率取平均——
            // 先平均心率再代进 e^x 就又犯了上面说的那个错。
            let lhs = integrand(current.beatsPerMinute, restingHeartRate, reserve, k, &flags)
            let rhs = integrand(next.beatsPerMinute, restingHeartRate, reserve, k, &flags)
            total += (lhs + rhs) / 2 * (seconds / 60)
            coveredSeconds += seconds
        }
        guard coveredSeconds > 0, total > 0 else { return nil }

        return Result(
            trimp: total,
            normalizedTo100: nil,
            coveredMinutes: coveredSeconds / 60,
            qualityFlags: flags,
            algorithmVersion: algorithmVersion
        )
    }

    /// 单点被积函数：`ΔHR_ratio × 0.64 × e^(k · ΔHR_ratio)`。
    /// 低于静息心率按 0 计——不让公式出负数（GoldenCheetah 同款处理）。
    private static func integrand(
        _ beatsPerMinute: Double,
        _ restingHeartRate: Int,
        _ reserve: Double,
        _ k: Double,
        _ flags: inout Set<QualityFlag>
    ) -> Double {
        let delta = beatsPerMinute - Double(restingHeartRate)
        guard delta > 0 else {
            flags.insert(.samplesBelowResting)
            return 0
        }
        // 超过最大心率的样本夹到 1.0：多半是传感器抖动，
        // 放任它会让 e^x 把一次误读放大成整段训练的主导项。
        let ratio = min(delta / reserve, 1.0)
        return ratio * 0.64 * exp(k * ratio)
    }

    /// 把原始 TRIMP 换算到「阈值心率练 1 小时 = 100」的刻度。
    ///
    /// 裸 TRIMP 值用户读不懂；这个刻度能直接说「今天相当于阈值下练了 1.3 小时」。
    /// 阈值心率没配置时返回 nil——不猜。
    public static func normalize(
        trimp: Double,
        thresholdHeartRate: Int,
        restingHeartRate: Int,
        maximumHeartRate: Int,
        biologicalSex: BiologicalSex
    ) -> Double? {
        guard maximumHeartRate > restingHeartRate,
              thresholdHeartRate > restingHeartRate else { return nil }
        let k = sexCoefficient(biologicalSex)
        let ratio = min(
            Double(thresholdHeartRate - restingHeartRate)
                / Double(maximumHeartRate - restingHeartRate),
            1.0
        )
        let hourAtThreshold = 60 * ratio * 0.64 * exp(k * ratio)
        guard hourAtThreshold > 0 else { return nil }
        return trimp / hourAtThreshold * 100
    }
}
