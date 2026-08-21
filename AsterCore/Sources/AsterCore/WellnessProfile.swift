import Foundation

public enum WellnessProfile: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case office
    case fatLoss
    case muscleGain
    case athlete

    public var id: String { rawValue }

    public var title: String {
        L("wellnessProfile.\(rawValue).title")
    }

    public var detail: String {
        L("wellnessProfile.\(rawValue).detail")
    }

    public var systemImage: String {
        switch self {
        case .office: "laptopcomputer"
        case .fatLoss: "figure.walk"
        case .muscleGain: "dumbbell.fill"
        case .athlete: "figure.run"
        }
    }

    public var homeFocusTitle: String {
        L("wellnessProfile.\(rawValue).homeFocusTitle")
    }

    public var recommendedReminders: Set<WellnessReminderKind> {
        switch self {
        case .office:
            [.stress, .hydration, .sedentary]
        case .fatLoss:
            [.stress, .hydration, .sedentary]
        case .muscleGain:
            [.stress, .hydration]
        case .athlete:
            [.stress]
        }
    }
}

public enum AdaptiveStressReminderPolicy {
    public static func shouldNotify(
        assessment: DailyLoadAssessment,
        isEnabled: Bool,
        lastNotifiedAt: Date?,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> Bool {
        guard isEnabled, assessment.level == .elevated else {
            return false
        }
        guard let lastNotifiedAt else {
            return true
        }
        return !calendar.isDate(lastNotifiedAt, inSameDayAs: now)
    }
}

public enum StressMotionContext: String, Codable, Equatable, Sendable {
    case sedentary
    case active
    case unknown
}

/// 一条带时间的心率读数。样本代表什么由装它的集合决定——
/// 静止基线、夜间窗口——所以这里不带任何限定词。
public struct HeartRateSample: Codable, Equatable, Sendable {
    public let beatsPerMinute: Double
    public let observedAt: Date

    public init(beatsPerMinute: Double, observedAt: Date) {
        self.beatsPerMinute = beatsPerMinute
        self.observedAt = observedAt
    }
}

public extension [HeartRateSample] {
    /// 序列里的最低与最高心率。曲线和「53–111 bpm」这种区间必须出自
    /// 同一处计算，各算各的迟早会在同一屏上给出两个对不上的数。
    var beatsPerMinuteRange: (lowest: Int, highest: Int)? {
        let values = map(\.beatsPerMinute)
        guard let lowest = values.min(), let highest = values.max() else {
            return nil
        }
        return (Int(lowest.rounded()), Int(highest.rounded()))
    }
}

public struct AcuteStressSignal: Equatable, Sendable {
    public let hrvMilliseconds: Double?
    /// 即时 HRV 的统计口径。HealthKit 信号是 SDNN；口径未知时这条信号
    /// 不能和任何历史基线比较。
    public let hrvMethod: HRVMeasurementMethod?
    public let hrvObservedAt: Date?
    public let heartRateBPM: Double?
    public let heartRateObservedAt: Date?
    public let motionContext: StressMotionContext
    public let latestWorkoutEndedAt: Date?
    /// 过去若干天、同一时段、同样标记为静止的心率样本。
    ///
    /// 不能拿「每日静息心率」当参照：那是全天静止期的持续最低值，即使
    /// 完全放松地坐着，即时读数通常也比它高 10–20%，用它做基线会让心率
    /// 这一关近乎恒为真，整条规则退化成只看 HRV。同时段比较还顺带抵消
    /// 了昼夜节律——晚上八点只跟历史上的晚上八点比。
    public let sedentaryHeartRateBaseline: [HeartRateSample]

