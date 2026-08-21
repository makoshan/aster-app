import Foundation
import Testing
@testable import AsterCore

@Suite("Mood and load overlap")
struct MoodLoadOverlapTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }()

    private let today: Date

    init() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        today = calendar.date(
            from: DateComponents(year: 2026, month: 8, day: 6, hour: 21)
        ) ?? Date()
    }

    private func day(_ offset: Int, hour: Int = 12) -> Date {
        let base = calendar.date(byAdding: .day, value: -offset, to: today) ?? today
        return calendar.date(
            bySettingHour: hour,
            minute: 0,
            second: 0,
            of: base
        ) ?? base
    }

    /// 稳定的基线，外加指定日子上的 HRV 塌陷。塌陷幅度远超 15% 和 2 个 MAD，
    /// 所以 `DailyLoadEstimator` 一定判 elevated。
    private func history(elevatedOffsets: Set<Int>, days: Int = 40) -> [DailyHealthRecord] {
        (0..<days).reversed().map { offset in
            let collapsed = elevatedOffsets.contains(offset)
            return DailyHealthRecord(
                date: calendar.startOfDay(for: day(offset)),
                sleepMinutes: 420,
                hrvMilliseconds: collapsed ? 22 : 50 + (offset % 3),
                hrvMethod: .sdnn,
                restingHeartRate: 56,
                steps: 6_000
            )
        }
    }

    private func mood(_ offset: Int, _ valence: MoodValence) -> MoodCheckIn {
        MoodCheckIn(recordedAt: day(offset, hour: 20), valence: valence)
    }

    @Test("nothing is claimed before enough paired days exist")
    func staysQuietBelowTheThreshold() {
        let overlap = MoodLoadOverlapEstimator.assess(
            checkIns: (0..<4).map { mood($0, .unpleasant) },
            history: history(elevatedOffsets: [0, 1, 2, 3]),
            calendar: calendar,
            today: today
        )
        #expect(overlap.pairedDayCount == 4)
        #expect(!overlap.isReady)
        #expect(overlap.remainingDays == 3)
        #expect(overlap.title == "还在攒对照数据")
        #expect(overlap.detail.contains("4/7 天"))
    }

    @Test("a day with no check-in and a day with no reading are both skipped")
    func onlyDaysWithBothSidesCount() {
        // 心情记了 10 天，但读数只覆盖最近 5 天。
        let overlap = MoodLoadOverlapEstimator.assess(
            checkIns: (0..<10).map { mood($0, .neutral) },
            history: history(elevatedOffsets: [], days: 5),
            calendar: calendar,
            today: today
        )
        // 5 天读数里最前面 3 天要拿去当基线，判得出的只剩后面 2 天。
        #expect(overlap.pairedDayCount == 2)
        #expect(!overlap.isReady)
    }

    @Test("agreement is reported as raw counts, never as a coefficient")
    func reportsAgreementWithCounts() {
        // 8 天全部有心情与读数：4 天烦躁且负荷偏高，1 天烦躁但负荷正常，
        // 其余 3 天心情尚可、负荷正常。
        let checkIns =
            (0..<4).map { mood($0, .veryUnpleasant) }
            + [mood(4, .unpleasant)]
            + (5..<8).map { mood($0, .pleasant) }
        let overlap = MoodLoadOverlapEstimator.assess(
            checkIns: checkIns,
            history: history(elevatedOffsets: [0, 1, 2, 3]),
            calendar: calendar,
            today: today
        )
        #expect(overlap.pairedDayCount == 8)
        #expect(overlap.unpleasantDayCount == 5)
        #expect(overlap.unpleasantDaysWithElevatedLoad == 4)
        #expect(overlap.otherDayCount == 3)
        #expect(overlap.otherDaysWithElevatedLoad == 0)
        #expect(overlap.isReady)
        #expect(overlap.title == "你难受的日子，手表多半也看得出来")
        #expect(overlap.detail.contains("偏烦躁的 5 天"))
        #expect(overlap.detail.contains("4 天身体负荷也偏高"))
        #expect(overlap.caveat.contains("不等于因果"))
    }

    @Test("a low agreement is framed as information, not as a failure")
    func lowAgreementIsNotBadNews() {
        let checkIns =
            (0..<5).map { mood($0, .veryUnpleasant) }
            + (5..<9).map { mood($0, .neutral) }
        // 偏高的日子落在心情尚可那几天：手表确实报过，只是没和烦躁撞上。
        let overlap = MoodLoadOverlapEstimator.assess(
            checkIns: checkIns,
            history: history(elevatedOffsets: [6, 7]),
            calendar: calendar,
            today: today
        )
        #expect(overlap.unpleasantDayCount == 5)
        #expect(overlap.unpleasantDaysWithElevatedLoad == 0)
        #expect(overlap.otherDaysWithElevatedLoad == 2)
        #expect(overlap.title == "你难受的日子，手表基本看不出来")
        #expect(overlap.caveat.contains("不算坏消息"))
    }

    @Test("with no elevated day at all there is nothing to compare against")
    func noElevatedDayMeansNoComparison() {
        let overlap = MoodLoadOverlapEstimator.assess(
            checkIns: (0..<5).map { mood($0, .veryUnpleasant) }
                + (5..<9).map { mood($0, .neutral) },
            history: history(elevatedOffsets: []),
            calendar: calendar,
            today: today
        )
        // 0/5 和「比过了，对不上」是两回事。客观侧一次都没报过的时候
        // 说「手表看不出来」，等于把没发生的比较说成有结论。
        #expect(overlap.isReady)
        #expect(overlap.elevatedDayCount == 0)
        #expect(overlap.hasNothingToCompare)
        #expect(overlap.title == "这段时间手表没判过负荷偏高")
        #expect(overlap.detail.contains("没有偏高日可比"))
        #expect(overlap.caveat.contains("等出现负荷偏高的日子"))
        #expect(!overlap.caveat.contains("不算坏消息"))
    }

    @Test("a day with no unpleasant mood does not divide by zero")
    func noUnpleasantDaysHasNoRate() {
        let overlap = MoodLoadOverlapEstimator.assess(
            checkIns: (0..<9).map { mood($0, .pleasant) },
            history: history(elevatedOffsets: [1]),
            calendar: calendar,
            today: today
        )
        // 分母为零不能当成 0%，那会读成「手表一次都没看出来」。
        #expect(overlap.agreementRate == nil)
        #expect(overlap.title == "近一个月你没记过难受的日子")
        #expect(overlap.detail.contains("1 天身体负荷偏高"))
    }

    @Test("a mixed day averages its check-ins before being classified")
    func mixedDaysAverageBeforeClassifying() {
        // 一条「有点烦」加一条「平和」平均 -0.5，正好压在阈值上算难受；
        // 再补一条「还不错」就把这天拉回平均值以上。
        var checkIns: [MoodCheckIn] = [
            MoodCheckIn(recordedAt: day(0, hour: 9), valence: .unpleasant),
            MoodCheckIn(recordedAt: day(0, hour: 15), valence: .neutral),
        ]
        checkIns += (1..<8).map { mood($0, .pleasant) }
        let borderline = MoodLoadOverlapEstimator.assess(
            checkIns: checkIns,
            history: history(elevatedOffsets: []),
            calendar: calendar,
            today: today
        )
        #expect(borderline.unpleasantDayCount == 1)

        checkIns.append(
            MoodCheckIn(recordedAt: day(0, hour: 21), valence: .pleasant)
        )
        let recovered = MoodLoadOverlapEstimator.assess(
            checkIns: checkIns,
            history: history(elevatedOffsets: []),
            calendar: calendar,
            today: today
        )
        #expect(recovered.unpleasantDayCount == 0)
    }

    @Test("each day is judged against the baseline it had at the time")
    func baselineDoesNotLeakBackwardsFromTheFuture() {
        // 最近 3 天 HRV 全塌。若拿整段历史当基线，塌陷会被算进中位数，
        // 早前那些正常日子反而可能被判偏高。
        let overlap = MoodLoadOverlapEstimator.assess(
            checkIns: (0..<10).map { mood($0, .neutral) },
            history: history(elevatedOffsets: [0, 1, 2]),
            calendar: calendar,
            today: today
        )
        #expect(overlap.pairedDayCount == 10)
        #expect(overlap.otherDaysWithElevatedLoad == 3)
    }

    @Test("no check-ins or no readings yields an empty overlap")
    func emptyInputsAreEmpty() {
        #expect(
            MoodLoadOverlapEstimator.assess(
                checkIns: [],
                history: history(elevatedOffsets: []),
                calendar: calendar,
                today: today
            ) == .empty
        )
        #expect(
            MoodLoadOverlapEstimator.assess(
                checkIns: [mood(0, .neutral)],
                history: [],
                calendar: calendar,
                today: today
            ) == .empty
        )
    }
}

