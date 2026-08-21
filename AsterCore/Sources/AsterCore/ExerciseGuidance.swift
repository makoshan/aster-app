import Foundation

/// Apple's own perceived and estimated effort scores are Apple-Watch-only, so
/// the app no longer reads them; what is left is what it can work out from a
/// workout it recorded itself.
public enum WorkoutEffortOrigin: String, Codable, Equatable, Sendable {
    case inferred
    case unavailable
}

public struct TrainingLoadSample: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let startedAt: Date
    public let endedAt: Date
    public let durationMinutes: Int
    public let effortScore: Double?
    public let effortOrigin: WorkoutEffortOrigin
    public let source: String

    public init(
        id: String,
        startedAt: Date,
        endedAt: Date,
        durationMinutes: Int,
        effortScore: Double? = nil,
        effortOrigin: WorkoutEffortOrigin = .unavailable,
        source: String
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationMinutes = max(0, durationMinutes)
        self.effortScore = effortScore.map { min(max($0, 1), 10) }
        self.effortOrigin = effortOrigin
        self.source = source
    }

    public var loadUnits: Double? {
        effortScore.map { Double(durationMinutes) * $0 }
    }

    public static func inferred(from workout: RecordedWorkout) -> TrainingLoadSample {
        let minutes = max(1, Int((workout.activeDuration / 60).rounded()))
        let effort: Double
        switch minutes {
        case ...30: effort = 3
        case ...60: effort = 5
        case ...90: effort = 7
        default: effort = 8
        }
        return TrainingLoadSample(
            id: workout.id.uuidString,
            startedAt: workout.startedAt,
            endedAt: workout.endedAt,
            durationMinutes: minutes,
            effortScore: effort,
            effortOrigin: .inferred,
            source: L("exercise.source.local")
        )
    }
}

public enum ExerciseReadinessLevel: String, Codable, Equatable, Sendable {
    case ready
    case maintain
    case recover
    case unknown

    public var title: String {
        switch self {
        case .ready: L("exercise.readiness.ready")
        case .maintain: L("exercise.readiness.maintain")
        case .recover: L("exercise.readiness.recover")
        case .unknown: L("exercise.readiness.unknown")
        }
    }
}

public struct ExerciseReadinessAssessment: Equatable, Sendable {
    public let level: ExerciseReadinessLevel
    public let guidance: String
    public let evidence: [String]

    public init(
        level: ExerciseReadinessLevel,
        guidance: String,
        evidence: [String]
    ) {
        self.level = level
        self.guidance = guidance
        self.evidence = evidence
    }
}

public enum ExerciseReadinessEstimator {
    private static let recentHardWorkoutInterval: TimeInterval = 18 * 60 * 60
    private static let acuteWindow: TimeInterval = 7 * 24 * 60 * 60
    private static let comparisonWindow: TimeInterval = 28 * 24 * 60 * 60

    public static func assess(
        history: [DailyHealthRecord],
        trainingLoads: [TrainingLoadSample],
        calendar: Calendar = .autoupdatingCurrent,
        now: Date = Date()
    ) -> ExerciseReadinessAssessment {
        let dailyLoad = DailyLoadEstimator.assess(
            history: history,
            calendar: calendar,
            today: now
        )
        let loadComparison = compareTrainingLoad(trainingLoads, now: now)
        let vitalDeviations = overnightVitalDeviations(
            history: history,
            calendar: calendar,
            now: now
        )
        let hasRecentHardWorkout = trainingLoads.contains {
            guard let effort = $0.effortScore else { return false }
            return effort >= 8 &&
                $0.endedAt <= now &&
                now.timeIntervalSince($0.endedAt) <= recentHardWorkoutInterval
        }

        var evidence: [String] = []
        if dailyLoad.level != .unknown {
            evidence.append(dailyLoad.detail)
        }
        if let loadComparison {
            evidence.append(loadComparison.evidence)
        }
        if hasRecentHardWorkout {
            evidence.append(L("exercise.evidence.recentHardWorkout"))
        }
        evidence.append(contentsOf: vitalDeviations)

        if dailyLoad.level == .elevated ||
            loadComparison?.isHigh == true ||
            hasRecentHardWorkout ||
            vitalDeviations.count >= 2
        {
            return ExerciseReadinessAssessment(
                level: .recover,
                guidance: L("exercise.guidance.recover"),
                evidence: evidence
            )
        }

        if dailyLoad.level == .recovered {
            return ExerciseReadinessAssessment(
                level: .ready,
                guidance: L("exercise.guidance.ready"),
                evidence: evidence
            )
        }

        if dailyLoad.level == .normal {
            return ExerciseReadinessAssessment(
                level: .maintain,
                guidance: L("exercise.guidance.maintain"),
                evidence: evidence
            )
        }

        return ExerciseReadinessAssessment(
            level: .unknown,
            guidance: L("exercise.guidance.unknown"),
            evidence: [dailyLoad.detail]
        )
    }

