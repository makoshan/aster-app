import Foundation

public struct HRVSample: Equatable, Sendable {
    public let milliseconds: Double
    public let observedAt: Date

    public init(milliseconds: Double, observedAt: Date) {
        self.milliseconds = milliseconds
        self.observedAt = observedAt
    }
}

/// 今天的 HRV 代表值。
///
/// 之前取「窗口内最后一条样本」，那条可能是下午开会时测的——同一天里
/// 白天样本和夜间样本能差 30% 以上，于是「今天 vs 基线」比的其实是
/// 采样时点，不是身体状态。这里改成优先取夜间样本的中位数：睡眠期间
/// 姿势和活动都稳定，是业界（Whoop/Oura 等）拿来做基线的时段。
///
/// 没有夜间样本时不返回 nil——iPhone-only 或不戴表睡觉的用户会因此
/// 整天没有 HRV。退回当天全部样本的中位数，并用 `window` 标明来源。
public enum NightlyHRV {
    /// 启发式睡眠窗：前一天 21:00 到当天 09:00。
    /// 不用真实睡眠区间，是因为睡眠分期本身也可能缺失或滞后同步。
    public static let windowStartHour = -3
    public static let windowEndHour = 9

    public enum Window: String, Equatable, Sendable {
        case overnight
        case fullDay
    }

    public struct Reading: Equatable, Sendable {
        public let milliseconds: Double
        public let sampleCount: Int
        public let window: Window
        /// 参与这个代表值的最晚样本时间。中位数没有自己的时刻，聚合窗口的
        /// 终点是唯一诚实的答案——写同步时间就是拿"我什么时候读的"
        /// 冒充"身体什么时候是这样的"。
        public let observedAt: Date

        public init(
            milliseconds: Double,
            sampleCount: Int,
            window: Window,
            observedAt: Date
        ) {
            self.milliseconds = milliseconds
            self.sampleCount = sampleCount
            self.window = window
            self.observedAt = observedAt
        }
    }

    public static func reading(
        from samples: [HRVSample],
        day: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Reading? {
        guard !samples.isEmpty else { return nil }

        let startOfDay = calendar.startOfDay(for: day)
        let nightStart = calendar.date(
            byAdding: .hour,
            value: windowStartHour,
            to: startOfDay
        ) ?? startOfDay
        let nightEnd = calendar.date(
            byAdding: .hour,
            value: windowEndHour,
            to: startOfDay
        ) ?? startOfDay

        let overnight = samples.filter {
            $0.observedAt >= nightStart && $0.observedAt < nightEnd
        }
        if let median = RobustBaseline.median(overnight.map(\.milliseconds)),
           let latest = overnight.map(\.observedAt).max() {
            return Reading(
                milliseconds: median,
                sampleCount: overnight.count,
                window: .overnight,
                observedAt: latest
            )
        }
        guard
            let median = RobustBaseline.median(samples.map(\.milliseconds)),
            let latest = samples.map(\.observedAt).max()
        else {
            return nil
        }
        return Reading(
            milliseconds: median,
            sampleCount: samples.count,
            window: .fullDay,
            observedAt: latest
        )
    }
}