@Suite("Mood follow-up after a stress reminder")
struct MoodFollowUpTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }()

    private func date(hour: Int, minute: Int = 0) -> Date {
        calendar.date(
            from: DateComponents(
                year: 2026,
                month: 8,
                day: 6,
                hour: hour,
                minute: minute
            )
        ) ?? Date()
    }

    private func inbox(
        kind: WellnessReminderKind = .stress,
        at deliveredAt: Date
    ) -> ReminderInbox {
        ReminderInbox(entries: [
            DeliveredReminder(
                requestIdentifier: "test",
                kind: kind,
                title: "今天的压力与恢复值得留意",
                body: "HRV 低于基线。",
                deliveredAt: deliveredAt
            ),
        ])
    }

    @Test("a fresh stress reminder with no answer asks for one")
    func freshReminderAsksForAnAnswer() {
        let digest = MoodCheckInDigest.make(
            from: [],
            reminders: inbox(at: date(hour: 15, minute: 40)),
            day: date(hour: 16),
            calendar: calendar
        )
        #expect(digest.followUp?.timeLabel == "15:40")
        #expect(digest.followUp?.title == "15:40 提醒过你一次")
    }

    @Test("a check-in made after the reminder closes the question")
    func answeringClosesTheFollowUp() {
        let digest = MoodCheckInDigest.make(
            from: [
                MoodCheckIn(
                    recordedAt: date(hour: 15, minute: 45),
                    valence: .unpleasant
                ),
            ],
            reminders: inbox(at: date(hour: 15, minute: 40)),
            day: date(hour: 16),
            calendar: calendar
        )
        #expect(digest.followUp == nil)
    }

    @Test("a check-in made before the reminder does not count as an answer")
    func earlierCheckInIsNotAnAnswer() {
        // 早上记过一条，不代表下午那次提醒有了答案。
        let digest = MoodCheckInDigest.make(
            from: [
                MoodCheckIn(recordedAt: date(hour: 9), valence: .pleasant),
            ],
            reminders: inbox(at: date(hour: 15, minute: 40)),
            day: date(hour: 16),
            calendar: calendar
        )
        #expect(digest.followUp != nil)
        #expect(digest.hasCheckInToday)
    }

    @Test("the question expires instead of testing the user's memory")
    func staleRemindersAreNotAskedAbout() {
        let digest = MoodCheckInDigest.make(
            from: [],
            reminders: inbox(at: date(hour: 9)),
            day: date(hour: 16),
            calendar: calendar
        )
        #expect(digest.followUp == nil)
    }

    @Test("only stress reminders trigger the follow-up")
    func otherReminderKindsAreIgnored() {
        for kind in [
            WellnessReminderKind.hydration,
            .sedentary,
            .dailyBriefing,
        ] {
            let digest = MoodCheckInDigest.make(
                from: [],
                reminders: inbox(kind: kind, at: date(hour: 15, minute: 40)),
                day: date(hour: 16),
                calendar: calendar
            )
            #expect(digest.followUp == nil)
        }
    }
}