    private static func compareTrainingLoad(
        _ samples: [TrainingLoadSample],
        now: Date
    ) -> (isHigh: Bool, evidence: String)? {
        let acuteStart = now.addingTimeInterval(-acuteWindow)
        let comparisonStart = now.addingTimeInterval(-comparisonWindow)
        let acute = samples.filter {
            $0.endedAt > acuteStart && $0.endedAt <= now
        }.compactMap(\.loadUnits)
        let baseline = samples.filter {
            $0.endedAt > comparisonStart && $0.endedAt <= acuteStart
        }.compactMap(\.loadUnits)

        guard acute.count >= 2, baseline.count >= 3 else {
            return nil
        }
        let acuteTotal = acute.reduce(0, +)
        let comparableBaseline = baseline.reduce(0, +) / 21 * 7
        guard comparableBaseline > 0 else { return nil }
        let ratio = acuteTotal / comparableBaseline
        let percent = Int((ratio * 100).rounded())
        return (
            isHigh: ratio >= 1.5 && acuteTotal >= 180,
            evidence: L("exercise.evidence.loadComparison", "\(percent)")
        )
    }

    private static func overnightVitalDeviations(
        history: [DailyHealthRecord],
        calendar: Calendar,
        now: Date
    ) -> [String] {
        let sorted = history.sorted { $0.date < $1.date }
        guard
            let latest = sorted.last,
            calendar.isDate(latest.date, inSameDayAs: now)
        else {
            return []
        }
        let baseline = sorted.dropLast().suffix(14)
        var deviations: [String] = []

        let respiratoryBaseline = baseline.compactMap(\.respiratoryRate)
        if let current = latest.respiratoryRate,
           respiratoryBaseline.count >= 3
        {
            let mean = respiratoryBaseline.reduce(0, +) /
                Double(respiratoryBaseline.count)
            if mean > 0, (current - mean) / mean >= 0.10 {
                deviations.append(
                    L("exercise.evidence.respiratoryRate", oneDecimal(current))
                )
            }
        }

        if let sleep = latest.sleepMinutes, sleep > 0, sleep < 360 {
            deviations.append(L("exercise.evidence.shortSleep"))
        }
        return deviations
    }

    private static func oneDecimal(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
}

public struct ExerciseSuggestion: Identifiable, Equatable, Sendable {
    public let activity: WorkoutActivityKind
    public let reason: String

    public var id: String { activity.rawValue }

    public init(activity: WorkoutActivityKind, reason: String) {
        self.activity = activity
        self.reason = reason
    }
}

public struct ExerciseRecommendation: Equatable, Sendable {
    public let level: ExerciseReadinessLevel
    public let headline: String
    public let suggestions: [ExerciseSuggestion]
    /// Kinds that stay available but are not what today's readings support.
    public let secondaryActivities: [WorkoutActivityKind]
    public let evidence: [String]

    public init(
        level: ExerciseReadinessLevel,
        headline: String,
        suggestions: [ExerciseSuggestion],
        secondaryActivities: [WorkoutActivityKind],
        evidence: [String]
    ) {
        self.level = level
        self.headline = headline
        self.suggestions = suggestions
        self.secondaryActivities = secondaryActivities
        self.evidence = evidence
    }