    public init(
        hrvMilliseconds: Double?,
        hrvMethod: HRVMeasurementMethod? = nil,
        hrvObservedAt: Date?,
        heartRateBPM: Double?,
        heartRateObservedAt: Date?,
        motionContext: StressMotionContext,
        latestWorkoutEndedAt: Date?,
        sedentaryHeartRateBaseline: [HeartRateSample]
    ) {
        self.hrvMilliseconds = hrvMilliseconds
        self.hrvMethod = hrvMilliseconds == nil ? nil : hrvMethod
        self.hrvObservedAt = hrvObservedAt
        self.heartRateBPM = heartRateBPM
        self.heartRateObservedAt = heartRateObservedAt
        self.motionContext = motionContext
        self.latestWorkoutEndedAt = latestWorkoutEndedAt
        self.sedentaryHeartRateBaseline = sedentaryHeartRateBaseline
    }
}

public enum AcuteStressReminderReason: String, Codable, Equatable, Sendable {
    case elevatedBodyLoad
    case disabled
    case missingOrStaleSignal
    case active
    case unknownMotion
    case recentWorkout
    case insufficientBaseline
    case cooldown
    case dailyLimit
    case withinBaseline
    /// 首次越界。单条 HRV 样本的信噪比不足以直接打扰用户，
    /// 记下来等下一条样本确认。
    case awaitingConfirmation
}

public struct AcuteStressReminderAssessment: Equatable, Sendable {
    public let reason: AcuteStressReminderReason
    public let title: String
    public let body: String
    /// 本次越界所依据的 HRV 样本时间，调用方需要持久化它来做连续确认。
    ///
    /// 用样本时间而不是 `now`：observer query 可能对同一条样本回调多次，
    /// 按 `now` 记会把一次越界算成两次，连续确认就形同虚设。
    public let breachObservedAt: Date?

    public var shouldNotify: Bool {
        reason == .elevatedBodyLoad
    }

    public init(
        reason: AcuteStressReminderReason,
        title: String = "",
        body: String = "",
        breachObservedAt: Date? = nil
    ) {
        self.reason = reason
        self.title = title
        self.body = body
        self.breachObservedAt = breachObservedAt
    }
}

public enum AcuteStressReminderPolicy {
    private static let minimumBaselineDays = 7
    private static let baselineWindowDays = 14
    private static let hrvDropThreshold = -0.15
    private static let heartRateRiseThreshold = 0.08
    /// 同时段静止心率至少要这么多条，中位数和 MAD 才算得住。
    /// 天数门槛已经保证了跨天，这一条防的是「只有某两天戴了表」。
    private static let minimumSedentaryBaselineSamples = 12
    /// 偏离还必须超过这个人自身波动的 2 个 MAD 标准差，详见 `RobustBaseline`。
    private static let minimumRobustZ = 2.0
    private static let hrvFreshness: TimeInterval = 30 * 60
    private static let heartRateFreshness: TimeInterval = 10 * 60
    private static let workoutRecoveryWindow: TimeInterval = 60 * 60
    private static let reminderCooldown: TimeInterval = 3 * 60 * 60
    private static let dailyReminderLimit = 2
    /// 上一次越界要在这个窗口内，才算「连续两次」。
    /// 45 分钟约等于 Apple Watch 两三条 HRV 样本的间隔。
    private static let breachConfirmationWindow: TimeInterval = 45 * 60
    /// 两次越界至少要相隔这么久，确保来自不同的样本而非同一条的重复回调。
    private static let minimumBreachSpacing: TimeInterval = 60

