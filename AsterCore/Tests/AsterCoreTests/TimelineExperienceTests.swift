import Foundation
import Testing
@testable import AsterCore

@Suite("Automatic timeline experiences")
struct TimelineExperienceTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(_ day: Int, hour: Int, minute: Int = 0) -> Date {
        calendar.date(
            from: DateComponents(
                year: 2026,
                month: 8,
                day: day,
                hour: hour,
                minute: minute
            )
        )!
    }

    private func state(
        sleep: SleepDetailSnapshot = .summary(
            asleepMinutes: 0,
            source: "尚未授权",
            isLive: false
        ),
        timeline: [TimelineEvent] = [],
        workouts: [RecordedWorkout] = [],
        sedentaryPeriods: [SedentaryPeriod] = [],
        naps: [SleepNapSession] = [],
        mealRecords: [MealRecord] = []
    ) -> AsterState {
        AsterState(
            recovery: RecoverySnapshot(
                score: 0,
                status: "数据不足",
                deltaFromYesterday: 0
            ),
            metrics: [],
            sedentaryPeriods: sedentaryPeriods,
            currentMeal: MealDraft(title: "待记录餐食", items: []),
            timeline: timeline,
            healthDetails: HealthDetailsSnapshot(
                sleep: sleep,
                biologicalAge: nil,
                origin: sleep.isLive ? .live : .unavailable
            ),
            sleepNaps: naps,
            mealRecords: mealRecords,
            workouts: workouts
        )
    }

    private func sedentaryPeriod(
        id: String,
        day: Int = 2,
        fromHour: Int,
        toHour: Int,
        source: String = "Charge 6"
    ) -> SedentaryPeriod {
        let start = date(day, hour: fromHour)
        let end = date(day, hour: toHour)
        return SedentaryPeriod(
            id: id,
            startedAt: start,
            endedAt: end,
            durationMinutes: Int(end.timeIntervalSince(start) / 60),
            source: source
        )
    }

    @Test("a verified wake time becomes an automatic experience")
    func wakeTimeBecomesExperience() {
        let sleep = SleepDetailSnapshot(
            bedtime: date(1, hour: 23, minute: 15),
            wakeTime: date(2, hour: 7, minute: 5),
            stageMinutes: [.core: 270, .deep: 80, .rem: 90],
            segments: [],
            qualityScore: 82,
            source: "Apple 健康",
            isLive: true
        )

        let experiences = TimelineExperienceGenerator.make(
            state: state(sleep: sleep),
            trainingLoads: [],
            day: date(2, hour: 12),
            calendar: calendar
        )

        let wake = experiences.first { $0.title == "起床" }
        #expect(wake?.timestamp == date(2, hour: 7, minute: 5))
        #expect(wake?.subtitle.contains("7 小时 20 分钟") == true)
        #expect(wake?.source == "Apple 健康")
        #expect(wake?.isAutomatic == true)
        #expect(wake?.storedEventID == nil)
    }

    @Test("an imported workout becomes an automatic movement experience")
    func importedWorkoutBecomesExperience() {
        let load = TrainingLoadSample(
            id: "healthkit-workout-1",
            startedAt: date(2, hour: 16),
            endedAt: date(2, hour: 16, minute: 45),
            durationMinutes: 45,
            effortScore: 6,
            effortOrigin: .inferred,
            source: "Apple 健康"
        )

        let experiences = TimelineExperienceGenerator.make(
            state: state(),
            trainingLoads: [load],
            day: date(2, hour: 12),
            calendar: calendar
        )

        let workout = experiences.first { $0.kind == .movement }
        #expect(workout?.timestamp == date(2, hour: 16))
        #expect(workout?.title == "运动")
        #expect(workout?.subtitle == "持续 45 分钟")
        #expect(workout?.trailing == "强度 6/10")
        #expect(workout?.source == "Apple 健康")
        #expect(workout?.isAutomatic == true)
    }

    @Test("a saved movement is not duplicated by its workout record")
    func savedMovementPreventsDuplicate() {
        let workout = RecordedWorkout(
            id: UUID(uuidString: "183B0E96-D6BE-4A35-93B2-FD9AC0BB9B60")!,
            activity: .outdoorRun,
            startedAt: date(2, hour: 16),
            endedAt: date(2, hour: 16, minute: 30),
            activeDuration: 30 * 60,
            elapsedDuration: 30 * 60,
            distanceMeters: 4_200,
            route: [],
            heartRateSamples: [],
            averageHeartRateBPM: 142,
            maximumHeartRateBPM: 165
        )
        let saved = TimelineEvent(
            id: UUID(uuidString: "41E52485-C80A-46F6-AD3D-189888435371")!,
            timestamp: workout.endedAt,
            kind: .movement,
            title: "户外跑 30 分钟",
            subtitle: "4.20 公里",
            trailing: "142 bpm"
        )

        let experiences = TimelineExperienceGenerator.make(
            state: state(timeline: [saved], workouts: [workout]),
            trainingLoads: [.inferred(from: workout)],
            day: date(2, hour: 12),
            calendar: calendar
        )

        let movements = experiences.filter { $0.kind == .movement }
        #expect(movements.count == 1)
        #expect(movements.first?.storedEventID == saved.id)
        #expect(movements.first?.isAutomatic == false)
    }

    @Test("no evidence means no invented daily experiences")
    func missingEvidenceStaysEmpty() {
        let experiences = TimelineExperienceGenerator.make(
            state: state(),
            trainingLoads: [],
            day: date(2, hour: 12),
            calendar: calendar
        )

        #expect(experiences.isEmpty)
    }

    @Test("waking up near a workout does not hide either experience")
    func wakeAndWorkoutRemainDistinct() {
        let sleep = SleepDetailSnapshot.summary(
            asleepMinutes: 450,
            source: "Apple 健康",
            isLive: true,
            wakeTime: date(2, hour: 7)
        )
        let load = TrainingLoadSample(
            id: "morning-workout",
            startedAt: date(2, hour: 7, minute: 5),
            endedAt: date(2, hour: 7, minute: 35),
            durationMinutes: 30,
            effortScore: 4,
            effortOrigin: .inferred,
            source: "Apple 健康"
        )

        let experiences = TimelineExperienceGenerator.make(
            state: state(sleep: sleep),
            trainingLoads: [load],
            day: date(2, hour: 12),
            calendar: calendar
        )

        #expect(experiences.contains { $0.semantic == .sleep })
        #expect(experiences.contains { $0.semantic == .movement })
    }

    @Test("the isolated mock account uses a believable morning wake time")
    func mockWakeTimeIsBelievable() {
        let mockState = AsterState.mockAccount(
            for: date(2, hour: 12),
            calendar: calendar
        )
        let experiences = TimelineExperienceGenerator.make(
            state: mockState,
            trainingLoads: [],
            day: date(2, hour: 12),
            calendar: calendar
        )

        let wake = experiences.first { $0.title == "起床" }
        let components = wake.map {
            calendar.dateComponents([.hour, .minute], from: $0.timestamp)
        }
        #expect(components?.hour == 7)
        #expect(components?.minute == 5)
        #expect(wake?.source == "QA 模拟 Fitbit")
    }

    @Test("a custom source name reaches the timeline and still reads as Fitbit")
    func mockAccountHonoursCustomSourceName() {
        // 拍 App Store 截图时来源名会换成真实用户看到的「Fitbit」。
        // 两件事必须同时成立：名字确实透传到界面，以及换名后这批数据仍被
        // 判定为 Fitbit 写入——后者决定同步时间、图例这些逻辑走哪条分支。
        let mockState = AsterState.mockAccount(
            for: date(2, hour: 12),
            calendar: calendar,
            sourceName: "Fitbit"
        )
        let experiences = TimelineExperienceGenerator.make(
            state: mockState,
            trainingLoads: [],
            day: date(2, hour: 12),
            calendar: calendar
        )

        let wake = experiences.first { $0.title == "起床" }
        #expect(wake?.source == "Fitbit")
        #expect(!experiences.contains { $0.source?.contains("QA") == true })

        let origin = HealthDataOriginSnapshot.make(
            samples: [
                HealthDataOriginSample(
                    sourceName: "Fitbit",
                    bundleIdentifier: "com.fitbit.FitbitMobile",
                    metricName: "睡眠",
                    observedAt: date(2, hour: 7)
                )
            ]
        )
        #expect(origin.latestFitbitSampleAt != nil)
    }

    @Test("calendar entries for the day become automatic experiences")
    func calendarEntriesJoinTheDay() {
        let events = [
            CalendarTimelineEvent(
                id: "standup",
                title: "晨会",
                startedAt: date(2, hour: 10),
                endedAt: date(2, hour: 10, minute: 30)
            ),
            CalendarTimelineEvent(
                id: "tomorrow",
                title: "明天的会",
                startedAt: date(3, hour: 10),
                endedAt: date(3, hour: 11)
            ),
        ]

        let experiences = TimelineExperienceGenerator.make(
            state: state(),
            trainingLoads: [],
            calendarEvents: events,
            day: date(2, hour: 12),
            calendar: calendar
        )

        let meeting = experiences.first { $0.title == "晨会" }
        #expect(meeting?.semantic == .calendar)
        #expect(meeting?.subtitle == "10:00–10:30")
        #expect(meeting?.source == "日历")
        #expect(meeting?.isAutomatic == true)
        #expect(!experiences.contains { $0.title == "明天的会" })
    }

    @Test("a synced sedentary stretch becomes a stillness row")
    func sedentaryPeriodBecomesExperience() {
        let experiences = TimelineExperienceGenerator.make(
            state: state(
                sedentaryPeriods: [
                    sedentaryPeriod(id: "afternoon", fromHour: 14, toHour: 16),
                ]
            ),
            trainingLoads: [],
            day: date(2, hour: 12),
            calendar: calendar
        )

        let stillness = experiences.first { $0.semantic == .sedentary }
        #expect(stillness?.timestamp == date(2, hour: 14))
        #expect(stillness?.title == "静止时段")
        #expect(stillness?.subtitle == "14:00–16:00")
        #expect(stillness?.trailing == "2 小时")
        #expect(stillness?.source == "Charge 6")
        #expect(stillness?.isAutomatic == true)
        // 久坐不是活动：时间线的「活动」计数不能因为坐得久而变大。
        #expect(!experiences.contains { $0.semantic == .movement })
    }

    @Test("short stillness stays in the detail view instead of the timeline")
    func shortSedentaryPeriodStaysOut() {
        let experiences = TimelineExperienceGenerator.make(
            state: state(
                sedentaryPeriods: [
                    SedentaryPeriod(
                        id: "coffee",
                        startedAt: date(2, hour: 14),
                        endedAt: date(2, hour: 14, minute: 40),
                        durationMinutes: 40,
                        source: "Charge 6"
                    ),
                ]
            ),
            trainingLoads: [],
            day: date(2, hour: 12),
            calendar: calendar
        )

        #expect(experiences.isEmpty)
    }

    @Test("a workout in the same window suppresses the stillness row")
    func movementWinsOverStillness() {
        let load = TrainingLoadSample(
            id: "run",
            startedAt: date(2, hour: 14, minute: 30),
            endedAt: date(2, hour: 15),
            durationMinutes: 30,
            effortScore: 5,
            effortOrigin: .inferred,
            source: "Apple 健康"
        )

        let experiences = TimelineExperienceGenerator.make(
            state: state(
                sedentaryPeriods: [
                    sedentaryPeriod(id: "afternoon", fromHour: 14, toHour: 16),
                ]
            ),
            trainingLoads: [load],
            day: date(2, hour: 12),
            calendar: calendar
        )

        #expect(!experiences.contains { $0.semantic == .sedentary })
        #expect(experiences.contains { $0.semantic == .movement })
    }

    @Test("a nap is cut out of the stillness stretch around it")
    func napIsCutOutOfStillness() {
        let experiences = TimelineExperienceGenerator.make(
            state: state(
                sedentaryPeriods: [
                    sedentaryPeriod(id: "13-16", fromHour: 13, toHour: 16),
                ],
                naps: [
                    SleepNapSession(
                        id: "manual:1",
                        startedAt: date(2, hour: 13),
                        endedAt: date(2, hour: 14),
                        durationMinutes: 60,
                        source: "手动记录",
                        origin: .manual
                    ),
                ]
            ),
            trainingLoads: [],
            day: date(2, hour: 12),
            calendar: calendar
        )

        // 13:00–14:00 是小睡，那一小时不能再被算成静止。
        let stillness = experiences.first { $0.semantic == .sedentary }
        #expect(stillness?.timestamp == date(2, hour: 14))
        #expect(stillness?.subtitle == "14:00–16:00")
        #expect(stillness?.trailing == "2 小时")
        #expect(experiences.contains { $0.title == "小睡" })
    }

    @Test("stillness that only clips the wake moment survives")
    func stillnessAroundWakingSurvives() {
        let sleep = SleepDetailSnapshot.summary(
            asleepMinutes: 412,
            source: "Google Health / Fitbit",
            isLive: true,
            wakeTime: date(2, hour: 8, minute: 40)
        )
        let period = SedentaryPeriod(
            id: "morning",
            startedAt: date(2, hour: 8, minute: 38),
            endedAt: date(2, hour: 9, minute: 39),
            durationMinutes: 61,
            source: "FITBIT"
        )

        let experiences = TimelineExperienceGenerator.make(
            state: state(sleep: sleep, sedentaryPeriods: [period]),
            trainingLoads: [],
            day: date(2, hour: 12),
            calendar: calendar
        )

        // 只压到起床前两分钟：整段不该消失，但也不能声称 08:38 就醒着。
        let stillness = experiences.first { $0.semantic == .sedentary }
        #expect(stillness?.timestamp == date(2, hour: 8, minute: 40))
        #expect(stillness?.subtitle == "08:40–09:39")
        #expect(stillness?.trailing == "59 分钟")
    }

    @Test("stillness spanning the night is sleep, not a stillness row")
    func overnightStillnessIsDropped() {
        let sleep = SleepDetailSnapshot.summary(
            asleepMinutes: 412,
            source: "Google Health / Fitbit",
            isLive: true,
            wakeTime: date(2, hour: 8, minute: 40)
        )
        let period = SedentaryPeriod(
            id: "overnight",
            startedAt: date(2, hour: 3),
            endedAt: date(2, hour: 7),
            durationMinutes: 240,
            source: "FITBIT"
        )

        let experiences = TimelineExperienceGenerator.make(
            state: state(sleep: sleep, sedentaryPeriods: [period]),
            trainingLoads: [],
            day: date(2, hour: 12),
            calendar: calendar
        )

        #expect(!experiences.contains { $0.semantic == .sedentary })
    }

    @Test("a daytime nap gets its own row")
    func napBecomesExperience() {
        let experiences = TimelineExperienceGenerator.make(
            state: state(
                naps: [
                    SleepNapSession(
                        id: "manual:1",
                        startedAt: date(2, hour: 13),
                        endedAt: date(2, hour: 13, minute: 35),
                        durationMinutes: 35,
                        source: "手动记录",
                        origin: .manual
                    ),
                ]
            ),
            trainingLoads: [],
            day: date(2, hour: 12),
            calendar: calendar
        )

        let nap = experiences.first { $0.title == "小睡" }
        #expect(nap?.semantic == .sleep)
        #expect(nap?.timestamp == date(2, hour: 13))
        #expect(nap?.subtitle == "持续 35 分钟")
        #expect(nap?.source == "手动记录")
        // 手动记录的小睡不该挂「自动」徽章。
        #expect(nap?.isAutomatic == false)
    }

    @Test("a manually logged meeting suppresses the matching calendar entry")
    func manualMeetingWinsOverCalendarEntry() {
        let manual = TimelineEvent(
            timestamp: date(2, hour: 10, minute: 5),
            kind: .calendar,
            title: "产品评审",
            subtitle: "手动记录"
        )
        let events = [
            CalendarTimelineEvent(
                id: "review",
                title: "产品评审（日历）",
                startedAt: date(2, hour: 10),
                endedAt: date(2, hour: 11)
            ),
        ]

        let experiences = TimelineExperienceGenerator.make(
            state: state(timeline: [manual]),
            trainingLoads: [],
            calendarEvents: events,
            day: date(2, hour: 12),
            calendar: calendar
        )

        let calendarRows = experiences.filter { $0.semantic == .calendar }
        #expect(calendarRows.count == 1)
        #expect(calendarRows.first?.title == "产品评审")
    }

    @Test("meal detail reuses the saved nutrition record")
    func mealDetailUsesSavedNutrition() {
        let mealTime = date(2, hour: 12, minute: 30)
        let mealEvent = TimelineEvent(
            timestamp: mealTime,
            kind: .meal,
            title: "鸡胸肉沙拉",
            subtitle: "鸡胸肉 + 生菜",
            trailing: "420 kcal"
        )
        let savedState = state(
            timeline: [mealEvent],
            mealRecords: [
                MealRecord(
                    timestamp: mealTime,
                    title: "鸡胸肉沙拉",
                    calories: 420,
                    proteinGrams: 32,
                    carbohydrateGrams: 18,
                    fatGrams: 16
                ),
            ]
        )
        let event = TimelineExperience(stored: mealEvent)

        let detail = TimelineEventDetail.make(event: event, state: savedState)

        #expect(detail.mealRecord?.title == "鸡胸肉沙拉")
        #expect(detail.mealRecord?.calories == 420)
        #expect(detail.mealRecord?.proteinGrams == 32)
        #expect(detail.durationMinutes == nil)
        #expect(detail.heartRateRangeBPM == nil)
    }

    @Test("meeting detail combines attendees heart rate and stillness overlap")
    func meetingDetailCombinesExistingEvidence() {
        let meeting = CalendarTimelineEvent(
            id: "review",
            title: "产品评审",
            startedAt: date(2, hour: 10),
            endedAt: date(2, hour: 11),
            attendeeNames: ["Amy", "Bo"]
        )
        var savedState = state(
            sedentaryPeriods: [
                SedentaryPeriod(
                    id: "before",
                    startedAt: date(2, hour: 8),
                    endedAt: date(2, hour: 9),
                    durationMinutes: 60,
                    source: "Fitbit"
                ),
                SedentaryPeriod(
                    id: "during",
                    startedAt: date(2, hour: 10, minute: 15),
                    endedAt: date(2, hour: 10, minute: 45),
                    durationMinutes: 30,
                    source: "Fitbit"
                ),
            ]
        )
        savedState.apply(
            googleHealth: GoogleHealthSummary(
                sleepMinutes: nil,
                hrvMilliseconds: nil,
                restingHeartRate: nil,
                steps: nil,
                source: "Google Health / Fitbit",
                deviceNames: [],
                sedentaryPeriods: savedState.sedentaryPeriods,
                heartRateSeries: [
                    HeartRateSample(beatsPerMinute: 68, observedAt: date(2, hour: 8, minute: 10)),
                    HeartRateSample(beatsPerMinute: 70, observedAt: date(2, hour: 8, minute: 30)),
                    HeartRateSample(beatsPerMinute: 72, observedAt: date(2, hour: 8, minute: 50)),
                    HeartRateSample(beatsPerMinute: 84, observedAt: date(2, hour: 10, minute: 10)),
                    HeartRateSample(beatsPerMinute: 96, observedAt: date(2, hour: 10, minute: 30)),
                    HeartRateSample(beatsPerMinute: 90, observedAt: date(2, hour: 10, minute: 50)),
                ],
                updatedAt: date(2, hour: 12)
            )
        )
        let event = TimelineExperienceGenerator.make(
            state: savedState,
            trainingLoads: [],
            calendarEvents: [meeting],
            day: date(2, hour: 12),
            calendar: calendar
        ).first { $0.semantic == .calendar }!

        let detail = TimelineEventDetail.make(event: event, state: savedState)

        #expect(detail.attendeeNames == ["Amy", "Bo"])
        #expect(detail.durationMinutes == 60)
        #expect(detail.sedentaryOverlapMinutes == 30)
        #expect(detail.heartRateRangeBPM == 84...96)
        #expect(detail.averageHeartRateBPM == 90)
        #expect(detail.sedentaryBaselineBPM == 70)
    }

    @Test("missing body evidence stays missing in meeting details")
    func missingMeetingEvidenceDoesNotBecomeZero() {
        let meeting = TimelineExperience(
            id: "calendar:empty",
            timestamp: date(2, hour: 10),
            endedAt: date(2, hour: 11),
            kind: .calendar,
            title: "空数据会议",
            subtitle: "10:00–11:00",
            isAutomatic: true
        )

        let detail = TimelineEventDetail.make(event: meeting, state: state())

        #expect(detail.sedentaryOverlapMinutes == nil)
        #expect(detail.heartRateRangeBPM == nil)
        #expect(detail.averageHeartRateBPM == nil)
        #expect(detail.sedentaryBaselineBPM == nil)
    }
}