    public func isRecommended(_ activity: WorkoutActivityKind) -> Bool {
        suggestions.contains { $0.activity == activity }
    }
}

/// Turns the readiness assessment into concrete choices. Nothing offered is
/// ever hidden — a tired day promotes breathing to the top and says why, but
/// every offered activity stays one tap away.
///
/// 散步 stays a decodable activity for existing records but is no longer
/// offered: its tracking was identical to a run, so as a choice it only
/// diluted the list.
public enum ExerciseRecommender {
    public static func recommend(
        readiness: ExerciseReadinessAssessment
    ) -> ExerciseRecommendation {
        switch readiness.level {
        case .recover:
            return ExerciseRecommendation(
                level: readiness.level,
                headline: L("exercise.recommendation.recoverHeadline"),
                suggestions: [
                    ExerciseSuggestion(
                        activity: .breathing,
                        reason: L("exercise.recommendation.breathingReason")
                    ),
                ],
                secondaryActivities: [.outdoorRun, .outdoorRide],
                evidence: readiness.evidence
            )
        case .maintain:
            return ExerciseRecommendation(
                level: readiness.level,
                headline: L("exercise.recommendation.maintainHeadline"),
                suggestions: [
                    ExerciseSuggestion(
                        activity: .outdoorRun,
                        reason: L("exercise.recommendation.runMaintainReason")
                    ),
                ],
                secondaryActivities: [.outdoorRide, .breathing],
                evidence: readiness.evidence
            )
        case .ready:
            return ExerciseRecommendation(
                level: readiness.level,
                headline: L("exercise.recommendation.readyHeadline"),
                suggestions: [
                    ExerciseSuggestion(
                        activity: .outdoorRun,
                        reason: L("exercise.recommendation.runReadyReason")
                    ),
                    ExerciseSuggestion(
                        activity: .outdoorRide,
                        reason: L("exercise.recommendation.rideReadyReason")
                    ),
                ],
                secondaryActivities: [.breathing],
                evidence: readiness.evidence
            )
        case .unknown:
            return ExerciseRecommendation(
                level: readiness.level,
                headline: L("exercise.recommendation.unknownHeadline"),
                suggestions: [
                    ExerciseSuggestion(
                        activity: .breathing,
                        reason: L("exercise.recommendation.breathingUnknownReason")
                    ),
                ],
                secondaryActivities: [.outdoorRun, .outdoorRide],
                evidence: readiness.evidence
            )
        }
    }
}

/// A slow-breathing session: longer exhale than inhale, no breath holding.
/// Framed as relaxation practice, never as treatment.
public struct BreathingPattern: Equatable, Sendable {
    public let inhaleSeconds: Int
    public let holdSeconds: Int
    public let exhaleSeconds: Int

    /// 4-2-6: a longer exhale than inhale, with a short hold. Twelve seconds
    /// per cycle is five breaths a minute, inside the usual slow-breathing
    /// range without asking anyone to hold their breath uncomfortably.
    public static let relaxed = BreathingPattern(
        inhaleSeconds: 4,
        holdSeconds: 2,
        exhaleSeconds: 6
    )

    public init(inhaleSeconds: Int, holdSeconds: Int = 0, exhaleSeconds: Int) {
        self.inhaleSeconds = max(1, inhaleSeconds)
        self.holdSeconds = max(0, holdSeconds)
        self.exhaleSeconds = max(1, exhaleSeconds)
    }

    public var cycleSeconds: Int {
        inhaleSeconds + holdSeconds + exhaleSeconds
    }

    public var breathsPerMinute: Double {
        60 / Double(cycleSeconds)
    }

    public var rhythmText: String {
        holdSeconds > 0
            ? L("breathing.rhythm.withHold", "\(inhaleSeconds)", "\(holdSeconds)", "\(exhaleSeconds)")
            : L("breathing.rhythm.withoutHold", "\(inhaleSeconds)", "\(exhaleSeconds)")
    }

    public enum Phase: Equatable, Sendable {
        case inhale
        case hold
        case exhale

        public var title: String {
            switch self {
            case .inhale: L("breathing.phase.inhale")
            case .hold: L("breathing.phase.hold")
            case .exhale: L("breathing.phase.exhale")
            }
        }

        /// What the guide says out loud. 屏住呼吸 is the spoken form of the
        /// hold — a full soft phrase reads as guidance, while the terse
        /// on-screen 屏息 spoken aloud sounds like a command.
        public var spokenGuidance: String {
            switch self {
            case .inhale: L("breathing.spoken.inhale")
            case .hold: L("breathing.spoken.hold")
            case .exhale: L("breathing.spoken.exhale")
            }
        }
    }

