import Foundation
import Testing

@testable import AsterCore

@Suite("Daily load assessment")
struct DailyLoadTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let today = Date(timeIntervalSince1970: 1_722_470_400)

    private func record(
        daysAgo: Int,
        hrv: Int?,
        rhr: Int?,
        nightlyLow: Int? = nil
    ) -> DailyHealthRecord {
        DailyHealthRecord(
            date: calendar.date(byAdding: .day, value: -daysAgo, to: today)!,
            sleepMinutes: nil,
            hrvMilliseconds: hrv,
            hrvMethod: .sdnn,
            restingHeartRate: rhr,
            nightlyLowHeartRate: nightlyLow,
            steps: nil
        )
    }

    @Test("HRV 明显低于基线判定为负荷偏高，依据引用真实数字")
    func elevatedWhenHRVDrops() {
        let history = [
            record(daysAgo: 4, hrv: 52, rhr: 54),
            record(daysAgo: 3, hrv: 50, rhr: 55),
            record(daysAgo: 2, hrv: 54, rhr: 53),
            record(daysAgo: 1, hrv: 52, rhr: 54),
            record(daysAgo: 0, hrv: 40, rhr: 57),
        ]
        let assessment = DailyLoadEstimator.assess(
            history: history,
            calendar: calendar,
            today: today
        )
        #expect(assessment.level == .elevated)
        #expect(assessment.detail.contains("40 毫秒"))
        #expect(assessment.detail.contains("低于"))
        #expect(assessment.baselineDayCount == 4)
    }

    @Test("接近基线判定为正常")
    func normalNearBaseline() {
        let history = [
            record(daysAgo: 3, hrv: 50, rhr: 54),
            record(daysAgo: 2, hrv: 52, rhr: 55),
            record(daysAgo: 1, hrv: 51, rhr: 54),
            record(daysAgo: 0, hrv: 52, rhr: 54),
        ]
        let assessment = DailyLoadEstimator.assess(
            history: history,
            calendar: calendar,
            today: today
        )
        #expect(assessment.level == .normal)
    }

    @Test("HRV 高于基线且静息心率未升判定为恢复良好")
    func recoveredWhenHRVRises() {
        let history = [
            record(daysAgo: 3, hrv: 50, rhr: 55),
            record(daysAgo: 2, hrv: 48, rhr: 56),
            record(daysAgo: 1, hrv: 51, rhr: 55),
            record(daysAgo: 0, hrv: 58, rhr: 54),
        ]
        let assessment = DailyLoadEstimator.assess(
            history: history,
            calendar: calendar,
            today: today
        )
        #expect(assessment.level == .recovered)
    }

    @Test("夜间最低心率抬高时单独就能判偏高，HRV 与静息心率还没动")
    func elevatedWhenNightlyLowRises() {
        // HRV 和静息心率都还在基线上，只有夜间最低心率从 48 抬到 53。
        // 这正是它存在的理由：前一天的负荷、酒精或感染前驱先在夜里显形。
        let history = [
            record(daysAgo: 4, hrv: 52, rhr: 54, nightlyLow: 48),
            record(daysAgo: 3, hrv: 50, rhr: 55, nightlyLow: 47),
            record(daysAgo: 2, hrv: 54, rhr: 53, nightlyLow: 49),
            record(daysAgo: 1, hrv: 52, rhr: 54, nightlyLow: 48),
            record(daysAgo: 0, hrv: 52, rhr: 54, nightlyLow: 53),
        ]
        let assessment = DailyLoadEstimator.assess(
            history: history,
            calendar: calendar,
            today: today
        )
        #expect(assessment.level == .elevated)
        #expect(assessment.detail.contains("夜间最低心率 53 次/分"))
        #expect(assessment.detail.contains("高于"))
    }

    @Test("夜间最低心率同样要越过个人自身的波动才算数")
    func nightlyLowRespectsPersonalVariability() {
        // 同样是抬高 5 拍，但这个人的夜间最低心率本来就在 44–56 之间摆。
        let history = [
            record(daysAgo: 4, hrv: 52, rhr: 54, nightlyLow: 44),
            record(daysAgo: 3, hrv: 50, rhr: 55, nightlyLow: 56),
            record(daysAgo: 2, hrv: 54, rhr: 53, nightlyLow: 45),
            record(daysAgo: 1, hrv: 52, rhr: 54, nightlyLow: 55),
            record(daysAgo: 0, hrv: 52, rhr: 54, nightlyLow: 53),
        ]
        let assessment = DailyLoadEstimator.assess(
            history: history,
            calendar: calendar,
            today: today
        )
        #expect(assessment.level == .normal)
    }

    @Test("没有夜间最低心率的日子照常用另外两路判定")
    func missingNightlyLowDoesNotBlockAssessment() {
        // Google Health 那条路和不戴表睡觉的用户都拿不到这个字段。
        let history = [
            record(daysAgo: 4, hrv: 52, rhr: 54),
            record(daysAgo: 3, hrv: 50, rhr: 55),
            record(daysAgo: 2, hrv: 54, rhr: 53),
            record(daysAgo: 1, hrv: 52, rhr: 54),
            record(daysAgo: 0, hrv: 40, rhr: 57),
        ]
        let assessment = DailyLoadEstimator.assess(
            history: history,
            calendar: calendar,
            today: today
        )
        #expect(assessment.level == .elevated)
        #expect(!assessment.detail.contains("夜间最低心率"))
    }

    @Test("夜间最低心率抬高时不再判恢复良好，哪怕 HRV 升了")
    func nightlyLowBlocksRecovered() {
        let history = [
            record(daysAgo: 3, hrv: 50, rhr: 55, nightlyLow: 48),
            record(daysAgo: 2, hrv: 48, rhr: 56, nightlyLow: 47),
            record(daysAgo: 1, hrv: 51, rhr: 55, nightlyLow: 49),
            record(daysAgo: 0, hrv: 58, rhr: 54, nightlyLow: 52),
        ]
        let assessment = DailyLoadEstimator.assess(
            history: history,
            calendar: calendar,
            today: today
        )
        #expect(assessment.level != .recovered)
    }

    @Test("基线不足或今天缺数据时明确说明基线仍在建立，不猜档位")
    func unknownWithoutBaseline() {
        let tooFewDays = [
            record(daysAgo: 1, hrv: 50, rhr: 55),
            record(daysAgo: 0, hrv: 40, rhr: 60),
        ]
        #expect(
            DailyLoadEstimator.assess(
                history: tooFewDays,
                calendar: calendar,
                today: today
            ).level == .unknown
        )
        let noToday = [
            record(daysAgo: 4, hrv: 50, rhr: 55),
            record(daysAgo: 3, hrv: 50, rhr: 55),
            record(daysAgo: 2, hrv: 50, rhr: 55),
        ]
        #expect(
            DailyLoadEstimator.assess(
                history: noToday,
                calendar: calendar,
                today: today
            ).level == .unknown
        )
        #expect(
            DailyLoadEstimator.assess(
                history: [],
                calendar: calendar,
                today: today
            ).level == .unknown
        )
    }

    @Test("同样的跌幅：波动小的人判偏高，波动大的人算日常波动")
    func personalVariabilityDecidesTheVerdict() {
        let steady = [
            record(daysAgo: 6, hrv: 60, rhr: 55),
            record(daysAgo: 5, hrv: 61, rhr: 55),
            record(daysAgo: 4, hrv: 60, rhr: 55),
            record(daysAgo: 3, hrv: 59, rhr: 55),
            record(daysAgo: 2, hrv: 60, rhr: 55),
            record(daysAgo: 1, hrv: 61, rhr: 55),
            record(daysAgo: 0, hrv: 50, rhr: 55),
        ]
        let volatile = [
            record(daysAgo: 6, hrv: 40, rhr: 55),
            record(daysAgo: 5, hrv: 80, rhr: 55),
            record(daysAgo: 4, hrv: 45, rhr: 55),
            record(daysAgo: 3, hrv: 75, rhr: 55),
            record(daysAgo: 2, hrv: 44, rhr: 55),
            record(daysAgo: 1, hrv: 78, rhr: 55),
            record(daysAgo: 0, hrv: 49, rhr: 55),
        ]

        #expect(
            DailyLoadEstimator.assess(
                history: steady,
                calendar: calendar,
                today: today
            ).level == .elevated
        )

        let volatileAssessment = DailyLoadEstimator.assess(
            history: volatile,
            calendar: calendar,
            today: today
        )
        #expect(volatileAssessment.level == .normal)
        // 卡片会同时显示「低于中位数 18%」和「正常」，必须解释清楚，
        // 否则看起来像判定坏了。
        #expect(volatileAssessment.detail.contains("这仍在你日常波动范围内"))
    }

    @Test("一次异常读数不再把基线本身拉歪")
    func outlierDayDoesNotPoisonTheBaseline() {
        // 第 5 天是一次明显的坏样本；用均值会把基线拉低到 47，
        // 于是今天的 52 反而看着「高于基线」。
        let history = [
            record(daysAgo: 5, hrv: 12, rhr: 55),
            record(daysAgo: 4, hrv: 52, rhr: 55),
            record(daysAgo: 3, hrv: 54, rhr: 55),
            record(daysAgo: 2, hrv: 53, rhr: 55),
            record(daysAgo: 1, hrv: 52, rhr: 55),
            record(daysAgo: 0, hrv: 52, rhr: 55),
        ]

        let assessment = DailyLoadEstimator.assess(
            history: history,
            calendar: calendar,
            today: today
        )

        #expect(assessment.level == .normal)
        #expect(assessment.detail.contains("接近近 5 天中位数"))
    }

    @Test("基线学习卡用真实天数说明还差多久")
    func baselineLearningCardCountsRemainingDays() {
        let content = BaselineLearningCardContent(baselineDayCount: 1)

        #expect(content.title == "海星正在认识你的节律")
        #expect(content.status == "基线建立中")
        #expect(content.detail == "还差约 2 天形成个人基线，继续佩戴可获得更准确的建议。")
        #expect(content.actionTitle == "查看还缺什么")
        #expect(content.progressText == "1/3 天")
        #expect(content.explanationTitle == "个人基线还差什么")
        #expect(content.nextStep == "继续佩戴并每天同步 HRV 或静息心率，再积累 2 天。")
    }

    @Test("基线天数足够但今天缺读数时不显示还差零天")
    func baselineLearningCardHandlesMissingToday() {
        let content = BaselineLearningCardContent(baselineDayCount: 3)

        #expect(content.remainingDays == 0)
        #expect(content.detail == "今天的数据还没同步完整，继续佩戴并刷新后可获得更准确的建议。")
        #expect(content.progressText == "3/3 天")
        #expect(content.explanationTitle == "今天还差什么")
        #expect(content.nextStep == "同步今天的 HRV 或静息心率后，再查看运动与恢复建议。")
    }
}
