import Foundation

/// 主观心情和客观负荷的同期对照。
///
/// 这是 `MoodCheckIn` 存在的理由兑现的地方：手表只知道 HRV 掉了多少，
/// 用户只知道自己今天很烦，两边各说各的都不足以下结论。把同一天的两份
/// 记录摆在一起，至少能回答一个具体问题——「我难受的那几天，手表看得出来吗」。
///
/// 只报原始天数，不报相关系数、不做显著性检验。十几天的样本算出来的 r
/// 是噪声，印成小数点后两位只会显得比实际可信。
public struct MoodLoadOverlap: Equatable, Sendable {
    /// 往回看多久。再长就跨越了作息变化，两个月前的烦躁和今天的基线没关系。
    public static let windowDays = 30
    /// 少于这个天数不下任何结论。7 天是「一个星期里出现过几次」的最低门槛，
    /// 不是统计意义上的充分，卡片的免责句里照实说了。
    public static let minimumPairedDays = 7
    /// 当天几条自评的平均分低到这里，才算「难受的一天」。
    /// 取 -0.5 而不是 0：记了一条「有点烦」加一条「平和」的日子不该算进去。
    public static let unpleasantThreshold = -0.5

    /// 既记了心情、当天又有可判定读数的天数。
    public let pairedDayCount: Int
    public let unpleasantDayCount: Int
    public let unpleasantDaysWithElevatedLoad: Int
    public let otherDayCount: Int
    public let otherDaysWithElevatedLoad: Int

    public init(
        pairedDayCount: Int,
        unpleasantDayCount: Int,
        unpleasantDaysWithElevatedLoad: Int,
        otherDayCount: Int,
        otherDaysWithElevatedLoad: Int
    ) {
        self.pairedDayCount = max(0, pairedDayCount)
        self.unpleasantDayCount = max(0, unpleasantDayCount)
        self.unpleasantDaysWithElevatedLoad = max(0, unpleasantDaysWithElevatedLoad)
        self.otherDayCount = max(0, otherDayCount)
        self.otherDaysWithElevatedLoad = max(0, otherDaysWithElevatedLoad)
    }

    public static let empty = MoodLoadOverlap(
        pairedDayCount: 0,
        unpleasantDayCount: 0,
        unpleasantDaysWithElevatedLoad: 0,
        otherDayCount: 0,
        otherDaysWithElevatedLoad: 0
    )

    public var isReady: Bool { pairedDayCount >= Self.minimumPairedDays }

    public var remainingDays: Int {
        max(0, Self.minimumPairedDays - pairedDayCount)
    }

    public var elevatedDayCount: Int {
        unpleasantDaysWithElevatedLoad + otherDaysWithElevatedLoad
    }

    /// 难受的日子里手表也看得出来的比例。一天都没记过难受时是 nil——
    /// 分母为零不该当成 0%，那会读成「手表一次都没看出来」。
    public var agreementRate: Double? {
        guard unpleasantDayCount > 0 else { return nil }
        return Double(unpleasantDaysWithElevatedLoad) / Double(unpleasantDayCount)
    }

    /// 这段时间客观侧一次都没判过偏高，就没有可对照的对象。
    /// 这时说「手表看不出来」是错的：它不是没看出你的烦躁，是这段时间
    /// 根本没有偏高日可比。0/5 和「比过了，对不上」是两回事。
    public var hasNothingToCompare: Bool {
        isReady && elevatedDayCount == 0
    }

    public var title: String {
        guard isReady else {
            return L("mood.load.title.collecting")
        }
        if hasNothingToCompare {
            return L("mood.load.title.noElevated")
        }
        guard let rate = agreementRate else {
            return L("mood.load.title.noUnpleasant")
        }
        if rate >= 0.6 {
            return L("mood.load.title.highAgreement")
        }
        if rate <= 0.25 {
            return L("mood.load.title.lowAgreement")
        }
        return L("mood.load.title.unclear")
    }

    public var detail: String {
        guard isReady else {
            return L("mood.load.detail.collecting", pairedDayCount, Self.minimumPairedDays, remainingDays)
        }
        if hasNothingToCompare {
            if unpleasantDayCount > 0 {
                return L("mood.load.detail.noElevated.unpleasant", Self.windowDays, pairedDayCount, unpleasantDayCount)
            }
            return L("mood.load.detail.noElevated.calm", Self.windowDays, pairedDayCount)
        }
        guard unpleasantDayCount > 0 else {
            return L("mood.load.detail.noUnpleasant", Self.windowDays, pairedDayCount, otherDaysWithElevatedLoad)
        }
        return L("mood.load.detail.comparison", Self.windowDays, pairedDayCount, unpleasantDayCount, unpleasantDaysWithElevatedLoad, otherDayCount, otherDaysWithElevatedLoad)
    }

    /// 结论后面永远跟着的那句话。低一致度不是坏消息，得说清楚。
    public var caveat: String {
        guard isReady else {
            return L("mood.load.caveat.sameDay")
        }
        if hasNothingToCompare {
            return L("mood.load.caveat.waitForElevated")
        }
        guard let rate = agreementRate else {
            return L("mood.load.caveat.sameDay")
        }
        if rate <= 0.25 {
            return L("mood.load.caveat.lowAgreement")
        }
        return L("mood.load.caveat.sample", pairedDayCount)
    }
}

public enum MoodLoadOverlapEstimator {
    public static func assess(
        checkIns: [MoodCheckIn],
        history: [DailyHealthRecord],
        calendar: Calendar = .autoupdatingCurrent,
        today: Date = Date()
    ) -> MoodLoadOverlap {
        guard !checkIns.isEmpty, !history.isEmpty else {
            return .empty
        }
        let sortedHistory = history.sorted { $0.date < $1.date }
        var paired = 0
        var unpleasant = 0
        var unpleasantElevated = 0
        var other = 0
        var otherElevated = 0

        for offset in 0..<MoodLoadOverlap.windowDays {
            guard
                let day = calendar.date(byAdding: .day, value: -offset, to: today)
            else {
                continue
            }
            let scores = checkIns
                .filter { calendar.isDate($0.recordedAt, inSameDayAs: day) }
                .map { Double($0.valence.rawValue) }
            guard !scores.isEmpty else {
                continue
            }
            // 判定要按「那一天当时」算，不能拿今天的基线倒推：负荷估计本来
            // 就是和之前 14 天比出来的，用整段历史会把未来的数据算进基线。
            let dayStart = calendar.startOfDay(for: day)
            let upToDay = sortedHistory.filter {
                $0.date < dayStart || calendar.isDate($0.date, inSameDayAs: day)
            }
            let assessment = DailyLoadEstimator.assess(
                history: upToDay,
                calendar: calendar,
                today: day
            )
            guard assessment.level != .unknown else {
                continue
            }

            paired += 1
            let average = scores.reduce(0, +) / Double(scores.count)
            let isElevated = assessment.level == .elevated
            if average <= MoodLoadOverlap.unpleasantThreshold {
                unpleasant += 1
                if isElevated { unpleasantElevated += 1 }
            } else {
                other += 1
                if isElevated { otherElevated += 1 }
            }
        }

        return MoodLoadOverlap(
            pairedDayCount: paired,
            unpleasantDayCount: unpleasant,
            unpleasantDaysWithElevatedLoad: unpleasantElevated,
            otherDayCount: other,
            otherDaysWithElevatedLoad: otherElevated
        )
    }
}