    /// Phase and its progress at a point in the session, so the view can be a
    /// pure function of elapsed time instead of holding its own timer state.
    public func phase(atElapsed elapsed: TimeInterval) -> (phase: Phase, progress: Double) {
        let safeElapsed = max(0, elapsed)
        let position = safeElapsed.truncatingRemainder(
            dividingBy: Double(cycleSeconds)
        )
        if position < Double(inhaleSeconds) {
            return (.inhale, position / Double(inhaleSeconds))
        }
        if holdSeconds > 0,
           position < Double(inhaleSeconds + holdSeconds)
        {
            let holdPosition = position - Double(inhaleSeconds)
            return (.hold, holdPosition / Double(holdSeconds))
        }
        let exhalePosition = position - Double(inhaleSeconds + holdSeconds)
        return (.exhale, exhalePosition / Double(exhaleSeconds))
    }

    public func completedCycles(atElapsed elapsed: TimeInterval) -> Int {
        Int(max(0, elapsed) / Double(cycleSeconds))
    }

    public func duration(of phase: Phase) -> Int {
        switch phase {
        case .inhale: inhaleSeconds
        case .hold: holdSeconds
        case .exhale: exhaleSeconds
        }
    }

    /// The 1-based second inside the current phase. Clamped to the phase
    /// length: a late frame must not announce a second that does not exist.
    public func secondIntoPhase(atElapsed elapsed: TimeInterval) -> Int {
        let resolved = phase(atElapsed: elapsed)
        let length = duration(of: resolved.phase)
        guard length > 0 else { return 1 }
        let second = Int(resolved.progress * Double(length)) + 1
        return min(max(1, second), length)
    }

    /// Seconds left in the current phase, for counting DOWN. Remaining time
    /// is what actually paces a breath — counting up never tells you how
    /// close the change is, and always gets cut off before reaching the end.
    public func remainingSecondsInPhase(atElapsed elapsed: TimeInterval) -> Int {
        let resolved = phase(atElapsed: elapsed)
        let length = duration(of: resolved.phase)
        return max(1, length - secondIntoPhase(atElapsed: elapsed) + 1)
    }

    /// Elapsed time at the exact moment the current phase began. Audio cues
    /// anchor to this instead of to the frame that noticed the change, so a
    /// tick lands on the same second boundary the on-screen numeral flips on
    /// rather than a frame's worth of jitter later.
    public func elapsedAtPhaseStart(atElapsed elapsed: TimeInterval) -> TimeInterval {
        let safeElapsed = max(0, elapsed)
        let cycle = Double(cycleSeconds)
        let cycleStart = (safeElapsed / cycle).rounded(.down) * cycle
        let position = safeElapsed - cycleStart
        if position < Double(inhaleSeconds) {
            return cycleStart
        }
        if holdSeconds > 0, position < Double(inhaleSeconds + holdSeconds) {
            return cycleStart + Double(inhaleSeconds)
        }
        return cycleStart + Double(inhaleSeconds + holdSeconds)
    }
}

/// The 3-2-1 interlude between tapping 开始 and the first inhale, so the
/// session never starts mid-tap. Modeled after Breathly's exercise interlude.
public enum BreathingCountdown {
    public static let seconds = 3
    public static let stepDuration: TimeInterval = 1.2
    public static let duration: TimeInterval = 3.6

    /// The number to show at this point in the countdown (3, 2, 1), or nil
    /// once the countdown has finished and the session should begin.
    public static func remaining(atElapsed elapsed: TimeInterval) -> Int? {
        let clamped = max(0, elapsed)
        guard clamped < duration else { return nil }
        return seconds - Int(clamped / stepDuration)
    }
}

/// How long a guided session runs: freely chosen with a slider. Three
/// minutes is the default — long enough to feel, short enough to start.
public enum BreathingSessionDuration {
    public static let minimumMinutes = 1
    public static let maximumMinutes = 15
    public static let defaultMinutes = 3

    public static func clampedMinutes(_ minutes: Int) -> Int {
        min(max(minutes, minimumMinutes), maximumMinutes)
    }

    public static func seconds(minutes: Int) -> TimeInterval {
        TimeInterval(clampedMinutes(minutes) * 60)
    }

