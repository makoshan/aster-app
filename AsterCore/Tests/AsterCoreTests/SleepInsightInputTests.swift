import Foundation
import Testing

@testable import AsterCore

@Suite("发给模型的睡眠数据")
struct SleepInsightInputTests {
    @Test("没测到分期时，分期与卧床时长一并缺席，不补 0")
    func missingStagingStaysMissing() {
        let today = AgentInsightInput.Today(sleepMinutes: 430)
        #expect(today.deepSleepMinutes == nil)
        #expect(today.remSleepMinutes == nil)
        #expect(today.awakeMinutes == nil)
        #expect(today.timeInBedMinutes == nil)
    }

    @Test("没有睡眠总时长时，分期和作息时刻整体作废")
    func partialSleepIsDroppedWholesale() {
        let today = AgentInsightInput.Today(
            sleepMinutes: nil,
            deepSleepMinutes: 90,
            remSleepMinutes: 80,
            sleepScore: 77,
            bedtimeLocal: "23:40"
        )
        #expect(today.deepSleepMinutes == nil)
        #expect(today.remSleepMinutes == nil)
        #expect(today.sleepScore == nil)
        #expect(today.bedtimeLocal == nil)
    }

    @Test("分期变了就算总时长没变，摘要也要变")
    func stagingChangeInvalidatesTheDigest() {
        func input(deep: Int) -> AgentInsightInput {
            AgentInsightInput(
                generatedAt: Date(timeIntervalSince1970: 1_754_000_000),
                localHour: 8,
                dataOrigin: "appleHealth",
                today: .init(
                    sleepMinutes: 430,
                    deepSleepMinutes: deep,
                    remSleepMinutes: 80
                ),
                baseline: nil
            )
        }
        // 同样睡了 7 小时余，深睡 40 分钟和 100 分钟该说的话完全不同。
        #expect(input(deep: 40).dataDigest != input(deep: 100).dataDigest)
    }

    @Test("分期基线只平均真的测到分期的那些天")
    func baselineSkipsNightsWithoutStaging() {
        let calendar = Calendar(identifier: .gregorian)
        let day = { (offset: Int) in
            calendar.date(
                from: DateComponents(year: 2026, month: 8, day: 1 + offset)
            )!
        }
        var state = AsterState(
            recovery: RecoverySnapshot(
                score: 0,
                status: "数据不足",
                deltaFromYesterday: 0
            ),
            metrics: [],
            currentMeal: MealDraft(title: "待记录餐食", items: []),
            timeline: []
        )
        state.mergeHealthHistory((0 ..< 4).map { index in
            var record = DailyHealthRecord(date: day(index), sources: ["test"])
            record.sleepMinutes = 420
            // 只有一半的夜晚有分期数据。
            record.deepSleepMinutes = index.isMultiple(of: 2) ? 90 : nil
            return record
        })

        let baseline = AgentInsightInput.make(
            from: state,
            at: day(9),
            calendar: calendar
        ).baseline

        // 把没分期的两天当 0 会得到 45，那会让每个测到分期的夜晚
        // 都显得「深睡超常」。
        #expect(baseline?.deepSleepMinutes == 90)
    }

    @Test("作息时刻只发时分，不带日期")
    func scheduleCarriesClockTimeOnly() {
        let today = AgentInsightInput.Today(
            sleepMinutes: 430,
            bedtimeLocal: "23:40",
            wakeTimeLocal: "07:05"
        )
        let encoded = String(
            decoding: try! JSONEncoder().encode(today),
            as: UTF8.self
        )
        #expect(encoded.contains("23:40"))
        #expect(!encoded.contains("2026"))
    }
}