    public static func assess(
        signal: AcuteStressSignal,
        history: [DailyHealthRecord],
        isEnabled: Bool,
        deliveredAt: [Date],
        breachedAt: [Date] = [],
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> AcuteStressReminderAssessment {
        guard isEnabled else {
            return AcuteStressReminderAssessment(reason: .disabled)
        }
        guard
            let hrv = signal.hrvMilliseconds,
            let hrvObservedAt = signal.hrvObservedAt,
            let heartRate = signal.heartRateBPM,
            let heartRateObservedAt = signal.heartRateObservedAt,
            isFresh(hrvObservedAt, at: now, maximumAge: hrvFreshness),
            isFresh(
                heartRateObservedAt,
                at: now,
                maximumAge: heartRateFreshness
            )
        else {
            return AcuteStressReminderAssessment(reason: .missingOrStaleSignal)
        }

        switch signal.motionContext {
        case .active:
            return AcuteStressReminderAssessment(reason: .active)
        case .unknown:
            return AcuteStressReminderAssessment(reason: .unknownMotion)
        case .sedentary:
            break
        }

        if let workoutEndedAt = signal.latestWorkoutEndedAt {
            let elapsed = now.timeIntervalSince(workoutEndedAt)
            if elapsed >= 0, elapsed <= workoutRecoveryWindow {
                return AcuteStressReminderAssessment(reason: .recentWorkout)
            }
        }

        let startOfToday = calendar.startOfDay(for: now)
        let baseline = history
            .filter { $0.date < startOfToday }
            .sorted { $0.date < $1.date }
            .suffix(baselineWindowDays)
        // 基线只收与即时信号同口径的历史；口径未知时 hrvValues 为空，
        // 直接落进下面的 insufficientBaseline。
        let hrvValues = DailyHealthRecord.comparableHRVValues(
            in: baseline,
            matching: signal.hrvMethod
        ).map(Double.init)
        // 今天的读数不能进基线：正在发生的这一段负荷会把参照抬上去，
        // 越是持续升高越判不出来。
        let sedentarySamples = signal.sedentaryHeartRateBaseline
            .filter { $0.observedAt < startOfToday }
        let sedentaryHeartRateValues = sedentarySamples.map(\.beatsPerMinute)
        let sedentaryDayCount = Set(
            sedentarySamples.map { calendar.startOfDay(for: $0.observedAt) }
        ).count
        guard
            hrvValues.count >= minimumBaselineDays,
            sedentaryDayCount >= minimumBaselineDays,
            sedentaryHeartRateValues.count >= minimumSedentaryBaselineSamples
        else {
            return AcuteStressReminderAssessment(reason: .insufficientBaseline)
        }

        let deliveredToday = deliveredAt.filter {
            calendar.isDate($0, inSameDayAs: now)
        }
        guard deliveredToday.count < dailyReminderLimit else {
            return AcuteStressReminderAssessment(reason: .dailyLimit)
        }
        if let latestDelivery = deliveredAt.max() {
            let elapsed = now.timeIntervalSince(latestDelivery)
            if elapsed >= 0, elapsed < reminderCooldown {
                return AcuteStressReminderAssessment(reason: .cooldown)
            }
        }

        guard
            let hrvBaseline = RobustBaseline(values: hrvValues),
            let heartRateBaseline = RobustBaseline(values: sedentaryHeartRateValues),
            let hrvDelta = hrvBaseline.relativeDelta(hrv),
            let heartRateDelta = heartRateBaseline.relativeDelta(heartRate)
        else {
            return AcuteStressReminderAssessment(reason: .insufficientBaseline)
        }
        guard
            hrvDelta <= hrvDropThreshold,
            heartRateDelta >= heartRateRiseThreshold,
            hrvBaseline.exceedsOwnVariation(hrv, minimumZ: minimumRobustZ),
            heartRateBaseline.exceedsOwnVariation(
                heartRate,
                minimumZ: minimumRobustZ
            )
        else {
            return AcuteStressReminderAssessment(reason: .withinBaseline)
        }

        // 单条 HRV 样本噪声太大，要求上一条样本也越界才发提醒。
        let hasConfirmation = breachedAt.contains { previous in
            let gap = hrvObservedAt.timeIntervalSince(previous)
            return gap >= minimumBreachSpacing && gap <= breachConfirmationWindow
        }
        guard hasConfirmation else {
            return AcuteStressReminderAssessment(
                reason: .awaitingConfirmation,
                breachObservedAt: hrvObservedAt
            )
        }

        let hrvPercent = Int((abs(hrvDelta) * 100).rounded())
        let heartRatePercent = Int((heartRateDelta * 100).rounded())
        return AcuteStressReminderAssessment(
            reason: .elevatedBodyLoad,
            title: L("stressReminder.elevatedLoad.title"),
            body: L("stressReminder.elevatedLoad.body", hrvPercent, heartRatePercent),
            breachObservedAt: hrvObservedAt
        )
    }

    private static func isFresh(
        _ observedAt: Date,
        at now: Date,
        maximumAge: TimeInterval
    ) -> Bool {
        let age = now.timeIntervalSince(observedAt)
        return age >= 0 && age <= maximumAge
    }
}