    public static func cycles(
        minutes: Int,
        pattern: BreathingPattern
    ) -> Int {
        clampedMinutes(minutes) * 60 / pattern.cycleSeconds
    }
}

public enum SedentaryStretchPhase: Equatable, Sendable {
    case prepare
    case inhale
    case exhale
    case complete
}

public enum SedentaryStretchPlan {
    public static let duration: TimeInterval = 45
    private static let preparation: TimeInterval = 5
    private static let halfCycle: TimeInterval = 5
    private static let cycle: TimeInterval = halfCycle * 2

    public static func phase(atElapsed elapsed: TimeInterval) -> SedentaryStretchPhase {
        let elapsed = max(0, elapsed)
        guard elapsed < duration else { return .complete }
        guard elapsed >= preparation else { return .prepare }
        let position = (elapsed - preparation).truncatingRemainder(dividingBy: cycle)
        return position < halfCycle ? .inhale : .exhale
    }

    public static func armLift(atElapsed elapsed: TimeInterval) -> Double {
        let elapsed = max(0, elapsed)
        guard elapsed >= preparation, elapsed < duration else { return 0 }
        let position = (elapsed - preparation).truncatingRemainder(dividingBy: cycle)
        if position <= halfCycle {
            return position / halfCycle
        }
        return (cycle - position) / halfCycle
    }
}

public enum RecoveryEstimateConfidence: String, Codable, Equatable, Sendable {
    case low
    case medium

    public var title: String {
        switch self {
        case .low: L("exercise.confidence.low")
        case .medium: L("exercise.confidence.medium")
        }
    }
}

public struct WorkoutRecoveryEstimate: Equatable, Sendable {
    public let lowerBoundHours: Int
    public let upperBoundHours: Int
    public let confidence: RecoveryEstimateConfidence
    public let guidance: String
    public let evidence: [String]

    public init(
        lowerBoundHours: Int,
        upperBoundHours: Int,
        confidence: RecoveryEstimateConfidence,
        guidance: String,
        evidence: [String]
    ) {
        self.lowerBoundHours = max(0, lowerBoundHours)
        self.upperBoundHours = max(lowerBoundHours, upperBoundHours)
        self.confidence = confidence
        self.guidance = guidance
        self.evidence = evidence
    }

    public var windowText: String {
        L("exercise.recovery.window", "\(lowerBoundHours)", "\(upperBoundHours)")
    }
}

public enum WorkoutRecoveryEstimator {
    public static func estimate(
        workout: RecordedWorkout,
        effortScore: Double?,
        dailyLoad: DailyLoadLevel
    ) -> WorkoutRecoveryEstimate {
        let durationMinutes = max(1, Int((workout.activeDuration / 60).rounded()))
        let resolvedEffort = effortScore.map { min(max($0, 1), 10) }
            ?? inferredEffort(durationMinutes: durationMinutes)
        let load = Double(durationMinutes) * resolvedEffort
        var bounds: (lower: Int, upper: Int)
        switch load {
        case ..<150:
            bounds = (4, 8)
        case ..<300:
            bounds = (8, 16)
        case ..<540:
            bounds = (16, 28)
        case ..<800:
            bounds = (24, 36)
        default:
            bounds = (36, 48)
        }

        var evidence: [String]
        let confidence: RecoveryEstimateConfidence
        if let effortScore {
            confidence = .medium
            evidence = [
                L(
                    "exercise.recovery.evidence.effort",
                    "\(durationMinutes)",
                    "\(Int(effortScore.rounded()))"
                ),
            ]
        } else {
            confidence = .low
            evidence = [
                L("exercise.recovery.evidence.noEffort"),
            ]
        }

        if dailyLoad == .elevated {
            bounds.lower += 8
            bounds.upper += 8
            evidence.append(L("exercise.recovery.evidence.elevatedLoad"))
        }

        return WorkoutRecoveryEstimate(
            lowerBoundHours: bounds.lower,
            upperBoundHours: bounds.upper,
            confidence: confidence,
            guidance: L(
                "exercise.recovery.guidance",
                "\(bounds.lower)",
                "\(bounds.upper)"
            ),
            evidence: evidence
        )
    }

    private static func inferredEffort(durationMinutes: Int) -> Double {
        switch durationMinutes {
        case ...30: 3
        case ...60: 5
        case ...90: 7
        default: 8
        }
    }
}
