import Foundation

/// 夜间最低心率：心率派生信号里最干净的一条。
///
/// 白天的即时心率被姿势、说话、进食、咖啡因、室温同时推着走，同样是
/// +15 bpm，分不清是紧张还是刚上了趟楼。睡眠期这些混杂几乎全部消失：
/// 体位固定、无自主活动、时段也固定，剩下的偏移更可能来自前一天的
/// 训练负荷、酒精，或感染的前驱期。
///
/// 「最低」不取全夜最小值。PPG 有伪影，一条离群读数能低出十几 bpm，
/// 拿它当当天代表值等于把噪声直接写进基线，而且这种噪声是单向的
/// （伪影往低了偏），基线会被一路拉低。改取低位分位数，并要求样本量
/// 足够——手表夜里没戴满、只零星采了几条时，这个数不该被算出来。
public enum NightlyLowHeartRate {
    /// 启发式睡眠窗：前一天 21:00 到当天 09:00。
    /// 与 `NightlyHRV` 用同一个窗口，理由也一样——睡眠分期本身可能缺失
    /// 或滞后同步，用它开窗会让一部分用户永远拿不到这个指标。
    public static let windowStartHour = NightlyHRV.windowStartHour
    public static let windowEndHour = NightlyHRV.windowEndHour
    /// 低于这个样本数就不给结论。分位数需要样本量才有意义，
    /// 而夜里只有零星几条通常意味着表没戴满一夜。
    public static let minimumSampleCount = 20
    /// 取第 5 百分位而不是最小值，用来避开 PPG 伪影。
    public static let percentile = 0.05

    public struct Reading: Equatable, Sendable {
        public let beatsPerMinute: Double
        public let sampleCount: Int

        public init(beatsPerMinute: Double, sampleCount: Int) {
            self.beatsPerMinute = beatsPerMinute
            self.sampleCount = sampleCount
        }
    }

    /// 没有夜间样本时返回 nil，不退回全天样本。
    ///
    /// `NightlyHRV` 缺夜间数据时会退回当天全部样本的中位数，因为那仍然
    /// 是一个「今天的 HRV」。这里不能照搬：白天样本的低位分位数只是
    /// 「今天坐着时最放松的一刻」，和夜间最低心率不是同一个量，混在
    /// 一起比就又回到了拿两种东西当一种用。
    public static func reading(
        from samples: [HeartRateSample],
        day: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Reading? {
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

        let overnight = samples
            .filter { $0.observedAt >= nightStart && $0.observedAt < nightEnd }
            .map(\.beatsPerMinute)
            .sorted()
        guard overnight.count >= minimumSampleCount else { return nil }

        let index = Int(
            (Double(overnight.count - 1) * percentile).rounded()
        )
        return Reading(
            beatsPerMinute: overnight[index],
            sampleCount: overnight.count
        )
    }
}
