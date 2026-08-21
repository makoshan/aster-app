import Foundation
import Testing
@testable import AsterCore

@Suite("Exercise guidance")
struct ExerciseGuidanceTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = Date(timeIntervalSince1970: 1_801_526_400)

    private func record(
        daysAgo: Int,
        sleep: Int? = 450,
        hrv: Int?,
        rhr: Int?,
        respiratoryRate: Double? = nil
    ) -> DailyHealthRecord {
        DailyHealthRecord(
            date: calendar.date(byAdding: .day, value: -daysAgo, to: now)!,
            sleepMinutes: sleep,
            hrvMilliseconds: hrv,
            hrvMethod: .sdnn,
            restingHeartRate: rhr,
            steps: nil,
            respiratoryRate: respiratoryRate
        )
    }

    private func load(
        id: String,
        daysAgo: Int,
        minutes: Int,
        effort: Double?
    ) -> TrainingLoadSample {
        let endedAt = calendar.date(
            byAdding: .day,
            value: -daysAgo,
            to: now
        )!
        return TrainingLoadSample(
            id: id,
            startedAt: endedAt.addingTimeInterval(TimeInterval(-minutes * 60)),
            endedAt: endedAt,
            durationMinutes: minutes,
            effortScore: effort,
            effortOrigin: effort == nil ? .unavailable : .inferred,
            source: "Apple Health"
        )
    }

    private func workout(minutes: Int, averageHeartRate: Int? = 132) -> RecordedWorkout {
        RecordedWorkout(
            id: UUID(uuidString: "D6E5B4B5-178D-4F47-86CA-809C4D0EC7B0")!,
            activity: .outdoorRun,
            startedAt: now.addingTimeInterval(TimeInterval(-minutes * 60)),
            endedAt: now,
            activeDuration: TimeInterval(minutes * 60),
            elapsedDuration: TimeInterval(minutes * 60),
            distanceMeters: Double(minutes) * 120,
            route: [],
            heartRateSamples: [],
            averageHeartRateBPM: averageHeartRate,
            maximumHeartRateBPM: averageHeartRate.map { $0 + 24 }
        )
    }

    @Test("elevated personal vitals recommend recovery instead of hard exercise")
    func elevatedVitalsRecommendRecovery() {
        let history = [
            record(daysAgo: 4, hrv: 52, rhr: 54),
            record(daysAgo: 3, hrv: 50, rhr: 55),
            record(daysAgo: 2, hrv: 54, rhr: 53),
            record(daysAgo: 1, hrv: 52, rhr: 54),
            record(daysAgo: 0, hrv: 39, rhr: 59),
        ]

        let assessment = ExerciseReadinessEstimator.assess(
            history: history,
            trainingLoads: [],
            calendar: calendar,
            now: now
        )

        #expect(assessment.level == .recover)
        #expect(assessment.guidance.contains("低强度"))
        #expect(assessment.evidence.contains { $0.contains("HRV") })
    }

    @Test("high acute workout load overrides otherwise normal vitals")
    func highAcuteWorkoutLoadRecommendsRecovery() {
        let history = [
            record(daysAgo: 4, hrv: 50, rhr: 55),
            record(daysAgo: 3, hrv: 51, rhr: 55),
            record(daysAgo: 2, hrv: 50, rhr: 54),
            record(daysAgo: 1, hrv: 51, rhr: 55),
            record(daysAgo: 0, hrv: 51, rhr: 55),
        ]
        var loads = (8...20).map {
            load(id: "baseline-\($0)", daysAgo: $0, minutes: 25, effort: 4)
        }
        loads += (1...5).map {
            load(id: "acute-\($0)", daysAgo: $0, minutes: 70, effort: 8)
        }

        let assessment = ExerciseReadinessEstimator.assess(
            history: history,
            trainingLoads: loads,
            calendar: calendar,
            now: now
        )

        #expect(assessment.level == .recover)
        #expect(assessment.evidence.contains { $0.contains("7 天") })
    }

    @Test("recovered vitals with no recent hard workout support normal training")
    func recoveredVitalsSupportTraining() {
        let history = [
            record(daysAgo: 3, hrv: 50, rhr: 55),
            record(daysAgo: 2, hrv: 48, rhr: 56),
            record(daysAgo: 1, hrv: 51, rhr: 55),
            record(daysAgo: 0, hrv: 58, rhr: 54),
        ]

        let assessment = ExerciseReadinessEstimator.assess(
            history: history,
            trainingLoads: [],
            calendar: calendar,
            now: now
        )

        #expect(assessment.level == .ready)
        #expect(assessment.guidance.contains("正常训练"))
    }

    @Test("missing personal baseline stays unknown")
    func missingBaselineStaysUnknown() {
        let assessment = ExerciseReadinessEstimator.assess(
            history: [record(daysAgo: 0, hrv: 45, rhr: 60)],
            trainingLoads: [],
            calendar: calendar,
            now: now
        )

        #expect(assessment.level == .unknown)
        #expect(assessment.guidance.contains("数据"))
    }

    @Test("an overnight breathing-rate deviation recommends recovery")
    func breathingRateDeviationRecommendsRecovery() {
        // 腕温证据随「只有 Apple Watch 才有的指标」一起去掉了，呼吸率
        // 留下来是因为 Fitbit 也会经 Google Health 供这一项。
        let history = [
            record(daysAgo: 4, hrv: 50, rhr: 55, respiratoryRate: 14.0),
            record(daysAgo: 3, hrv: 51, rhr: 55, respiratoryRate: 14.2),
            record(daysAgo: 2, hrv: 50, rhr: 54, respiratoryRate: 13.9),
            record(daysAgo: 1, hrv: 51, rhr: 55, respiratoryRate: 14.1),
            record(daysAgo: 0, hrv: 51, rhr: 55, respiratoryRate: 16.0),
        ]

        let assessment = ExerciseReadinessEstimator.assess(
            history: history,
            trainingLoads: [],
            calendar: calendar,
            now: now
        )

        #expect(assessment.evidence.contains { $0.contains("呼吸频率") })
        #expect(!assessment.evidence.contains { $0.contains("腕温") })
    }

    @Test("light workout produces a short bounded recovery window")
    func lightWorkoutProducesShortWindow() {
        let estimate = WorkoutRecoveryEstimator.estimate(
            workout: workout(minutes: 20),
            effortScore: 3,
            dailyLoad: .normal
        )

        #expect(estimate.lowerBoundHours == 4)
        #expect(estimate.upperBoundHours == 8)
        #expect(estimate.confidence == .medium)
        #expect(estimate.guidance.contains("高强度"))
    }

    @Test("hard workout plus elevated daily load extends recovery window")
    func hardWorkoutExtendsWindow() {
        let estimate = WorkoutRecoveryEstimator.estimate(
            workout: workout(minutes: 70, averageHeartRate: 158),
            effortScore: 8,
            dailyLoad: .elevated
        )

        #expect(estimate.lowerBoundHours >= 32)
        #expect(estimate.upperBoundHours >= 44)
        #expect(estimate.confidence == .medium)
        #expect(estimate.evidence.contains { $0.contains("个人负荷指标偏高") })
    }

    @Test("missing effort degrades to duration-only low-confidence estimate")
    func missingEffortUsesLowConfidenceFallback() {
        let estimate = WorkoutRecoveryEstimator.estimate(
            workout: workout(minutes: 40),
            effortScore: nil,
            dailyLoad: .unknown
        )

        #expect(estimate.confidence == .low)
        #expect(estimate.evidence.contains { $0.contains("仅按运动时长") })
        #expect(estimate.upperBoundHours > estimate.lowerBoundHours)
    }

    @Test("local recorded workouts become inferred training-load samples")
    func localWorkoutBecomesTrainingLoad() {
        let sample = TrainingLoadSample.inferred(from: workout(minutes: 40))

        #expect(sample.durationMinutes == 40)
        #expect(sample.effortScore == 5)
        #expect(sample.effortOrigin == .inferred)
        #expect(sample.source.contains("本机"))
    }

    @Test("a recovery day promotes walking and breathing without hiding the rest")
    func recoveryDayPromotesGentleActivities() {
        let recommendation = ExerciseRecommender.recommend(
            readiness: ExerciseReadinessAssessment(
                level: .recover,
                guidance: "今天优先低强度活动或休息。",
                evidence: ["昨晚睡眠不足 6 小时。"]
            )
        )

        #expect(recommendation.suggestions.map(\.activity) == [.breathing])
        #expect(recommendation.isRecommended(.breathing))
        #expect(!recommendation.isRecommended(.outdoorRun))
        // 散步 is retired from the offering; everything else stays reachable.
        let offered = Set(
            recommendation.suggestions.map(\.activity) +
                recommendation.secondaryActivities
        )
        #expect(offered == Set([.breathing, .outdoorRun, .outdoorRide]))
        #expect(!offered.contains(.walk))
        #expect(recommendation.evidence.contains { $0.contains("睡眠") })
    }

    @Test("a ready day leads with training and keeps gentle options available")
    func readyDayLeadsWithTraining() {
        let recommendation = ExerciseRecommender.recommend(
            readiness: ExerciseReadinessAssessment(
                level: .ready,
                guidance: "当前指标支持正常训练。",
                evidence: []
            )
        )

        #expect(recommendation.suggestions.first?.activity == .outdoorRun)
        #expect(recommendation.secondaryActivities.contains(.breathing))
    }

    @Test("without data the recommendation starts gentle rather than guessing hard")
    func unknownReadinessStartsGentle() {
        let recommendation = ExerciseRecommender.recommend(
            readiness: ExerciseReadinessAssessment(
                level: .unknown,
                guidance: "还没有足够的个人数据。",
                evidence: []
            )
        )

        #expect(recommendation.suggestions.map(\.activity) == [.breathing])
    }

    @Test("the 4-2-6 guide holds after the inhale and exhales longest")
    func breathingPatternPhases() {
        let pattern = BreathingPattern.relaxed

        #expect(pattern.inhaleSeconds == 4)
        #expect(pattern.holdSeconds == 2)
        #expect(pattern.exhaleSeconds == 6)
        #expect(pattern.exhaleSeconds > pattern.inhaleSeconds)
        #expect(pattern.cycleSeconds == 12)
        #expect(pattern.breathsPerMinute == 5)
        #expect(pattern.rhythmText.contains("屏息 2 秒"))

        #expect(pattern.phase(atElapsed: 0).phase == .inhale)
        #expect(pattern.phase(atElapsed: 3.9).phase == .inhale)
        #expect(pattern.phase(atElapsed: 4).phase == .hold)
        #expect(pattern.phase(atElapsed: 5.9).phase == .hold)
        #expect(pattern.phase(atElapsed: 6).phase == .exhale)
        #expect(pattern.phase(atElapsed: 11.9).phase == .exhale)
        // The cycle wraps cleanly.
        #expect(pattern.phase(atElapsed: 12).phase == .inhale)
        #expect(pattern.completedCycles(atElapsed: 25) == 2)
        // Negative or zero elapsed never crashes or reports progress.
        #expect(pattern.phase(atElapsed: -5).phase == .inhale)
        #expect(pattern.completedCycles(atElapsed: -5) == 0)
    }

    @Test("counting along names the right second and never overruns a phase")
    func secondIntoPhaseCountsCorrectly() {
        let pattern = BreathingPattern.relaxed

        // Inhale spans 0-4s: seconds 1,2,3,4.
        #expect(pattern.secondIntoPhase(atElapsed: 0) == 1)
        #expect(pattern.secondIntoPhase(atElapsed: 1.2) == 2)
        #expect(pattern.secondIntoPhase(atElapsed: 3.9) == 4)
        // Hold spans 4-6s: seconds 1,2.
        #expect(pattern.secondIntoPhase(atElapsed: 4.0) == 1)
        #expect(pattern.secondIntoPhase(atElapsed: 5.5) == 2)
        // Exhale spans 6-12s: seconds 1...6, clamped at the end.
        #expect(pattern.secondIntoPhase(atElapsed: 6.0) == 1)
        #expect(pattern.secondIntoPhase(atElapsed: 11.99) == 6)
        // Wraps with the cycle and survives nonsense input.
        #expect(pattern.secondIntoPhase(atElapsed: 12.0) == 1)
        #expect(pattern.secondIntoPhase(atElapsed: -3) == 1)
    }

    @Test("the countdown voice lands on one right before every phase change")
    func remainingSecondsCountDown() {
        let pattern = BreathingPattern.relaxed

        // Inhale 4s: word at t=0, then 3, 2, 1.
        #expect(pattern.remainingSecondsInPhase(atElapsed: 1.0) == 3)
        #expect(pattern.remainingSecondsInPhase(atElapsed: 2.0) == 2)
        #expect(pattern.remainingSecondsInPhase(atElapsed: 3.5) == 1)
        // Hold 2s counts straight down: 二 at t=4, 一 at t=5.
        #expect(pattern.remainingSecondsInPhase(atElapsed: 4.0) == 2)
        #expect(pattern.remainingSecondsInPhase(atElapsed: 5.0) == 1)
        // Exhale 6s: word, then 5, 4, 3, 2, 1.
        #expect(pattern.remainingSecondsInPhase(atElapsed: 7.0) == 5)
        #expect(pattern.remainingSecondsInPhase(atElapsed: 11.9) == 1)
        // Never zero or negative, even on a late frame.
        #expect(pattern.remainingSecondsInPhase(atElapsed: 12.0) == 4)
        #expect(pattern.remainingSecondsInPhase(atElapsed: -1) == 4)
    }

    @Test("phase start snaps to the boundary the ticks are scheduled from")
    func phaseStartAnchorsToTheSecondGrid() {
        let pattern = BreathingPattern.relaxed

        // Anywhere inside a phase resolves to that phase's own start, so a
        // frame that notices the change late still anchors the ticks to the
        // true boundary rather than to itself.
        #expect(pattern.elapsedAtPhaseStart(atElapsed: 0) == 0)
        #expect(pattern.elapsedAtPhaseStart(atElapsed: 3.99) == 0)
        #expect(pattern.elapsedAtPhaseStart(atElapsed: 4.02) == 4)
        #expect(pattern.elapsedAtPhaseStart(atElapsed: 5.9) == 4)
        #expect(pattern.elapsedAtPhaseStart(atElapsed: 6.01) == 6)
        #expect(pattern.elapsedAtPhaseStart(atElapsed: 11.9) == 6)
        // Wraps with the cycle and survives nonsense input.
        #expect(pattern.elapsedAtPhaseStart(atElapsed: 12.03) == 12)
        #expect(pattern.elapsedAtPhaseStart(atElapsed: 17.5) == 16)
        #expect(pattern.elapsedAtPhaseStart(atElapsed: -2) == 0)
    }

    @Test("the hold speaks as a soft phrase, not the terse screen label")
    func spokenGuidanceDiffersFromTitle() {
        #expect(BreathingPattern.Phase.hold.title == "屏息")
        #expect(BreathingPattern.Phase.hold.spokenGuidance == "屏住呼吸")
        #expect(BreathingPattern.Phase.inhale.spokenGuidance == "吸气")
        #expect(BreathingPattern.Phase.exhale.spokenGuidance == "呼气")
    }

    @Test("a pattern without a hold never reports a hold phase")
    func patternWithoutHoldSkipsThatPhase() {
        let pattern = BreathingPattern(inhaleSeconds: 4, exhaleSeconds: 6)

        #expect(pattern.holdSeconds == 0)
        #expect(pattern.cycleSeconds == 10)
        #expect(pattern.phase(atElapsed: 4).phase == .exhale)
        #expect(!pattern.rhythmText.contains("屏息"))
    }

    @Test("the pre-session countdown reads 3-2-1 and then hands off")
    func countdownStages() {
        #expect(BreathingCountdown.seconds == 3)
        #expect(BreathingCountdown.stepDuration == 1.2)
        #expect(BreathingCountdown.duration == 3.6)
        #expect(BreathingCountdown.remaining(atElapsed: 0) == 3)
        #expect(BreathingCountdown.remaining(atElapsed: 1.19) == 3)
        #expect(BreathingCountdown.remaining(atElapsed: 1.2) == 2)
        #expect(BreathingCountdown.remaining(atElapsed: 2.3) == 2)
        #expect(BreathingCountdown.remaining(atElapsed: 2.4) == 1)
        #expect(BreathingCountdown.remaining(atElapsed: 3.59) == 1)
        // Done exactly at the boundary; the session takes over.
        #expect(BreathingCountdown.remaining(atElapsed: 3.6) == nil)
        #expect(BreathingCountdown.remaining(atElapsed: 30) == nil)
        // Clock skew never yields a number above the starting count.
        #expect(BreathingCountdown.remaining(atElapsed: -2) == 3)
    }

    @Test("session duration slides within honest bounds and reports cycles")
    func sessionDurationBounds() {
        let pattern = BreathingPattern.relaxed

        #expect(BreathingSessionDuration.defaultMinutes == 3)
        #expect(BreathingSessionDuration.minimumMinutes == 1)
        #expect(BreathingSessionDuration.maximumMinutes == 15)
        // Out-of-range input clamps instead of trusting the caller.
        #expect(BreathingSessionDuration.clampedMinutes(0) == 1)
        #expect(BreathingSessionDuration.clampedMinutes(90) == 15)
        #expect(BreathingSessionDuration.seconds(minutes: 3) == 180)
        #expect(BreathingSessionDuration.cycles(minutes: 1, pattern: pattern) == 5)
        #expect(BreathingSessionDuration.cycles(minutes: 3, pattern: pattern) == 15)
    }

    @Test("breathing opts out of distance tracking and end detection")
    func breathingHasNoDistanceOrAutoEnd() {
        #expect(!WorkoutActivityKind.breathing.tracksDistance)
        #expect(WorkoutActivityKind.walk.tracksDistance)
        #expect(WorkoutActivityKind.breathing.primaryMetric == .duration)
        #expect(WorkoutActivityKind.walk.primaryMetric == .pace)

        var detector = WorkoutEndDetector(activity: .breathing)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for minute in 0...20 {
            let now = start.addingTimeInterval(Double(minute) * 60)
            let candidate = detector.evaluate(.init(
                timestamp: now,
                activeDuration: Double(minute) * 60,
                distanceMeters: 0,
                speedMetersPerSecond: 0,
                speedSampleDate: now,
                motion: .stationary,
                heartRateBPM: 62,
                heartRateSampleDate: now
            ))
            #expect(candidate == nil)
        }
    }
}
