import Foundation
import Testing

@testable import AsterCore

struct MilestonePolicyTests {
    private func input(
        today: AgentInsightInput.Today,
        baseline: AgentInsightInput.Baseline?
    ) -> AgentInsightInput {
        AgentInsightInput(
            generatedAt: Date(timeIntervalSince1970: 1_754_000_000),
            localHour: 21,
            dataOrigin: "appleHealth",
            today: today,
            baseline: baseline
        )
    }

    @Test func stepsNeedBothRatioAndAbsoluteGain() {
        // 1.3 倍达到了，但只多走了 900 步——基线太低时比例会撒谎。
        let smallBase = input(
            today: .init(steps: 3900),
            baseline: .init(days: 7, steps: 3000)
        )
        #expect(MilestonePolicy.detect(input: smallBase).isEmpty)

        let real = input(
            today: .init(steps: 9000),
            baseline: .init(days: 7, steps: 6000)
        )
        #expect(MilestonePolicy.detect(input: real) == [.steps])
    }

    @Test func thinBaselineNeverFires() {
        let twoDays = input(
            today: .init(steps: 12000),
            baseline: .init(days: 2, steps: 6000)
        )
        #expect(MilestonePolicy.detect(input: twoDays).isEmpty)
        #expect(MilestonePolicy.detect(input: input(today: .init(steps: 12000), baseline: nil)).isEmpty)
    }

    @Test func sleepAndRestingHeartRateUseTheirOwnDirections() {
        let hit = input(
            today: .init(sleepMinutes: 460, restingHeartRate: 52),
            baseline: .init(days: 7, sleepMinutes: 400, restingHeartRate: 58)
        )
        #expect(MilestonePolicy.detect(input: hit) == [.sleep, .restingHeartRate])

        // 静息心率升高不是节点——这条只在降下来时报。
        let higher = input(
            today: .init(restingHeartRate: 64),
            baseline: .init(days: 7, restingHeartRate: 58)
        )
        #expect(MilestonePolicy.detect(input: higher).isEmpty)
    }

    @Test func aSingleHRVSpikeIsNeverCelebratedAsAMilestone() {
        // HRV 是敏感但非特异的身体反馈；一次升高可能是日常波动或伪影，
        // 不能被包装成用户「达成」的里程碑。
        let noMethod = input(
            today: .init(hrvMilliseconds: 70, hrvMethod: nil),
            baseline: .init(days: 7, hrvMilliseconds: 50)
        )
        #expect(MilestonePolicy.detect(input: noMethod).isEmpty)

        let withMethod = input(
            today: .init(hrvMilliseconds: 70, hrvMethod: .sdnn),
            baseline: .init(days: 7, hrvMilliseconds: 50)
        )
        #expect(MilestonePolicy.detect(input: withMethod).isEmpty)
        #expect(!HealthMilestone.heartRateVariability.title().contains("高位"))
        #expect(!HealthMilestone.heartRateVariability.title(language: .english).contains("back up"))
    }

    @Test func deliveryStopsAtDailyLimitAndSkipsRepeats() {
        let candidates: [HealthMilestone] = [.steps, .sleep]
        #expect(
            MilestonePolicy.nextToDeliver(candidates: candidates, deliveredToday: [])
                == .steps
        )
        // 同一类今天已经推过，顺延到下一条。
        #expect(
            MilestonePolicy.nextToDeliver(candidates: candidates, deliveredToday: [.steps])
                == .sleep
        )
        let full = Array(repeating: HealthMilestone.steps, count: MilestonePolicy.dailyLimit)
        #expect(
            MilestonePolicy.nextToDeliver(candidates: candidates, deliveredToday: full) == nil
        )
    }

    @Test func bodyCarriesBothNumbers() {
        let hit = input(
            today: .init(steps: 9000),
            baseline: .init(days: 7, steps: 6000)
        )
        let body = HealthMilestone.steps.body(input: hit, language: .chineseSimplified)
        #expect(body?.contains("9000") == true)
        #expect(body?.contains("6000") == true)
    }
}

