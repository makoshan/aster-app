import Foundation
import Testing
@testable import AsterCore

@Suite("Wellness focus profiles")
struct WellnessProfileTests {
    @Test("the product offers four concrete user groups")
    func offersFourUserGroups() {
        #expect(WellnessProfile.allCases.map(\.title) == [
            "办公久坐",
            "健身减脂",
            "增肌训练",
            "运动达人",
        ])
        #expect(WellnessProfile.allCases.allSatisfy { !$0.detail.isEmpty })
        #expect(WellnessProfile.allCases.allSatisfy { !$0.homeFocusTitle.isEmpty })
    }

    @Test("profiles recommend reminders without requiring manual tracking")
    func profileReminderRecommendations() {
        #expect(WellnessProfile.office.recommendedReminders == [.stress, .hydration, .sedentary])
        #expect(WellnessProfile.fatLoss.recommendedReminders.contains(.hydration))
        #expect(WellnessProfile.muscleGain.recommendedReminders.contains(.stress))
        #expect(WellnessProfile.athlete.recommendedReminders == [.stress])
    }

    @Test("stress notifications only fire once per elevated day")
    func elevatedStressReminderIsDeduplicated() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_801_526_400 + 12 * 60 * 60)
        let elevated = DailyLoadAssessment(
            level: .elevated,
            detail: "HRV 低于近 7 天均值。",
            baselineDayCount: 7
        )

        #expect(AdaptiveStressReminderPolicy.shouldNotify(
            assessment: elevated,
            isEnabled: true,
            lastNotifiedAt: nil,
            now: now,
            calendar: calendar
        ))
        #expect(!AdaptiveStressReminderPolicy.shouldNotify(
            assessment: elevated,
            isEnabled: true,
            lastNotifiedAt: now.addingTimeInterval(-60 * 60),
            now: now,
            calendar: calendar
        ))
        #expect(!AdaptiveStressReminderPolicy.shouldNotify(
            assessment: DailyLoadAssessment(
                level: .normal,
                detail: "接近个人基线。",
                baselineDayCount: 7
            ),
            isEnabled: true,
            lastNotifiedAt: nil,
            now: now,
            calendar: calendar
        ))
    }

    @Test("stress reminders are adaptive instead of fixed-time prompts")
    func stressReminderHasNoFixedSlots() {
        #expect(WellnessReminderPlan.slots(for: .stress).isEmpty)
    }

    @Test("fresh sedentary HRV and heart-rate deviations trigger a body-load reminder")
    func acuteBodyLoadTriggersReminder() {
        let context = acuteStressContext()

        let assessment = AcuteStressReminderPolicy.assess(
            signal: context.elevatedSignal,
            history: context.baseline,
            isEnabled: true,
            deliveredAt: [],
            breachedAt: [context.now.addingTimeInterval(-15 * 60)],
            now: context.now,
            calendar: context.calendar
        )

        #expect(assessment.reason == .elevatedBodyLoad)
        #expect(assessment.shouldNotify)
        #expect(assessment.title == "身体负荷正在升高")
        #expect(assessment.body.contains("不一定代表心理压力"))
        #expect(assessment.breachObservedAt == context.elevatedSignal.hrvObservedAt)
    }

    @Test("a single deviating sample only arms the reminder, it does not fire it")
    func acuteReminderNeedsTwoConsecutiveBreaches() {
        let context = acuteStressContext()

        let first = AcuteStressReminderPolicy.assess(
            signal: context.elevatedSignal,
            history: context.baseline,
            isEnabled: true,
            deliveredAt: [],
            breachedAt: [],
            now: context.now,
            calendar: context.calendar
        )

        #expect(first.reason == .awaitingConfirmation)
        #expect(!first.shouldNotify)
        #expect(first.breachObservedAt == context.elevatedSignal.hrvObservedAt)
    }

    @Test("a repeated callback for the same sample cannot confirm itself")
    func acuteReminderIgnoresDuplicateCallbacksForOneSample() {
        let context = acuteStressContext()
        guard let observedAt = context.elevatedSignal.hrvObservedAt else {
            Issue.record("fixture must carry an observation time")
            return
        }

        let assessment = AcuteStressReminderPolicy.assess(
            signal: context.elevatedSignal,
            history: context.baseline,
            isEnabled: true,
            deliveredAt: [],
            breachedAt: [observedAt],
            now: context.now,
            calendar: context.calendar
        )

        #expect(assessment.reason == .awaitingConfirmation)
        #expect(!assessment.shouldNotify)
    }

    @Test("a stale prior breach no longer counts as consecutive")
    func acuteReminderExpiresOldBreaches() {
        let context = acuteStressContext()

        let assessment = AcuteStressReminderPolicy.assess(
            signal: context.elevatedSignal,
            history: context.baseline,
            isEnabled: true,
            deliveredAt: [],
            breachedAt: [context.now.addingTimeInterval(-90 * 60)],
            now: context.now,
            calendar: context.calendar
        )

        #expect(assessment.reason == .awaitingConfirmation)
        #expect(!assessment.shouldNotify)
    }

    @Test("the same percentage drop is suppressed for a volatile personal baseline")
    func acuteReminderRespectsPersonalVariability() {
        let context = acuteStressContext()
        // 同样是 HRV −20%、心率 +17%，但这个人日常本来就在大幅摆动。
        let swings = [(40, 48), (82, 72), (45, 50), (78, 70), (44, 52), (80, 74), (60, 60)]
        let volatileBaseline = swings.enumerated().map { offset, values in
            DailyHealthRecord(
                date: context.calendar.date(
                    byAdding: .day,
                    value: -(offset + 1),
                    to: context.now
                )!,
                hrvMilliseconds: values.0,
                hrvMethod: .sdnn,
                restingHeartRate: values.1,
                sources: ["Apple Health"]
            )
        }

        let assessment = AcuteStressReminderPolicy.assess(
            signal: context.elevatedSignal,
            history: volatileBaseline,
            isEnabled: true,
            deliveredAt: [],
            breachedAt: [context.now.addingTimeInterval(-15 * 60)],
            now: context.now,
            calendar: context.calendar
        )

        #expect(assessment.reason == .withinBaseline)
        #expect(!assessment.shouldNotify)
    }

    @Test("active heart-rate samples suppress acute body-load reminders")
    func activeMotionSuppressesAcuteReminder() {
        let context = acuteStressContext()
        let activeSignal = AcuteStressSignal(
            hrvMilliseconds: context.elevatedSignal.hrvMilliseconds,
            hrvMethod: .sdnn,
            hrvObservedAt: context.elevatedSignal.hrvObservedAt,
            heartRateBPM: context.elevatedSignal.heartRateBPM,
            heartRateObservedAt: context.elevatedSignal.heartRateObservedAt,
            motionContext: .active,
            latestWorkoutEndedAt: nil,
            sedentaryHeartRateBaseline: context.elevatedSignal
                .sedentaryHeartRateBaseline
        )

        let assessment = AcuteStressReminderPolicy.assess(
            signal: activeSignal,
            history: context.baseline,
            isEnabled: true,
            deliveredAt: [],
            now: context.now,
            calendar: context.calendar
        )

        #expect(assessment.reason == .active)
        #expect(!assessment.shouldNotify)
    }

    @Test("the hour after a workout suppresses acute body-load reminders")
    func recentWorkoutSuppressesAcuteReminder() {
        let context = acuteStressContext()
        let recoverySignal = AcuteStressSignal(
            hrvMilliseconds: context.elevatedSignal.hrvMilliseconds,
            hrvMethod: .sdnn,
            hrvObservedAt: context.elevatedSignal.hrvObservedAt,
            heartRateBPM: context.elevatedSignal.heartRateBPM,
            heartRateObservedAt: context.elevatedSignal.heartRateObservedAt,
            motionContext: .sedentary,
            latestWorkoutEndedAt: context.now.addingTimeInterval(-45 * 60),
            sedentaryHeartRateBaseline: context.elevatedSignal
                .sedentaryHeartRateBaseline
        )

        let assessment = AcuteStressReminderPolicy.assess(
            signal: recoverySignal,
            history: context.baseline,
            isEnabled: true,
            deliveredAt: [],
            now: context.now,
            calendar: context.calendar
        )

        #expect(assessment.reason == .recentWorkout)
        #expect(!assessment.shouldNotify)
    }

    @Test("acute body-load reminders have a three-hour cooldown")
    func acuteReminderCooldown() {
        let context = acuteStressContext()

        let assessment = AcuteStressReminderPolicy.assess(
            signal: context.elevatedSignal,
            history: context.baseline,
            isEnabled: true,
            deliveredAt: [context.now.addingTimeInterval(-2 * 60 * 60)],
            now: context.now,
            calendar: context.calendar
        )

        #expect(assessment.reason == .cooldown)
        #expect(!assessment.shouldNotify)
    }

    @Test("acute body-load reminders stop after two deliveries in one day")
    func acuteReminderDailyLimit() {
        let context = acuteStressContext()

        let assessment = AcuteStressReminderPolicy.assess(
            signal: context.elevatedSignal,
            history: context.baseline,
            isEnabled: true,
            deliveredAt: [
                context.now.addingTimeInterval(-11 * 60 * 60),
                context.now.addingTimeInterval(-5 * 60 * 60),
            ],
            now: context.now,
            calendar: context.calendar
        )

        #expect(assessment.reason == .dailyLimit)
        #expect(!assessment.shouldNotify)
    }

    @Test("stale wearable samples never trigger acute reminders")
    func staleSamplesSuppressAcuteReminder() {
        let context = acuteStressContext()
        let staleSignal = AcuteStressSignal(
            hrvMilliseconds: context.elevatedSignal.hrvMilliseconds,
            hrvMethod: .sdnn,
            hrvObservedAt: context.now.addingTimeInterval(-31 * 60),
            heartRateBPM: context.elevatedSignal.heartRateBPM,
            heartRateObservedAt: context.now.addingTimeInterval(-11 * 60),
            motionContext: .sedentary,
            latestWorkoutEndedAt: nil,
            sedentaryHeartRateBaseline: context.elevatedSignal
                .sedentaryHeartRateBaseline
        )

        let assessment = AcuteStressReminderPolicy.assess(
            signal: staleSignal,
            history: context.baseline,
            isEnabled: true,
            deliveredAt: [],
            now: context.now,
            calendar: context.calendar
        )

        #expect(assessment.reason == .missingOrStaleSignal)
        #expect(!assessment.shouldNotify)
    }

    @Test("acute reminders require seven days of personal baseline")
    func acuteReminderRequiresBaseline() {
        let context = acuteStressContext()

        let assessment = AcuteStressReminderPolicy.assess(
            signal: context.elevatedSignal,
            history: Array(context.baseline.suffix(6)),
            isEnabled: true,
            deliveredAt: [],
            now: context.now,
            calendar: context.calendar
        )

        #expect(assessment.reason == .insufficientBaseline)
        #expect(!assessment.shouldNotify)
    }

    @Test("normal personal signals do not trigger acute reminders")
    func normalSignalsSuppressAcuteReminder() {
        let context = acuteStressContext()
        let normalSignal = AcuteStressSignal(
            hrvMilliseconds: 58,
            hrvMethod: .sdnn,
            hrvObservedAt: context.now.addingTimeInterval(-5 * 60),
            heartRateBPM: 63,
            heartRateObservedAt: context.now.addingTimeInterval(-2 * 60),
            motionContext: .sedentary,
            latestWorkoutEndedAt: nil,
            sedentaryHeartRateBaseline: context.elevatedSignal
                .sedentaryHeartRateBaseline
        )

        let assessment = AcuteStressReminderPolicy.assess(
            signal: normalSignal,
            history: context.baseline,
            isEnabled: true,
            deliveredAt: [],
            now: context.now,
            calendar: context.calendar
        )

        #expect(assessment.reason == .withinBaseline)
        #expect(!assessment.shouldNotify)
    }

    @Test("sitting still is compared with sitting still, not with resting heart rate")
    func acuteReminderComparesLikeWithLike() {
        let context = acuteStressContext()
        // 69 bpm 比每日静息心率 60 高 15%，但对这个人晚上八点安静坐着
        // 来说完全正常。HRV 那一路照样越界，心率这一路必须拦住它。
        let sittingSignal = AcuteStressSignal(
            hrvMilliseconds: context.elevatedSignal.hrvMilliseconds,
            hrvMethod: .sdnn,
            hrvObservedAt: context.elevatedSignal.hrvObservedAt,
            heartRateBPM: 69,
            heartRateObservedAt: context.elevatedSignal.heartRateObservedAt,
            motionContext: .sedentary,
            latestWorkoutEndedAt: nil,
            sedentaryHeartRateBaseline: context.elevatedSignal
                .sedentaryHeartRateBaseline
        )

        let assessment = AcuteStressReminderPolicy.assess(
            signal: sittingSignal,
            history: context.baseline,
            isEnabled: true,
            deliveredAt: [],
            breachedAt: [context.now.addingTimeInterval(-15 * 60)],
            now: context.now,
            calendar: context.calendar
        )

        #expect(assessment.reason == .withinBaseline)
        #expect(!assessment.shouldNotify)
    }

    @Test("a heart-rate baseline from too few days cannot arm the reminder")
    func acuteReminderRequiresSedentaryHeartRateBaseline() {
        let context = acuteStressContext()
        let thinSignal = AcuteStressSignal(
            hrvMilliseconds: context.elevatedSignal.hrvMilliseconds,
            hrvMethod: .sdnn,
            hrvObservedAt: context.elevatedSignal.hrvObservedAt,
            heartRateBPM: context.elevatedSignal.heartRateBPM,
            heartRateObservedAt: context.elevatedSignal.heartRateObservedAt,
            motionContext: .sedentary,
            latestWorkoutEndedAt: nil,
            sedentaryHeartRateBaseline: sedentaryHeartRateBaseline(
                days: 3,
                now: context.now,
                calendar: context.calendar
            )
        )

        let assessment = AcuteStressReminderPolicy.assess(
            signal: thinSignal,
            history: context.baseline,
            isEnabled: true,
            deliveredAt: [],
            breachedAt: [context.now.addingTimeInterval(-15 * 60)],
            now: context.now,
            calendar: context.calendar
        )

        #expect(assessment.reason == .insufficientBaseline)
        #expect(!assessment.shouldNotify)
    }

    @Test("today's own readings never feed the heart-rate baseline")
    func acuteReminderExcludesTodayFromHeartRateBaseline() {
        let context = acuteStressContext()
        // 今天已经升高的读数如果混进基线，持续升高反而判不出来。
        let pollutedSignal = AcuteStressSignal(
            hrvMilliseconds: context.elevatedSignal.hrvMilliseconds,
            hrvMethod: .sdnn,
            hrvObservedAt: context.elevatedSignal.hrvObservedAt,
            heartRateBPM: context.elevatedSignal.heartRateBPM,
            heartRateObservedAt: context.elevatedSignal.heartRateObservedAt,
            motionContext: .sedentary,
            latestWorkoutEndedAt: nil,
            sedentaryHeartRateBaseline: context.elevatedSignal
                .sedentaryHeartRateBaseline
                + (1...30).map { minute in
                    HeartRateSample(
                        beatsPerMinute: 78,
                        observedAt: context.now
                            .addingTimeInterval(-Double(minute) * 60)
                    )
                }
        )

        let assessment = AcuteStressReminderPolicy.assess(
            signal: pollutedSignal,
            history: context.baseline,
            isEnabled: true,
            deliveredAt: [],
            breachedAt: [context.now.addingTimeInterval(-15 * 60)],
            now: context.now,
            calendar: context.calendar
        )

        #expect(assessment.reason == .elevatedBodyLoad)
        #expect(assessment.body.contains("静止时心率较同时段基线高"))
    }

    private func acuteStressContext() -> (
        now: Date,
        calendar: Calendar,
        baseline: [DailyHealthRecord],
        elevatedSignal: AcuteStressSignal
    ) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(
            from: DateComponents(
                year: 2027,
                month: 2,
                day: 2,
                hour: 20
            )
        )!
        let baseline = (1...7).map { offset in
            DailyHealthRecord(
                date: calendar.date(byAdding: .day, value: -offset, to: now)!,
                hrvMilliseconds: 60,
                hrvMethod: .sdnn,
                restingHeartRate: 60,
                sources: ["Apple Health"]
            )
        }
        let signal = AcuteStressSignal(
            hrvMilliseconds: 48,
            hrvMethod: .sdnn,
            hrvObservedAt: now.addingTimeInterval(-5 * 60),
            heartRateBPM: 78,
            heartRateObservedAt: now.addingTimeInterval(-2 * 60),
            motionContext: .sedentary,
            latestWorkoutEndedAt: nil,
            sedentaryHeartRateBaseline: sedentaryHeartRateBaseline(
                days: 7,
                now: now,
                calendar: calendar
            )
        )
        return (now, calendar, baseline, signal)
    }

    /// 每天三条同时段静止心率。静息心率 60 的人安静坐着通常落在 67–69，
    /// 这个差距正是旧实现拿每日静息心率当参照时被误算成「心率升高」的部分。
    private func sedentaryHeartRateBaseline(
        days: Int,
        now: Date,
        calendar: Calendar
    ) -> [HeartRateSample] {
        guard days >= 1 else { return [] }
        let withinDay: [(TimeInterval, Double)] = [
            (-30 * 60, 67),
            (0, 68),
            (30 * 60, 69),
        ]
        return (1...days).flatMap { offset -> [HeartRateSample] in
            guard
                let anchor = calendar.date(
                    byAdding: .day,
                    value: -offset,
                    to: now
                )
            else {
                return []
            }
            return withinDay.map { shift, beatsPerMinute in
                HeartRateSample(
                    beatsPerMinute: beatsPerMinute,
                    observedAt: anchor.addingTimeInterval(shift)
                )
            }
        }
    }
}
