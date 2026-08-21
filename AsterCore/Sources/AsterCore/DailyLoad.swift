import Foundation

/// 今日负荷（压力的诚实版本）。
///
/// Google Health API 不返回 Fitbit 的压力分，本机也没有逐搏心率，所以
/// App 不模仿 Garmin 给 0–100 的压力数值。取而代之：把今天的 HRV、
/// 静息心率与夜间最低心率分别与个人近 14 天基线比较，给一个可解释的
/// 定性档位。三路里有几路可用就用几路，缺的那路不参与判定；
/// 没有足够基线或今天缺数据时明确回答 unknown，不猜。
public enum DailyLoadLevel: String, Codable, Equatable, Sendable {
    case elevated
    case normal
    case recovered
    case unknown

    public var title: String {
        L("dailyLoad.level.\(rawValue).title")
    }
}

public struct DailyLoadAssessment: Equatable, Sendable {
    public let level: DailyLoadLevel
    /// 一句话依据，引用真实观测值与基线差值。
    public let detail: String
    public let baselineDayCount: Int

    public init(level: DailyLoadLevel, detail: String, baselineDayCount: Int) {
        self.level = level
        self.detail = detail
        self.baselineDayCount = max(0, baselineDayCount)
    }
}

public struct BaselineLearningCardContent: Equatable, Sendable {
    public static let minimumBaselineDays = 3

    public var title: String { L("baselineLearning.title") }
    public var status: String { L("baselineLearning.status") }
    public var actionTitle: String { L("baselineLearning.action") }
    public let baselineDayCount: Int
    public let remainingDays: Int

    public init(baselineDayCount: Int) {
        self.baselineDayCount = max(0, baselineDayCount)
        remainingDays = max(0, Self.minimumBaselineDays - self.baselineDayCount)
    }

    public var detail: String {
        if remainingDays > 0 {
            return L("baselineLearning.detail.pending", remainingDays)
        }
        return L("baselineLearning.detail.incompleteToday")
    }

    public var progressText: String {
        L(
            "baselineLearning.progress",
            min(baselineDayCount, Self.minimumBaselineDays),
            Self.minimumBaselineDays
        )
    }

    public var explanationTitle: String {
        remainingDays > 0 ? L("baselineLearning.explain.baseline") : L("baselineLearning.explain.today")
    }

    public var nextStep: String {
        if remainingDays > 0 {
            return L("baselineLearning.nextStep.pending", remainingDays)
        }
        return L("baselineLearning.nextStep.syncToday")
    }
}

public enum DailyLoadEstimator {
    /// HRV 明显低于基线，或静息心率、夜间最低心率明显高于基线 → 负荷偏高。
    /// 阈值取常见文献范围的保守端；这是生活方式提示，不是诊断。
    private static let hrvElevatedDrop = -0.15
    private static let rhrElevatedRise = 0.08
    private static let hrvRecoveredRise = 0.08
    /// 夜间最低心率的日间波动比静息心率还小，同样的 8% 在这里等于
    /// 一个很大的偏移，几乎永远触发不了。阈值收到 5%，其余两道关
    /// （MAD 与基线天数）保持一致。
    private static let nightlyLowElevatedRise = 0.05
    /// 除了固定百分比，偏离还必须超过这个人自身波动的 2 个 MAD 标准差。
    /// 两道关是 AND：百分比是所有人共用的下限（波动极小的人也不会因为
    /// 3% 的抖动被判偏高），MAD 则按个人波动收紧或放宽。
    private static let minimumRobustZ = 2.0
    private static let minimumBaselineDays = 3
    private static let baselineWindowDays = 14