@Suite("用餐时段判断")
struct MealTimingInsightTests {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(
            from: DateComponents(year: 2026, month: 8, day: day, hour: hour, minute: minute)
        )!
    }

    @Test("中午那盘饭不该被说成较晚用餐")
    func lunchIsNotLate() {
        #expect(!MealTimingInsight.isLateMeal(
            mealTime: date(13, 12, 9),
            usualBedtime: date(13, 23),
            calendar: calendar
        ))
    }

    @Test("睡前三小时内的一餐才算晚")
    func mealNearBedtimeIsLate() {
        #expect(MealTimingInsight.isLateMeal(
            mealTime: date(13, 21, 30),
            usualBedtime: date(13, 23),
            calendar: calendar
        ))
    }

    @Test("判据跟着本人的入睡时刻走，不是一个固定钟点")
    func thresholdFollowsPersonalBedtime() {
        // 同一顿 22:00 的饭：十一点睡的人算晚，凌晨两点睡的人不算。
        #expect(MealTimingInsight.isLateMeal(
            mealTime: date(13, 22),
            usualBedtime: date(13, 23),
            calendar: calendar
        ))
        #expect(!MealTimingInsight.isLateMeal(
            mealTime: date(13, 22),
            usualBedtime: date(13, 2),
            calendar: calendar
        ))
    }

    @Test("凌晨入睡的人，午饭不会被算成睡前一小时吃的")
    func afterMidnightBedtimeDoesNotSwallowEveryMeal() {
        #expect(!MealTimingInsight.isLateMeal(
            mealTime: date(13, 12),
            usualBedtime: date(13, 1),
            calendar: calendar
        ))
        // 但同一个人的夜宵仍然算晚。
        #expect(MealTimingInsight.isLateMeal(
            mealTime: date(13, 23, 30),
            usualBedtime: date(13, 1),
            calendar: calendar
        ))
    }

    @Test("没有睡眠记录时退回保守阈值")
    func fallsBackToAConservativeHour() {
        #expect(!MealTimingInsight.isLateMeal(
            mealTime: date(13, 20, 59),
            usualBedtime: nil,
            calendar: calendar
        ))
        #expect(MealTimingInsight.isLateMeal(
            mealTime: date(13, 21),
            usualBedtime: nil,
            calendar: calendar
        ))
    }
}

@Suite("晚餐时机的本人证据")
struct MealTimingEvidenceTests {
    private let calendar = Calendar(identifier: .gregorian)

    private func day(_ d: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 8, day: d, hour: hour))!
    }

    private func record(day d: Int, nightlyLow: Int?) -> DailyHealthRecord {
        DailyHealthRecord(
            date: day(d),
            sleepMinutes: nil,
            hrvMilliseconds: nil,
            hrvMethod: nil,
            restingHeartRate: nil,
            nightlyLowHeartRate: nightlyLow,
            steps: nil,
            recoveryScore: nil,
            sources: []
        )
    }

    private func meal(day d: Int, hour: Int) -> MealRecord {
        MealRecord(
            timestamp: day(d, hour: hour),
            title: "餐",
            calories: 500,
            proteinGrams: 0,
            carbohydrateGrams: 0,
            fatGrams: 0
        )
    }

    @Test("晚吃的夜晚心率更高时给出两组中位数")
    func reportsMediansWhenLateIsWorse() throws {
        // 晚吃三晚（21点后）→ 次日记录 62/61/63；早吃三晚 → 55/56/54。
        let meals = (1...3).map { meal(day: $0, hour: 22) }
            + (11...13).map { meal(day: $0, hour: 18) }
        let history = [
            record(day: 2, nightlyLow: 62), record(day: 3, nightlyLow: 61),
            record(day: 4, nightlyLow: 63),
            record(day: 12, nightlyLow: 55), record(day: 13, nightlyLow: 56),
            record(day: 14, nightlyLow: 54),
        ]
        let comparison = try #require(
            MealTimingEvidence.compare(meals: meals, history: history, calendar: calendar)
        )
        #expect(comparison.lateNights == 3)
        #expect(comparison.earlierNights == 3)
        #expect(comparison.lateMedianNightlyLow == 62)
        #expect(comparison.earlierMedianNightlyLow == 55)
    }

    @Test("没记录晚餐的夜晚不算早吃——没打卡不等于没吃")
    func unloggedNightsAreExcluded() {
        // 只有晚吃的记录；其余夜晚没有任何用餐记录，不该被算进"早吃"桶。
        let meals = (1...3).map { meal(day: $0, hour: 22) }
        let history = (2...14).map { record(day: $0, nightlyLow: 60) }
        #expect(MealTimingEvidence.compare(meals: meals, history: history, calendar: calendar) == nil)
    }

    @Test("差距小于阈值或反向时不下结论")
    func smallOrReversedDeltaStaysQuiet() {
        let meals = (1...3).map { meal(day: $0, hour: 22) }
            + (11...13).map { meal(day: $0, hour: 18) }
        // 差 1 次/分：噪声范围内。
        let flat = [
            record(day: 2, nightlyLow: 57), record(day: 3, nightlyLow: 57),
            record(day: 4, nightlyLow: 57),
            record(day: 12, nightlyLow: 56), record(day: 13, nightlyLow: 56),
            record(day: 14, nightlyLow: 56),
        ]
        #expect(MealTimingEvidence.compare(meals: meals, history: flat, calendar: calendar) == nil)
        // 晚吃反而更低：更可能是混杂因素，不能当"晚吃有益"讲。
        let reversed = [
            record(day: 2, nightlyLow: 52), record(day: 3, nightlyLow: 52),
            record(day: 4, nightlyLow: 52),
            record(day: 12, nightlyLow: 58), record(day: 13, nightlyLow: 58),
            record(day: 14, nightlyLow: 58),
        ]
        #expect(MealTimingEvidence.compare(meals: meals, history: reversed, calendar: calendar) == nil)
    }
}