    public static func assess(
        history: [DailyHealthRecord],
        calendar: Calendar = .autoupdatingCurrent,
        today: Date = Date()
    ) -> DailyLoadAssessment {
        let sorted = history.sorted { $0.date < $1.date }
        guard
            let latest = sorted.last,
            calendar.isDate(latest.date, inSameDayAs: today)
        else {
            return DailyLoadAssessment(
                level: .unknown,
                detail: L("dailyLoad.noSyncToday"),
                baselineDayCount: 0
            )
        }

        let baseline =
            sorted
            .dropLast()
            .suffix(baselineWindowDays)
        // 只拿与今天同口径的历史 HRV 当参照；今天口径未知则整条 HRV
        // 信号缺席，判定退化到静息心率和夜间最低心率两路。
        let hrvBaseline = DailyHealthRecord.comparableHRVValues(
            in: baseline,
            matching: latest.hrvMethod
        )
        let rhrBaseline = baseline.compactMap(\.restingHeartRate)
        let nightlyLowBaseline = baseline.compactMap(\.nightlyLowHeartRate)

        var hrvSignal: MetricSignal?
        var rhrSignal: MetricSignal?
        var nightlyLowSignal: MetricSignal?

        if let todayHRV = latest.hrvMilliseconds,
            hrvBaseline.count >= minimumBaselineDays,
            let reference = RobustBaseline(values: hrvBaseline),
            let delta = reference.relativeDelta(Double(todayHRV))
        {
            hrvSignal = MetricSignal(
                delta: delta,
                exceedsOwnVariation: reference.exceedsOwnVariation(
                    Double(todayHRV),
                    minimumZ: minimumRobustZ
                ),
                text: L(
                    "dailyLoad.signal.hrv",
                    todayHRV,
                    deltaLabel(
                        delta,
                        reference: L("dailyLoad.reference.recentMedian", hrvBaseline.count)
                    )
                )
            )
        }
        if let todayRHR = latest.restingHeartRate,
            rhrBaseline.count >= minimumBaselineDays,
            let reference = RobustBaseline(values: rhrBaseline),
            let delta = reference.relativeDelta(Double(todayRHR))
        {
            rhrSignal = MetricSignal(
                delta: delta,
                exceedsOwnVariation: reference.exceedsOwnVariation(
                    Double(todayRHR),
                    minimumZ: minimumRobustZ
                ),
                text: L(
                    "dailyLoad.signal.restingHeartRate",
                    todayRHR,
                    deltaLabel(delta, reference: L("dailyLoad.reference.median"))
                )
            )
        }
        if let todayNightlyLow = latest.nightlyLowHeartRate,
            nightlyLowBaseline.count >= minimumBaselineDays,
            let reference = RobustBaseline(values: nightlyLowBaseline),
            let delta = reference.relativeDelta(Double(todayNightlyLow))
        {
            nightlyLowSignal = MetricSignal(
                delta: delta,
                exceedsOwnVariation: reference.exceedsOwnVariation(
                    Double(todayNightlyLow),
                    minimumZ: minimumRobustZ
                ),
                text: L(
                    "dailyLoad.signal.nightlyLow",
                    todayNightlyLow,
                    deltaLabel(delta, reference: L("dailyLoad.reference.median"))
                )
            )
        }

        let signals = [hrvSignal, rhrSignal, nightlyLowSignal].compactMap { $0 }
        guard !signals.isEmpty else {
            return DailyLoadAssessment(
                level: .unknown,
                detail: L("dailyLoad.baselineTooShort", minimumBaselineDays),
                baselineDayCount: max(hrvBaseline.count, rhrBaseline.count, nightlyLowBaseline.count)
            )
        }

        let detail = L(
            "dailyLoad.detail.sentence",
            signals.map(\.text).joined(separator: L("dailyLoad.signalSeparator"))
        )
        let baselineDays = max(hrvBaseline.count, rhrBaseline.count, nightlyLowBaseline.count)

        let elevated =
            (hrvSignal?.crossed(hrvElevatedDrop, direction: .below) ?? false)
            || (rhrSignal?.crossed(rhrElevatedRise, direction: .above) ?? false)
            || (nightlyLowSignal?.crossed(
                nightlyLowElevatedRise,
                direction: .above
            ) ?? false)
        if elevated {
            return DailyLoadAssessment(
                level: .elevated,
                detail: detail,
                baselineDayCount: baselineDays
            )
        }
        if hrvSignal?.crossed(hrvRecoveredRise, direction: .above) ?? false,
            rhrSignal.map({ $0.delta <= 0 }) ?? true,
            nightlyLowSignal.map({ $0.delta <= 0 }) ?? true
        {
            return DailyLoadAssessment(
                level: .recovered,
                detail: detail,
                baselineDayCount: baselineDays
            )
        }
        // 百分比越界但没超出个人日常波动时，卡片会显示「低于中位数 17%」
        // 却判正常，看起来像坏了。把这一步说清楚，别让用户自己猜。
        let suppressed =
            (hrvSignal?.suppressed(hrvElevatedDrop, direction: .below) ?? false)
            || (hrvSignal?.suppressed(hrvRecoveredRise, direction: .above) ?? false)
            || (rhrSignal?.suppressed(rhrElevatedRise, direction: .above) ?? false)
            || (nightlyLowSignal?.suppressed(
                nightlyLowElevatedRise,
                direction: .above
            ) ?? false)
        return DailyLoadAssessment(
            level: .normal,
            detail: suppressed ? L("dailyLoad.detail.withinOwnVariation", detail) : detail,
            baselineDayCount: baselineDays
        )
    }

    private struct MetricSignal {
        enum Direction {
            case above
            case below
        }

        let delta: Double
        let exceedsOwnVariation: Bool
        let text: String

        /// 固定百分比阈值与个人波动两道关都过了才算越界。
        func crossed(_ threshold: Double, direction: Direction) -> Bool {
            passesThreshold(threshold, direction: direction) && exceedsOwnVariation
        }

        /// 过了百分比阈值、但被个人波动这一关拦下。
        func suppressed(_ threshold: Double, direction: Direction) -> Bool {
            passesThreshold(threshold, direction: direction) && !exceedsOwnVariation
        }

        private func passesThreshold(
            _ threshold: Double,
            direction: Direction
        ) -> Bool {
            switch direction {
            case .above: delta >= threshold
            case .below: delta <= threshold
            }
        }
    }

    private static func deltaLabel(_ delta: Double, reference: String) -> String {
        let percent = Int((abs(delta) * 100).rounded())
        if percent == 0 {
            return L("dailyLoad.delta.near", reference)
        }
        return delta < 0
            ? L("dailyLoad.delta.below", reference, percent)
            : L("dailyLoad.delta.above", reference, percent)
    }
}
