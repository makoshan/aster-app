import Foundation

public enum MealLogLaunchMode: Hashable, Sendable {
    case browse
    case capture

    public var opensCameraOnAppear: Bool {
        self == .capture
    }
}

public enum WellnessReminderKind: String, CaseIterable, Codable, Hashable, Sendable {
    case stress
    case hydration
    case sedentary
    /// 睡前准备。时间由用户自己选的入睡时刻决定，没有全体适用的默认
    /// 钟点——所以 `slots(for:)` 对它返回空，排程走 `eveningRoutineSlot`。
    case eveningRoutine
    case healthNudge
    /// 每日简报。和上面三条不一样：它不是「到点了该做某事」，而是
    /// 早上把昨晚睡眠、今天天气和当天那条建议合成一句推给用户。
    case dailyBriefing
    /// 节点。也不是闹钟：一次同步进来发现今天某项跨过了自己的基线，
    /// 当场推一条。什么时候发由数据决定，不由钟表决定。
    case milestone
}

public struct WellnessReminderSlot: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: WellnessReminderKind
    public let weekday: Int?
    public let hour: Int
    public let minute: Int
    public let title: String
    public let body: String

    public init(
        kind: WellnessReminderKind,
        weekday: Int?,
        hour: Int,
        minute: Int,
        title: String,
        body: String
    ) {
        self.kind = kind
        self.weekday = weekday
        self.hour = hour
        self.minute = minute
        self.title = title
        self.body = body
        let dayKey = weekday.map(String.init) ?? "daily"
        id = kind == .eveningRoutine
            ? "pulse.reminder.eveningRoutine.daily"
            : "pulse.reminder.\(kind.rawValue).\(dayKey).\(hour).\(minute)"
    }
}

public enum WellnessReminderPlan {
    /// 睡前提醒提前多少分钟。一小时是给"调暗灯光、停止进食、开始收尾"
    /// 留操作时间；可配置的提前量等真实使用证明一小时不合适再加。
    public static let eveningLeadMinutes = 60

    /// 睡前准备那一条唯一的槽位。没有用户明确选择的入睡时刻就不该有它，
    /// 所以不进 `slots(for:)` 的默认表。跨午夜入睡（如 00:30）时提醒落在
    /// 前一天 23:30。
    public static func eveningRoutineSlot(
        preferredBedtimeMinutes: Int,
        leadMinutes: Int = eveningLeadMinutes
    ) -> WellnessReminderSlot {
        let day = 24 * 60
        let bedtime = min(max(preferredBedtimeMinutes, 0), day - 1)
        let reminderMinute = (bedtime - leadMinutes + day) % day
        return WellnessReminderSlot(
            kind: .eveningRoutine,
            weekday: nil,
            hour: reminderMinute / 60,
            minute: reminderMinute % 60,
            title: L("reminder.eveningRoutine.title"),
            body: L("reminder.eveningRoutine.body")
        )
    }

    public static func slots(for kind: WellnessReminderKind) -> [WellnessReminderSlot] {
        switch kind {
        case .stress, .dailyBriefing, .milestone:
            // 这三条都由数据刷新后现场判断再发。挂一个固定闹钟等于
            // 宣称当时做过一次测量，而那次测量并不存在。
            return []
        case .eveningRoutine:
            // 时间只能来自用户自选的入睡时刻，见 eveningRoutineSlot。
            return []
        case .healthNudge:
            return [
                WellnessReminderSlot(
                    kind: kind,
                    weekday: 1,
                    hour: 10,
                    minute: 0,
                    title: L("reminder.healthNudge.title"),
                    body: L("reminder.healthNudge.body")
                )
            ]
        case .hydration:
            return [(9, 30), (11, 30), (14, 30), (17, 0), (20, 0)].map {
                WellnessReminderSlot(
                    kind: kind,
                    weekday: nil,
                    hour: $0.0,
                    minute: $0.1,
                    title: L("reminder.hydration.title"),
                    body: L("reminder.hydration.body")
                )
            }
        case .sedentary:
            let times = [(10, 30), (15, 0), (17, 30)]
            return (2...6).flatMap { weekday in
                times.map {
                    WellnessReminderSlot(
                        kind: kind,
                        weekday: weekday,
                        hour: $0.0,
                        minute: $0.1,
                        title: L("reminder.sedentary.title"),
                        body: L("reminder.sedentary.body")
                    )
                }
            }
        }
    }
}

public enum HomeHeroSection: String, CaseIterable, Sendable {
    case recovery
    case insight

    public static let displayOrder: [HomeHeroSection] = [
        .insight,
        .recovery,
    ]
}

public struct HomeMotionPlan: Equatable, Sendable {
    public let reduceMotion: Bool

    public init(reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
    }

    public var continuousEffectsEnabled: Bool {
        !reduceMotion
    }

    public var recoveryColorBreathingEnabled: Bool {
        true
    }

    public func entryDelay(for index: Int) -> Double {
        guard !reduceMotion else {
            return 0
        }
        return min(Double(max(index, 0)) * 0.06, 0.30)
    }

    public func metricBarDelay(cardIndex: Int, sampleIndex: Int) -> Double {
        guard !reduceMotion else {
            return 0
        }
        let cardDelay = Double(max(cardIndex, 0)) * 0.035
        let sampleDelay = Double(max(sampleIndex, 0)) * 0.014
        return min(cardDelay + sampleDelay, 0.28)
    }
}

public enum RecoveryVisualState: String, CaseIterable, Hashable, Sendable {
    case ready
    case steady
    case attention
    case rest

    /// 动画档位跟着新的恢复分分布走，但故意不和 `RecoveryLevel` 一一对应。
    ///
    /// 换成个人基线口径之后，「一般」是绝大多数日子的常态——正好站在自己
    /// 中位数上就是 55 分。给常态配一个急促收紧的动画，等于天天在报警。
    /// 所以「良好」和「一般」共用平稳那一档，只有真的低下去才逐级收紧。
    public init(score: Int) {
        switch min(max(score, 0), 100) {
        case 85...100:
            self = .ready
        case 35..<85:
            self = .steady
        case 20..<35:
            self = .attention
        default:
            self = .rest
        }
    }

    public var cycleDuration: Double {
        switch self {
        case .ready: 3.6
        case .steady: 4.2
        case .attention: 3.0
        case .rest: 4.8
        }
    }

    public var haloScale: Double {
        switch self {
        case .ready: 1.10
        case .steady: 1.075
        case .attention: 1.06
        case .rest: 1.035
        }
    }

    public var imageScale: Double {
        switch self {
        case .ready: 1.018
        case .steady: 1.014
        case .attention: 1.010
        case .rest: 1.006
        }
    }

    public var rotationDegrees: Double {
        switch self {
        case .ready: 0.45
        case .steady: -0.32
        case .attention: 0.20
        case .rest: 0
        }
    }

    public var morphAmplitude: Double {
        switch self {
        case .ready: 0.115
        case .steady: 0.100
        case .attention: 0.085
        case .rest: 0.072
        }
    }

    public var particleCount: Int {
        switch self {
        case .ready: 20
        case .steady: 17
        case .attention: 14
        case .rest: 12
        }
    }

    public var gradientTurnsPerCycle: Double {
        switch self {
        case .ready: 0.20
        case .steady: -0.17
        case .attention: 0.14
        case .rest: -0.11
        }
    }

    public var particleOrbitTurnsPerCycle: Double {
        switch self {
        case .ready: 0.65
        case .steady: 0.55
        case .attention: 0.45
        case .rest: 0.35
        }
    }
}

public enum RecoveryAnimationClock {
    public static func phase(
        elapsed: TimeInterval,
        cycleDuration: TimeInterval
    ) -> Double {
        let safeDuration = max(cycleDuration, 0.001)
        let cycleElapsed = elapsed.truncatingRemainder(dividingBy: safeDuration)
        let normalizedElapsed = cycleElapsed >= 0
            ? cycleElapsed
            : cycleElapsed + safeDuration
        return normalizedElapsed / safeDuration * .pi * 2
    }
}

public struct RecoverySnapshot: Codable, Equatable, Sendable {
    public let score: Int
    public let status: String
    public let deltaFromYesterday: Int
    /// 状态短语的 `L` key。`status` 是构造时用当时语言拼好的文案并随状态
    /// 写盘，换语言后不会自己变；展示走 `displayStatus`，按当前语言现查。
    /// `nil` 只出现在旧版本写盘的状态文件里。
    public let statusKey: String?

    public init(
        score: Int,
        status: String,
        deltaFromYesterday: Int,
        statusKey: String? = nil
    ) {
        self.score = min(max(score, 0), 100)
        self.status = status
        self.deltaFromYesterday = deltaFromYesterday
        self.statusKey = statusKey
    }

    public var displayStatus: String {
        statusKey.map { L($0) } ?? status
    }
}

public enum MetricKind: String, CaseIterable, Codable, Sendable {
    case sleep
    case hrv
    /// 仍在采集，也仍被 `DailyLoad` 当作 HRV 缺席时的兜底信号，
    /// 只是不再占首页那一行。**不要删这个 case**：老存档里存着它，
    /// 删了旧状态文件直接解不出来。
    case restingHeartRate
    case steps
    /// 活动消耗（不含基础代谢）。Apple 走 `activeEnergyBurned`，
    /// Google/Fitbit 走 `active-energy-burned`。
    case activeEnergy

    public var title: String {
        L("metricKind.\(rawValue).title")
    }
    /// 这个指标占不占首页那一行。
    ///
    /// 静息心率是 false：它仍在采集、仍是 `DailyLoad` 在 HRV 缺席时的兜底
    /// 信号、case 也必须留着（老存档解码要用），只是不再占位。
    /// **「每个 case 都是一张卡」这个假设从此不成立**，所以写成显式属性
    /// 而不是让调用方去数 `allCases`。
    public var isHomeCard: Bool {
        switch self {
        case .sleep, .hrv, .steps, .activeEnergy: true
        case .restingHeartRate: false
        }
    }


    /// 首页四列指标卡用的短标题。那格只放得下六七个字符，英文
    /// "Resting heart rate" 会被截成 "Restin…"；而恢复分依据、缺失项
    /// 清单那些地方有的是空间，仍该用全称。只有静息心率需要区分，
    /// 其余三项（睡眠、HRV、步数）两种语言下本来就短。
    public var compactTitle: String {
        switch self {
        case .restingHeartRate: L("metricKind.restingHeartRate.compactTitle")
        case .sleep, .hrv, .steps, .activeEnergy: title
        }
    }
}

/// 指标读数的来源身份。
///
/// `detail` 是构造时用当时语言拼好的展示文案，会随状态写进本机文件；
/// 换语言后拿它和 `L(...)` 比对会全部失配（英文模式下首页核心指标整行
/// 消失就是这么来的）。判别一律走这个枚举，`detail` 只管显示。
public enum HealthMetricSource: String, Codable, Sendable {
    case live
    case mock
    case awaitingAuthorization
}

public struct HealthMetric: Identifiable, Codable, Equatable, Sendable {
    public let id: MetricKind
    /// 构造时定下的名字。它会随首页状态一起写进本机文件，所以只是个回落值；
    /// 展示一律用 `displayTitle`，那份跟着当前语言走。
    public let title: String
    public let value: String
    public let detail: String
    public let samples: [Double]
    /// `nil` 只出现在旧版本写盘的状态文件里；读的时候走 `resolvedSource`。
    public let source: HealthMetricSource?
    /// `value` 自己说不清这个数是什么，必须靠 `detail` 才成立。
    ///
    /// 多源日 HRV 的 value 只有「多来源」三个字——不把 detail 摆出来，
    /// 用户看到的就是三个字加一个箭头。常规日不一样：value 已经是
    /// 「62 ms」，detail 无非再重复一遍口径，占一行不划算。
    ///
    /// 用语义开关而不是比对文案：拿本地化字符串判断"是不是多源"，
    /// 换一次文案就静默失效。
    public let valueNeedsDetail: Bool

    public init(
        id: MetricKind,
        title: String,
        value: String,
        detail: String,
        samples: [Double],
        source: HealthMetricSource? = nil,
        valueNeedsDetail: Bool = false
    ) {
        self.id = id
        self.title = title
        self.value = value
        self.detail = detail
        self.valueNeedsDetail = valueNeedsDetail
        self.samples = samples
        self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, value, detail, samples, source, valueNeedsDetail
    }

    /// 手写解码只为一件事：`valueNeedsDetail` 是后加的非可选 Bool，
    /// 合成的 Codable 碰到旧档里没有这个键会直接抛错——那等于一次升级
    /// 让所有人的首页指标读不出来。缺失一律当 false。
    /// 老存档里首页那一行存的是静息心率，新版换成了活动消耗。
    ///
    /// 静息心率**只是不再占首页那一格**——`DailyHealthRecord.restingHeartRate`
    /// 照常采集，`DailyLoad` 在 HRV 缺席时仍靠它兜底，`MetricKind` 的 case
    /// 也保留着（删了旧状态文件直接解不出来）。这里只动展示。
    static func migrateHomeMetrics(_ stored: [HealthMetric]) -> [HealthMetric] {
        var metrics = stored.filter { $0.id != .restingHeartRate }
        guard !metrics.contains(where: { $0.id == .activeEnergy }) else { return metrics }
        // 补一条待授权占位：活动消耗要新的 HealthKit 权限，老用户还没给。
        metrics.append(
            HealthMetric(
                id: .activeEnergy,
                title: L("metricKind.activeEnergy.title"),
                value: "—",
                detail: L("metric.detail.awaitingAuthorization"),
                samples: [],
                source: .awaitingAuthorization
            )
        )
        return metrics
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(MetricKind.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        value = try container.decode(String.self, forKey: .value)
        detail = try container.decode(String.self, forKey: .detail)
        samples = try container.decode([Double].self, forKey: .samples)
        source = try container.decodeIfPresent(HealthMetricSource.self, forKey: .source)
        valueNeedsDetail = try container.decodeIfPresent(
            Bool.self,
            forKey: .valueNeedsDetail
        ) ?? false
    }

    /// 旧状态文件没有 `source`，认回构造时可能写进 `detail` 的六个历史文案。
    public var resolvedSource: HealthMetricSource {
        if let source { return source }
        switch detail {
        case "实时", "Live": return .live
        case "模拟", "Demo": return .mock
        default: return .awaitingAuthorization
        }
    }

    public var displayTitle: String {
        id.title
    }
}

public struct MealItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var quantity: Double
    public let unit: String
    public var caloriesPerUnit: Int
    public let confidence: Double

    public init(
        id: UUID = UUID(),
        name: String,
        quantity: Double,
        unit: String,
        caloriesPerUnit: Int,
        confidence: Double
    ) {
        self.id = id
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.caloriesPerUnit = caloriesPerUnit
        self.confidence = min(max(confidence, 0), 1)
    }

    public var estimatedCalories: Int {
        Int((Double(caloriesPerUnit) * quantity).rounded())
    }

    public var portionLabel: String {
        let formattedQuantity = quantity.formatted(
            .number.precision(.fractionLength(quantity.rounded() == quantity ? 0 : 1))
        )
        return "\(formattedQuantity) \(unit)"
    }
}

public enum MealDraftError: Error, Equatable, Sendable {
    case invalidQuantity
    case invalidName
    case invalidCalories
    case itemNotFound
}

public enum MealFoodGroup: String, CaseIterable, Codable, Equatable, Sendable {
    case staple
    case wholeGrain
    case vegetable
    case animalProtein
    case soy
    case fruit
    case dairy
    case unknown

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .unknown
    }
}

public enum MealBalanceGap: String, Codable, Equatable, Sendable {
    case lowConfidence
    case staple
    case vegetable
    case protein
    case wholeGrain
    case balanced
}

public struct MealDraft: Codable, Equatable, Sendable {
    public let title: String
    public private(set) var items: [MealItem]
    public private(set) var isConfirmed: Bool
    public let visibleGroups: [MealFoodGroup]?
    public let balanceConfidence: Double?

    public init(
        title: String,
        items: [MealItem],
        isConfirmed: Bool = false,
        visibleGroups: [MealFoodGroup]? = nil,
        balanceConfidence: Double? = nil
    ) {
        self.title = title
        self.items = items
        self.isConfirmed = isConfirmed
        self.visibleGroups = visibleGroups
        self.balanceConfidence = balanceConfidence.map { min(max($0, 0), 1) }
    }

    public var estimatedCalories: Int {
        items.reduce(0) { $0 + $1.estimatedCalories }
    }

    public var requiresConfirmation: Bool {
        !isConfirmed
    }

    public var balanceGap: MealBalanceGap? {
        guard let visibleGroups, let balanceConfidence else { return nil }
        guard balanceConfidence >= 0.55, !visibleGroups.isEmpty else {
            return .lowConfidence
        }
        let groups = Set(visibleGroups)
        if !groups.contains(.vegetable) { return .vegetable }
        if !groups.contains(.animalProtein), !groups.contains(.soy) { return .protein }
        if !groups.contains(.staple) { return .staple }
        if !groups.contains(.wholeGrain) { return .wholeGrain }
        return .balanced
    }

    public mutating func updateQuantity(for itemID: UUID, to quantity: Double) throws {
        guard quantity > 0 else {
            throw MealDraftError.invalidQuantity
        }
        guard let index = items.firstIndex(where: { $0.id == itemID }) else {
            throw MealDraftError.itemNotFound
        }
        items[index].quantity = quantity
        isConfirmed = false
    }

    public mutating func updateItem(
        _ itemID: UUID,
        name: String,
        quantity: Double,
        caloriesPerUnit: Int
    ) throws {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            throw MealDraftError.invalidName
        }
        guard quantity > 0 else {
            throw MealDraftError.invalidQuantity
        }
        guard caloriesPerUnit >= 0 else {
            throw MealDraftError.invalidCalories
        }
        guard let index = items.firstIndex(where: { $0.id == itemID }) else {
            throw MealDraftError.itemNotFound
        }

        items[index].name = cleanName
        items[index].quantity = quantity
        items[index].caloriesPerUnit = caloriesPerUnit
        isConfirmed = false
    }

    public mutating func confirm() {
        isConfirmed = true
    }
}

public enum TimelineKind: String, CaseIterable, Codable, Equatable, Sendable {
    case meal
    case calendar
    case movement
    case caffeine
}

public struct TimelineEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let kind: TimelineKind
    public let title: String
    public let subtitle: String
    public let trailing: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        kind: TimelineKind,
        title: String,
        subtitle: String,
        trailing: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }
}

public enum InsightFeedback: String, Codable, Equatable, Sendable {
    case pending
    case accepted
    case dismissed
}

public enum AsterStateError: Error, Equatable, Sendable {
    case mealRequiresConfirmation
    case emptyMeal
    case invalidWeight
    case invalidHeight
    case invalidBodyFat
    case invalidWaist
    case invalidNapInterval
    case napTooShort
    case napEndsInFuture
    case napTooLong
}

public struct AsterState: Codable, Equatable, Sendable {
    public var recovery: RecoverySnapshot
    public var metrics: [HealthMetric]
    public internal(set) var googleHealthMetrics: [GoogleHealthMetricSummary]
    public internal(set) var googleHealthCoverage: GoogleHealthCoverage
    /// Devices reported by the last Google Fitbit sync, so the connection row
    /// can say what is actually connected instead of only "已连接".
    public internal(set) var googleHealthDeviceNames: [String] = []
    public internal(set) var googleHealthSyncedAt: Date?
    public internal(set) var sedentaryPeriods: [SedentaryPeriod]
    /// 当天心率采样序列，按时间升序。详情页的全天曲线和「最低–最高」
    /// 都读这一条，所以两处永远说的是同一份数据。
    public internal(set) var heartRateSeries: [HeartRateSample] = []
    public internal(set) var bandHealth: BandHealthSnapshot?
    public var currentMeal: MealDraft
    public private(set) var timeline: [TimelineEvent]
    public private(set) var insightFeedback: InsightFeedback
    public var healthDetails: HealthDetailsSnapshot
    public private(set) var sleepNaps: [SleepNapSession]
    public private(set) var mealRecords: [MealRecord]
    public private(set) var bodyMeasurements: [BodyMeasurement]
    public internal(set) var healthHistory: [DailyHealthRecord]
    public var birthDate: Date?
    public var biologicalSex: BiologicalSex
    /// 化验单九项。手输数据，跟着 `PortableProfile` 走云同步与文件导出。
    /// 注意 `birthDate` 不走——它可能是从 Apple 健康读回来的。
    public var phenoAgeInputs: PhenoAgeInputs
    /// 七项自测体能。和 PhenoAge 一样属于用户手输，因此跟着
    /// `PortableProfile` 走云同步与文件导出——重装一次就清零的话，
    /// 这个功能等于没有。它不是 HealthKit 数据，所以出本机不违反
    /// Developer Program License Agreement。
    public var functionalAgeInputs: FunctionalAgeInputs
    /// 历次完整测量，按日期升序。功能年龄的意义全在纵向对比上——
    /// 只留最新一次的话，练没练有用是看不出来的。
    public internal(set) var functionalAgeHistory: [FunctionalAgeMeasurement]
    /// 用户自定的参考区间/目标，只做展示，不参与年龄计算。
    public internal(set) var functionalAgeGoals: [FunctionalTest: FunctionalTestGoal]
    public private(set) var coachMessages: [AIConversationMessage]
    public private(set) var workouts: [RecordedWorkout]
    /// 最近一次每日 AI 分析。和聊天记录一样只落在本机加密存储里，
    /// 关掉自动分析或清除云端配置时会被删掉。
    public private(set) var agentInsight: AgentInsightSnapshot?
    /// 已经发出去的提醒。正文里带着当时的 HRV、心率偏离幅度，
    /// 所以和睡眠记录一样属于健康数据：只留在本机，不进 CloudKit。
    public private(set) var reminderInbox: ReminderInbox
    /// 主观心情打卡。和 `healthHistory` 一样跟着加密快照上云：这个功能的
    /// 价值全在长期对照上，换台手机就清零等于废掉它。
    public private(set) var moodCheckIns: [MoodCheckIn]
    /// Mini-Pi 事件日志：只记 App 内主动行为，30 天滚动，规则引擎的唯一输入。
    public private(set) var agentEventLog: AgentEventLog
    /// Mini-Pi 投递台账：dedupKey → 上次投递时间，频控和去重都查这里。
    public private(set) var agentDeliveryLedger: AgentDeliveryLedger
    /// Mini-Pi 产出的本机洞察卡。全程模板生成，不经网络。
    public private(set) var agentCards: [DeliveredAgentCard]
    /// Skill/Tool 每次调用或拒绝的本机审计记录。
    public private(set) var agentToolAuditLog: AgentToolAuditLog
    /// Mini-Pi 运行摘要；不保存原始模型消息或 Tool 返回值。
    public private(set) var miniPiRunSummaries: MiniPiRunSummaryLog
    /// 用户逐行确认过的化验报告。原始 PDF/照片不落库，只留确认后的结构化行。
    public private(set) var labReports: [LabReport]
    /// 当前 `phenoAgeInputs` 来自哪一份报告。手填时为 nil——这是
    /// "这九个数有没有出处" 的唯一判据。
    public internal(set) var phenoAgeSourceReportID: UUID?
    /// 用户上次看到 PhenoAge 时，算法是哪个版本。旧档是 nil——那时候
    /// 根本没有版本这回事，界面按"算过就是 v1"处理。
    public internal(set) var phenoAgeAlgorithmVersionSeen: Int?

    public init(
        recovery: RecoverySnapshot,
        metrics: [HealthMetric],
        googleHealthMetrics: [GoogleHealthMetricSummary] = [],
        googleHealthCoverage: GoogleHealthCoverage = .empty,
        sedentaryPeriods: [SedentaryPeriod] = [],
        currentMeal: MealDraft,
        timeline: [TimelineEvent],
        insightFeedback: InsightFeedback = .pending,
        healthDetails: HealthDetailsSnapshot = .unavailable,
        sleepNaps: [SleepNapSession] = [],
        mealRecords: [MealRecord] = [],
        bodyMeasurements: [BodyMeasurement] = [],
        healthHistory: [DailyHealthRecord] = [],
        birthDate: Date? = nil,
        biologicalSex: BiologicalSex = .unspecified,
        phenoAgeInputs: PhenoAgeInputs = PhenoAgeInputs(),
        functionalAgeInputs: FunctionalAgeInputs = FunctionalAgeInputs(),
        functionalAgeHistory: [FunctionalAgeMeasurement] = [],
        functionalAgeGoals: [FunctionalTest: FunctionalTestGoal] = [:],
        coachMessages: [AIConversationMessage] = [],
        workouts: [RecordedWorkout] = [],
        agentInsight: AgentInsightSnapshot? = nil,
        reminderInbox: ReminderInbox = ReminderInbox(),
        moodCheckIns: [MoodCheckIn] = [],
        agentEventLog: AgentEventLog = AgentEventLog(),
        agentDeliveryLedger: AgentDeliveryLedger = AgentDeliveryLedger(),
        agentCards: [DeliveredAgentCard] = [],
        agentToolAuditLog: AgentToolAuditLog = AgentToolAuditLog(),
        miniPiRunSummaries: MiniPiRunSummaryLog = MiniPiRunSummaryLog(),
        labReports: [LabReport] = [],
        phenoAgeSourceReportID: UUID? = nil,
        phenoAgeAlgorithmVersionSeen: Int? = nil
    ) {
        self.recovery = recovery
        self.metrics = metrics
        self.googleHealthMetrics = googleHealthMetrics
        self.googleHealthCoverage = googleHealthCoverage
        self.sedentaryPeriods = sedentaryPeriods.sorted { $0.startedAt < $1.startedAt }
        self.currentMeal = currentMeal
        self.timeline = timeline.sorted { $0.timestamp < $1.timestamp }
        self.insightFeedback = insightFeedback
        self.healthDetails = healthDetails
        self.sleepNaps = sleepNaps.sorted { $0.endedAt < $1.endedAt }
        self.mealRecords = mealRecords.sorted { $0.timestamp < $1.timestamp }
        self.bodyMeasurements = bodyMeasurements.sorted { $0.timestamp < $1.timestamp }
        self.healthHistory = healthHistory.sorted { $0.date < $1.date }
        self.birthDate = birthDate
        self.biologicalSex = biologicalSex
        self.phenoAgeInputs = phenoAgeInputs
        self.functionalAgeInputs = functionalAgeInputs
        self.functionalAgeHistory = functionalAgeHistory.sorted { $0.date < $1.date }
        self.functionalAgeGoals = functionalAgeGoals.filter { !$0.value.isEmpty }
        self.coachMessages = coachMessages.sorted { $0.timestamp < $1.timestamp }
        self.workouts = workouts.sorted { $0.startedAt < $1.startedAt }
        self.agentInsight = agentInsight
        self.reminderInbox = reminderInbox
        self.moodCheckIns = moodCheckIns.sorted { $0.recordedAt < $1.recordedAt }
        self.agentEventLog = agentEventLog
        self.agentDeliveryLedger = agentDeliveryLedger
        self.agentCards = agentCards.sorted { $0.createdAt < $1.createdAt }
        self.agentToolAuditLog = agentToolAuditLog
        self.miniPiRunSummaries = miniPiRunSummaries
        self.labReports = labReports.sorted { $0.collectedAt < $1.collectedAt }
        self.phenoAgeSourceReportID = phenoAgeSourceReportID
        self.phenoAgeAlgorithmVersionSeen = phenoAgeAlgorithmVersionSeen
    }

    public mutating func confirmCurrentMeal() {
        currentMeal.confirm()
    }

    public mutating func saveCurrentMeal(at timestamp: Date = Date()) throws {
        guard currentMeal.isConfirmed else {
            throw AsterStateError.mealRequiresConfirmation
        }
        guard !currentMeal.items.isEmpty else {
            throw AsterStateError.emptyMeal
        }
        timeline.append(
            TimelineEvent(
                timestamp: timestamp,
                kind: .meal,
                title: currentMeal.title,
                subtitle: currentMeal.items.map(\.name).joined(separator: " + "),
                trailing: "\(currentMeal.estimatedCalories) kcal"
            )
        )
        timeline.sort { $0.timestamp < $1.timestamp }
        mealRecords.append(
            MealRecord(
                timestamp: timestamp,
                title: currentMeal.title,
                calories: currentMeal.estimatedCalories,
                visibleGroups: currentMeal.visibleGroups
            )
        )
        mealRecords.sort { $0.timestamp < $1.timestamp }
    }

    public mutating func addTimelineEvent(_ event: TimelineEvent) {
        timeline.append(event)
        timeline.sort { $0.timestamp < $1.timestamp }
    }

    /// 记一条餐食营养记录。相机记餐走 `saveCurrentMeal`，对话补记没有
    /// 草稿可确认，所以需要这条直通口；两边写出的记录结构完全一样。
    public mutating func addMealRecord(_ record: MealRecord) {
        mealRecords.append(record)
        mealRecords.sort { $0.timestamp < $1.timestamp }
    }

    public func naps(
        on day: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [SleepNapSession] {
        sleepNaps
            .filter { calendar.isDate($0.endedAt, inSameDayAs: day) }
            .sorted { $0.endedAt > $1.endedAt }
    }

    public func todayNapMinutes(
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> Int {
        naps(on: now, calendar: calendar)
            .map(\.durationMinutes)
            .reduce(0, +)
    }

    public func todayTotalSleepMinutes(
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> Int {
        todayMainSleepMinutes(now: now, calendar: calendar) +
            todayNapMinutes(now: now, calendar: calendar)
    }

    public func todayMainSleepMinutes(
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> Int {
        guard !healthDetails.sleep.isPartial, let wakeTime = healthDetails.sleep.wakeTime,
              calendar.isDate(wakeTime, inSameDayAs: now)
        else {
            return 0
        }
        return healthDetails.sleep.asleepMinutes
    }

    @discardableResult
    public mutating func recordManualNap(
        startedAt: Date,
        endedAt: Date,
        now: Date = Date()
    ) throws -> SleepNapSession {
        guard endedAt > startedAt else {
            throw AsterStateError.invalidNapInterval
        }
        guard endedAt <= now else {
            throw AsterStateError.napEndsInFuture
        }
        let duration = endedAt.timeIntervalSince(startedAt)
        guard duration >= 60 else {
            throw AsterStateError.napTooShort
        }
        guard duration <= 180 * 60 else {
            throw AsterStateError.napTooLong
        }
        let nap = SleepNapSession(
            id: "manual:\(UUID().uuidString.lowercased())",
            startedAt: startedAt,
            endedAt: endedAt,
            durationMinutes: max(1, Int((duration / 60).rounded())),
            source: L("sleep.source.manual"),
            origin: .manual
        )
        sleepNaps.append(nap)
        sleepNaps.sort { $0.endedAt < $1.endedAt }
        return nap
    }

    @discardableResult
    public mutating func removeManualNap(id: String) -> Bool {
        guard let index = sleepNaps.firstIndex(where: {
            $0.id == id && $0.origin == .manual
        }) else {
            return false
        }
        sleepNaps.remove(at: index)
        return true
    }

    /// Sleep sessions and delivered reminders are health records and must not
    /// enter CloudKit — a reminder body states how far HRV fell below this
    /// person's baseline. They remain in the device-encrypted state file even
    /// when iCloud sync is on.
    public func excludingDeviceOnlyRecordsForCloud() -> AsterState {
        var projected = self
        projected.sleepNaps = []
        projected.reminderInbox = ReminderInbox()
        return projected
    }

    /// A downloaded cloud snapshot must never erase device-local records.
    public mutating func preserveLocalDeviceOnlyRecords(
        from localState: AsterState
    ) {
        sleepNaps = localState.sleepNaps
        reminderInbox = localState.reminderInbox
    }

    internal mutating func mergeSleepNaps(_ incoming: [SleepNapSession]) {
        for nap in incoming where
            nap.durationMinutes > 0 &&
            nap.endedAt > nap.startedAt
        {
            let normalized = SleepNapSession(
                id: nap.id,
                startedAt: nap.startedAt,
                endedAt: nap.endedAt,
                durationMinutes: nap.durationMinutes,
                source: nap.source,
                origin: .device
            )
            if let index = sleepNaps.firstIndex(where: { $0.id == nap.id }) {
                sleepNaps[index] = normalized
            } else {
                sleepNaps.append(normalized)
            }
        }
        sleepNaps.sort { $0.endedAt < $1.endedAt }
        if sleepNaps.count > 730 {
            sleepNaps.removeFirst(sleepNaps.count - 730)
        }
    }

    public mutating func addWorkout(_ workout: RecordedWorkout) {
        workouts.append(workout)
        workouts.sort { $0.startedAt < $1.startedAt }

        let minutes = max(1, Int((workout.activeDuration / 60).rounded()))
        let distanceText = workout.distanceMeters >= 10
            ? L("timeline.event.distance", String(format: "%.2f", workout.distanceMeters / 1_000))
            : nil
        timeline.append(
            TimelineEvent(
                timestamp: workout.endedAt,
                kind: .movement,
                title: workout.activity.displayName,
                subtitle: L("timeline.event.activeWorkout", "\(minutes)"),
                trailing: distanceText
            )
        )
        timeline.sort { $0.timestamp < $1.timestamp }
    }

    /// Removes one timeline event. A meal event also drops its paired
    /// `MealRecord` (matched by timestamp and title) so nutrition totals
    /// stay consistent with the visible timeline.
    @discardableResult
    public mutating func removeTimelineEvent(id: UUID) -> Bool {
        guard let index = timeline.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let event = timeline.remove(at: index)
        if event.kind == .meal {
            mealRecords.removeAll {
                $0.timestamp == event.timestamp && $0.title == event.title
            }
        }
        return true
    }

    public mutating func respondToInsight(_ feedback: InsightFeedback) {
        insightFeedback = feedback
    }

    @discardableResult
    public mutating func addBodyMeasurement(
        weightKilograms: Double,
        heightCentimeters: Double? = nil,
        bodyFatPercentage: Double? = nil,
        waistCentimeters: Double? = nil,
        at timestamp: Date = Date()
    ) throws -> BodyMeasurement {
        guard weightKilograms >= 20, weightKilograms <= 400 else {
            throw AsterStateError.invalidWeight
        }
        if let heightCentimeters {
            guard heightCentimeters >= 80, heightCentimeters <= 250 else {
                throw AsterStateError.invalidHeight
            }
        }
        // Reject rather than clamp: a typo'd 5% would otherwise be stored as
        // a real reading and quietly move every trend that reads it.
        if let bodyFatPercentage {
            guard bodyFatPercentage >= 3, bodyFatPercentage <= 70 else {
                throw AsterStateError.invalidBodyFat
            }
        }
        if let waistCentimeters {
            guard waistCentimeters >= 40, waistCentimeters <= 200 else {
                throw AsterStateError.invalidWaist
            }
        }
        let measurement = BodyMeasurement(
            timestamp: timestamp,
            weightKilograms: weightKilograms,
            heightCentimeters: heightCentimeters,
            bodyFatPercentage: bodyFatPercentage,
            waistCentimeters: waistCentimeters
        )
        bodyMeasurements.append(measurement)
        bodyMeasurements.sort { $0.timestamp < $1.timestamp }
        return measurement
    }

    @discardableResult
    public mutating func removeBodyMeasurement(id: UUID) -> Bool {
        guard let index = bodyMeasurements.firstIndex(where: { $0.id == id }) else {
            return false
        }
        bodyMeasurements.remove(at: index)
        return true
    }

    public mutating func appendCoachMessage(_ message: AIConversationMessage) {
        guard !message.content.isEmpty else { return }
        coachMessages.append(message)
        coachMessages.sort { $0.timestamp < $1.timestamp }
    }

    public mutating func clearCoachMessages() {
        coachMessages.removeAll()
    }

    public mutating func applyAgentInsight(_ snapshot: AgentInsightSnapshot?) {
        agentInsight = snapshot
    }

    /// 点赞/点踩当天这条分析。不生成新分析、不发任何请求——纯粹是把
    /// 用户的一次判断记在本机这条快照上。没有分析时这个调用什么都不做。
    public mutating func rateAgentInsight(_ rating: AgentInsightRating) {
        agentInsight?.rating = rating
    }

    /// 记下一条已经发出去的提醒。返回是否真的新增了记录——
    /// 没新增就不必再落一次盘。
    @discardableResult
    public mutating func recordDeliveredReminder(
        _ reminder: DeliveredReminder,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> Bool {
        reminderInbox.record(reminder, now: now, calendar: calendar)
    }

    @discardableResult
    public mutating func markRemindersRead(at date: Date = Date()) -> Bool {
        reminderInbox.markAllRead(at: date)
    }

    @discardableResult
    public mutating func markLatestReminderRead(
        kind: WellnessReminderKind,
        at date: Date = Date()
    ) -> Bool {
        reminderInbox.markLatestRead(kind: kind, at: date)
    }

    /// 一天可以记多次。心情本来就会变，只留「今天那一条」等于逼用户
    /// 挑一个代表值，反而把下午那次崩溃抹平了。
    public mutating func addMoodCheckIn(_ checkIn: MoodCheckIn) {
        moodCheckIns.append(checkIn)
        moodCheckIns.sort { $0.recordedAt < $1.recordedAt }
    }

    @discardableResult
    public mutating func removeMoodCheckIn(id: UUID) -> Bool {
        guard let index = moodCheckIns.firstIndex(where: { $0.id == id }) else {
            return false
        }
        moodCheckIns.remove(at: index)
        return true
    }

    // MARK: - Mini-Pi 洞察管线

    /// 本机最多留这么多张卡。洞察是当下的，攒成历史馆没有意义。
    public static let agentCardLimit = 20

    /// 记录一次领域事件并立刻跑一遍固定管线。管线是纯函数且自带频控，
    /// 事件后同步跑的成本可以忽略，还省掉一个后台调度器。
    public mutating func recordAgentEvent(
        _ kind: DomainEventKind,
        facts: [String: String] = [:],
        at date: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) {
        agentEventLog.record(
            DomainEvent(kind: kind, occurredAt: date, facts: facts),
            now: date
        )
        runAgentInsightPipeline(now: date, calendar: calendar)
    }

    public mutating func runAgentInsightPipeline(
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) {
        let since = now.addingTimeInterval(-7 * 24 * 60 * 60)
        let outcome = AgentInsightPipeline.run(
            context: AgentRuleContext(
                events: agentEventLog,
                moodCheckIns: moodCheckIns,
                reminderInbox: reminderInbox,
                recentWorkoutCount: workouts.count { $0.startedAt >= since },
                healthHistory: healthHistory,
                now: now,
                calendar: calendar
            ),
            ledger: agentDeliveryLedger
        )
        agentDeliveryLedger = outcome.ledger
        agentToolAuditLog.record(contentsOf: outcome.auditEntries, now: now)
        guard !outcome.cards.isEmpty else { return }
        agentCards.append(contentsOf: outcome.cards)
        if agentCards.count > Self.agentCardLimit {
            agentCards.removeFirst(agentCards.count - Self.agentCardLimit)
        }
    }

    @discardableResult
    public mutating func dismissAgentCard(id: UUID) -> Bool {
        guard let index = agentCards.firstIndex(where: { $0.id == id }) else {
            return false
        }
        agentCards.remove(at: index)
        return true
    }

    /// 一键清空 Mini-Pi 的全部痕迹：事件、卡片、投递台账。
    /// 台账也要清——留着它，清空后的第一张卡会被冷却期挡住，
    /// 用户会以为「删除」顺手把功能也关了。
    public mutating func clearAgentInsightData() {
        agentEventLog = AgentEventLog()
        agentDeliveryLedger = AgentDeliveryLedger()
        agentCards = []
        agentToolAuditLog = AgentToolAuditLog()
        miniPiRunSummaries = MiniPiRunSummaryLog()
    }

    public mutating func recordAgentToolAudit(
        _ entry: AgentToolAuditEntry,
        now: Date = Date()
    ) {
        agentToolAuditLog.record(entry, now: now)
    }

    public mutating func recordMiniPiRunSummary(
        _ summary: MiniPiRunSummary,
        now: Date = Date()
    ) {
        miniPiRunSummaries.record(summary, now: now)
    }

    public func moodDigest(
        on day: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> MoodCheckInDigest {
        MoodCheckInDigest.make(
            from: moodCheckIns,
            reminders: reminderInbox,
            day: day,
            calendar: calendar
        )
    }

    public func moodLoadOverlap(
        on day: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> MoodLoadOverlap {
        MoodLoadOverlapEstimator.assess(
            checkIns: moodCheckIns,
            history: healthHistory,
            calendar: calendar,
            today: day
        )
    }

    private enum CodingKeys: String, CodingKey {
        case recovery
        case metrics
        case googleHealthMetrics
        case googleHealthCoverage
        case googleHealthDeviceNames
        case googleHealthSyncedAt
        case sedentaryPeriods
        case heartRateSeries
        case bandHealth
        case currentMeal
        case timeline
        case insightFeedback
        case healthDetails
        case sleepNaps
        case mealRecords
        case bodyMeasurements
        case healthHistory
        case birthDate
        case biologicalSex
        case phenoAgeInputs
        case functionalAgeInputs
        case functionalAgeHistory
        case functionalAgeGoals
        case coachMessages
        case workouts
        case agentInsight
        case reminderInbox
        case moodCheckIns
        case agentEventLog
        case agentDeliveryLedger
        case agentCards
        case agentToolAuditLog
        case miniPiRunSummaries
        case labReports
        case phenoAgeSourceReportID
        case phenoAgeAlgorithmVersionSeen
    }

    /// 自上次用户看到之后，PhenoAge 算法跨过了哪几个版本。
    ///
    /// 算不出结果时返回空——没有数就没有"和上次比"这回事。旧档没有
    /// 记过版本：已经填过指标的当作 v1（他们确实看过 v1 的数），
    /// 一个指标都没填过的当作已是最新（新用户不该看到"算法变了"）。
    public var phenoAgeAlgorithmChanges: [Int] {
        guard phenoAge() != nil else { return [] }
        let seen = phenoAgeAlgorithmVersionSeen
            ?? (phenoAgeInputs.values.isEmpty ? PhenoAgeAlgorithm.version : 1)
        return PhenoAgeAlgorithm.changes(since: seen)
    }

    /// 用户看过变更说明了。只前进不后退——回退会让提示反复出现。
    public mutating func acknowledgePhenoAgeAlgorithm() {
        phenoAgeAlgorithmVersionSeen = max(
            phenoAgeAlgorithmVersionSeen ?? 0,
            PhenoAgeAlgorithm.version
        )
    }

    /// 只收全部行都被用户确认过的报告。解析器和 Spark 都不能绕过这道门。
    public mutating func saveLabReport(_ report: LabReport) throws {
        guard !report.results.isEmpty else { throw LabReportError.emptyReport }
        guard report.results.allSatisfy(\.wasConfirmedByUser) else {
            throw LabReportError.unconfirmedDraft
        }
        labReports.removeAll { $0.id == report.id }
        labReports.append(report)
        labReports.sort { $0.collectedAt < $1.collectedAt }
    }

    /// 删报告要连带清掉由它填出来的 PhenoAge——否则界面上会留下
    /// 一个没有出处、也删不掉的身体年龄。
    public mutating func deleteLabReport(id: UUID) {
        labReports.removeAll { $0.id == id }
        if phenoAgeSourceReportID == id {
            phenoAgeInputs = PhenoAgeInputs()
            phenoAgeSourceReportID = nil
        }
    }

    /// 九项齐全、单位逐字吻合、没有一项被拒才允许写入——半份面板不进
    /// PhenoAge，宁可继续显示"还差几项"。
    public mutating func applyPhenoAgePanel(reportID: UUID) throws {
        guard let report = labReports.first(where: { $0.id == reportID }) else {
            throw LabReportError.reportNotFound
        }
        let projection = PhenoAgePanelProjection.make(from: report)
        guard projection.missing.isEmpty, projection.rejectedRawNames.isEmpty else {
            throw LabReportError.incompletePhenoAgePanel
        }
        phenoAgeInputs = projection.inputs
        phenoAgeSourceReportID = reportID
    }

    public mutating func setLabReportAISelection(id: UUID, enabled: Bool) {
        guard let index = labReports.firstIndex(where: { $0.id == id }) else { return }
        labReports[index].isAvailableForAISelection = enabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        recovery = try container.decode(RecoverySnapshot.self, forKey: .recovery)
        metrics = HealthMetric.migrateHomeMetrics(
            try container.decode([HealthMetric].self, forKey: .metrics)
        )
        googleHealthMetrics = try container.decodeIfPresent(
            [GoogleHealthMetricSummary].self,
            forKey: .googleHealthMetrics
        ) ?? []
        googleHealthCoverage = try container.decodeIfPresent(
            GoogleHealthCoverage.self,
            forKey: .googleHealthCoverage
        ) ?? .empty
        googleHealthDeviceNames = try container.decodeIfPresent(
            [String].self,
            forKey: .googleHealthDeviceNames
        ) ?? []
        googleHealthSyncedAt = try container.decodeIfPresent(
            Date.self,
            forKey: .googleHealthSyncedAt
        )
        sedentaryPeriods = try container.decodeIfPresent(
            [SedentaryPeriod].self,
            forKey: .sedentaryPeriods
        )?.sorted { $0.startedAt < $1.startedAt } ?? []
        heartRateSeries = try container.decodeIfPresent(
            [HeartRateSample].self,
            forKey: .heartRateSeries
        )?.sorted { $0.observedAt < $1.observedAt } ?? []
        bandHealth = try container.decodeIfPresent(BandHealthSnapshot.self, forKey: .bandHealth)
        currentMeal = try container.decode(MealDraft.self, forKey: .currentMeal)
        timeline = try container.decode([TimelineEvent].self, forKey: .timeline)
            .sorted { $0.timestamp < $1.timestamp }
        insightFeedback = try container.decodeIfPresent(
            InsightFeedback.self,
            forKey: .insightFeedback
        ) ?? .pending
        healthDetails = try container.decodeIfPresent(
            HealthDetailsSnapshot.self,
            forKey: .healthDetails
        ) ?? .unavailable
        sleepNaps = try container.decodeIfPresent(
            [SleepNapSession].self,
            forKey: .sleepNaps
        )?.sorted { $0.endedAt < $1.endedAt } ?? []
        mealRecords = try container.decodeIfPresent(
            [MealRecord].self,
            forKey: .mealRecords
        )?.sorted { $0.timestamp < $1.timestamp } ?? []
        bodyMeasurements = try container.decodeIfPresent(
            [BodyMeasurement].self,
            forKey: .bodyMeasurements
        )?.sorted { $0.timestamp < $1.timestamp } ?? []
        healthHistory = try container.decodeIfPresent(
            [DailyHealthRecord].self,
            forKey: .healthHistory
        )?.sorted { $0.date < $1.date } ?? []
        birthDate = try container.decodeIfPresent(Date.self, forKey: .birthDate)
        biologicalSex = try container.decodeIfPresent(
            BiologicalSex.self,
            forKey: .biologicalSex
        ) ?? .unspecified
        phenoAgeInputs = try container.decodeIfPresent(
            PhenoAgeInputs.self,
            forKey: .phenoAgeInputs
        ) ?? PhenoAgeInputs()
        functionalAgeInputs = try container.decodeIfPresent(
            FunctionalAgeInputs.self,
            forKey: .functionalAgeInputs
        ) ?? FunctionalAgeInputs()
        functionalAgeHistory = try container.decodeIfPresent(
            [FunctionalAgeMeasurement].self,
            forKey: .functionalAgeHistory
        )?.sorted { $0.date < $1.date } ?? []
        functionalAgeGoals = try container.decodeIfPresent(
            [FunctionalTest: FunctionalTestGoal].self,
            forKey: .functionalAgeGoals
        ) ?? [:]
        coachMessages = try container.decodeIfPresent(
            [AIConversationMessage].self,
            forKey: .coachMessages
        )?.sorted { $0.timestamp < $1.timestamp } ?? []
        workouts = try container.decodeIfPresent(
            [RecordedWorkout].self,
            forKey: .workouts
        )?.sorted { $0.startedAt < $1.startedAt } ?? []
        agentInsight = try container.decodeIfPresent(
            AgentInsightSnapshot.self,
            forKey: .agentInsight
        )
        reminderInbox = try container.decodeIfPresent(
            ReminderInbox.self,
            forKey: .reminderInbox
        ) ?? ReminderInbox()
        moodCheckIns = try container.decodeIfPresent(
            [MoodCheckIn].self,
            forKey: .moodCheckIns
        )?.sorted { $0.recordedAt < $1.recordedAt } ?? []
        agentEventLog = try container.decodeIfPresent(
            AgentEventLog.self,
            forKey: .agentEventLog
        ) ?? AgentEventLog()
        agentDeliveryLedger = try container.decodeIfPresent(
            AgentDeliveryLedger.self,
            forKey: .agentDeliveryLedger
        ) ?? AgentDeliveryLedger()
        agentCards = try container.decodeIfPresent(
            [DeliveredAgentCard].self,
            forKey: .agentCards
        )?.sorted { $0.createdAt < $1.createdAt } ?? []
        agentToolAuditLog = try container.decodeIfPresent(
            AgentToolAuditLog.self,
            forKey: .agentToolAuditLog
        ) ?? AgentToolAuditLog()
        miniPiRunSummaries = try container.decodeIfPresent(
            MiniPiRunSummaryLog.self,
            forKey: .miniPiRunSummaries
        ) ?? MiniPiRunSummaryLog()
        labReports = try container.decodeIfPresent(
            [LabReport].self,
            forKey: .labReports
        )?.sorted { $0.collectedAt < $1.collectedAt } ?? []
        phenoAgeSourceReportID = try container.decodeIfPresent(
            UUID.self,
            forKey: .phenoAgeSourceReportID
        )
        phenoAgeAlgorithmVersionSeen = try container.decodeIfPresent(
            Int.self,
            forKey: .phenoAgeAlgorithmVersionSeen
        )
    }
}

public extension AsterState {
    static var production: AsterState {
        AsterState(
            recovery: RecoverySnapshot(
                score: 0,
                status: L("recovery.status.waiting"),
                deltaFromYesterday: 0,
                statusKey: "recovery.status.waiting"
            ),
            metrics: [
                HealthMetric(
                    id: .sleep,
                    title: L("metric.sleep.title"),
                    value: "—",
                    detail: L("metric.detail.awaitingAuthorization"),
                    samples: [],
                    source: .awaitingAuthorization
                ),
                HealthMetric(
                    id: .hrv,
                    title: L("metricKind.hrv.title"),
                    value: "—",
                    detail: L("metric.detail.awaitingAuthorization"),
                    samples: [],
                    source: .awaitingAuthorization
                ),
                HealthMetric(
                    id: .activeEnergy,
                    title: L("metricKind.activeEnergy.title"),
                    value: "—",
                    detail: L("metric.detail.awaitingAuthorization"),
                    samples: [],
                    source: .awaitingAuthorization
                ),
                HealthMetric(
                    id: .steps,
                    title: L("metric.steps.title"),
                    value: "—",
                    detail: L("metric.detail.awaitingAuthorization"),
                    samples: [],
                    source: .awaitingAuthorization
                ),
            ],
            currentMeal: MealDraft(title: L("meal.pendingTitle"), items: []),
            timeline: [],
            healthDetails: .unavailable
        )
    }

    var hasRealHealthData: Bool {
        metrics.contains { $0.resolvedSource == .live && $0.value != "—" } ||
            !availableGoogleHealthMetrics.isEmpty ||
            healthDetails.sleep.asleepMinutes > 0 ||
            !sleepNaps.isEmpty
    }

    var hasAppleHealthData: Bool {
        let displayName = HealthSourceID.displayName(HealthSourceID.appleHealth)
        return healthHistory.contains { record in
            record.sources.contains {
                $0 == HealthSourceID.appleHealth ||
                    $0.localizedCaseInsensitiveCompare(displayName) == .orderedSame
            }
        }
    }

    var availableGoogleHealthMetrics: [GoogleHealthMetricSummary] {
        googleHealthMetrics.filter(\.isAvailable)
    }

    /// Persisted periods can span several civil days (stale state reopened the
    /// next morning, or an unfiltered fetch), so a "today" card must scope to
    /// the day it claims — matching the API's civil_start_time semantics.
    func sedentaryDaySummary(
        on day: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> SedentaryDaySummary? {
        let startOfDay = calendar.startOfDay(for: day)
        guard
            let endOfDay = calendar.date(
                byAdding: .day,
                value: 1,
                to: startOfDay
            )
        else { return nil }
        let periods = sedentaryPeriods.filter {
            $0.startedAt >= startOfDay && $0.startedAt < endOfDay
        }
        guard !periods.isEmpty else { return nil }
        return SedentaryDaySummary(periods: periods)
    }

    var hasRecoveryScore: Bool {
        // 旧状态文件没有 statusKey，退回文案比较（同语言内仍然成立）。
        recovery.statusKey.map { $0 != "recovery.status.waiting" }
            ?? (recovery.status != L("recovery.status.waiting"))
    }

    /// 断开 Google Health 时，把这条来源写进来的东西全部抹掉。
    ///
    /// 断开的确认框答应过「首页健康数据会清空」，而这句话过去没有兑现：
    /// 撤销 token 之后首页照旧显示上一次同步的读数，本机加密文件里也还留着。
    /// 用户已经收回许可，还继续展示并保存那份数据，是这个 App 最不该犯的错，
    /// 也是审核时一定会被走到的那条路径。
    ///
    /// 只删这条来源的东西：手动记录（餐食、体重、手动补记的小睡、时间线）
    /// 一律保留；四项核心读数回到「等待授权」，Apple 健康若仍连着，会由
    /// 下一次读取自行填回。
    mutating func clearGoogleHealthData(source: String = "Google Health") {
        googleHealthMetrics = []
        googleHealthCoverage = .empty
        googleHealthDeviceNames = []
        googleHealthSyncedAt = nil
        sedentaryPeriods = []
        heartRateSeries = []
        // 设备识别出来的小睡跟着来源走；手动补记的是用户自己写的，留着。
        sleepNaps = sleepNaps.filter { $0.origin == .manual }
        // 历史里凡是这条来源参与过的那天都撤掉。合并过 Apple 的日子也一并
        // 撤——留下一条掺着 Google 数值的记录，比留空更不诚实。
        healthHistory = healthHistory.filter { record in
            !record.sources.contains { $0.localizedCaseInsensitiveContains(source) }
        }
        metrics = AsterState.production.metrics
        healthDetails = .unavailable
        recovery = AsterState.production.recovery
        refreshBiologicalAge()
    }

    /// 对称的另一半。iOS 不让 App 自己撤销「健康」的读取授权，但「不再读」
    /// 和「把已经读到的删掉」都在我们手里——只做得到一半，也要把这一半做完，
    /// 而不是把断开这件事整个略过。
    ///
    /// 只删这条来源的东西：Google 写的云端指标、久坐区间、设备识别的小睡都
    /// 不属于 Apple 健康，留着；Google 若仍连着，四项核心读数会由下一次同步
    /// 自行填回。
    mutating func clearAppleHealthData(source: String = "Apple Health") {
        healthHistory = healthHistory.filter { record in
            !record.sources.contains { $0.localizedCaseInsensitiveContains(source) }
        }
        metrics = AsterState.production.metrics
        healthDetails = .unavailable
        recovery = AsterState.production.recovery
        // 身体年龄是从历史推出来的，撤掉记录之后必须跟着重算，
        // 否则首页会留下一个再也找不到依据的数字。
        refreshBiologicalAge()
    }

    var recoveryAssessment: RecoveryAssessment {
        guard let latest = healthHistory.last else {
            return DailyHealthRecord.recoveryAssessment(
                for: LiveHealthSummary(
                    sleepMinutes: nil,
                    hrvMilliseconds: nil,
                    restingHeartRate: nil,
                    steps: nil
                )
            )
        }
        return DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: latest.sleepMinutes,
                hrvMilliseconds: latest.hrvMilliseconds,
                hrvMethod: latest.hrvMethod,
                restingHeartRate: latest.restingHeartRate,
                steps: latest.steps
            ),
            // 今天那条必须排除在自己的基线之外，否则越异常的一天被自己
            // 稀释得越多。
            baseline: RecoveryBaseline.make(
                history: healthHistory,
                excluding: latest.date,
                matchingHRVMethod: latest.hrvMethod,
                matchingHRVSource: latest.projectedHRVSource
            )
        )
    }

    /// 把版本落后的恢复分重放一遍，返回改动的天数。
    ///
    /// 换算基准从人群区间改成个人基线之后，存量记录仍是旧公式算出来的。
    /// 不重算的话趋势图会在升级那一天出现一个台阶——而那个台阶不是身体
    /// 发生了什么，是算法换了，比错的数字更容易误导人。
    ///
    /// 陈旧与否问记录自己：`recoveryAlgorithmVersion < RecoveryAlgorithm.version`
    /// （nil 视为 v0）。以前靠一个全局 UserDefaults 闸门，那个闸门只知道
    /// "这台设备迁移过没有"，不知道"哪几行是旧算法算的"——iCloud 同步进来的
    /// 旧记录就从它底下漏过去了。
    ///
    /// 每一天都用它**之前**那段历史当基线，和当时实时算出来的口径一致；
    /// 拿整段历史去回算等于让未来的数据参与过去的判断。
    @discardableResult
    mutating func recomputeRecoveryScores() -> Int {
        let sorted = healthHistory.sorted { $0.date < $1.date }
        var changed = 0
        var rebuilt: [DailyHealthRecord] = []
        rebuilt.reserveCapacity(sorted.count)

        for (index, record) in sorted.enumerated() {
            // 版本已经是当前的就不动它——重放是为了补旧账，不是每次启动
            // 都把整段历史翻一遍。
            guard (record.recoveryAlgorithmVersion ?? 0) < RecoveryAlgorithm.version else {
                rebuilt.append(record)
                continue
            }
            // 只取前面那一段，天然排除了当天自己，也不必再扫全表。
            let lowerBound = max(0, index - RecoveryBaseline.windowDays)
            let baseline = RecoveryBaseline.make(
                history: Array(sorted[lowerBound..<index]),
                matchingHRVMethod: record.hrvMethod,
                // 这一条记录自己的来源，不是循环外的任何变量
                matchingHRVSource: record.projectedHRVSource
            )
            let score = DailyHealthRecord.recoveryScore(
                for: LiveHealthSummary(
                    sleepMinutes: record.sleepMinutes,
                    hrvMilliseconds: record.hrvMilliseconds,
                    hrvMethod: record.hrvMethod,
                    restingHeartRate: record.restingHeartRate,
                    steps: record.steps,
                    vo2Max: record.vo2Max
                ),
                baseline: baseline
            )
            var updated = record
            // 输入不全就算不出分。那时保持 nil 且不盖版本戳——写个版本上去
            // 等于宣称"这一天已经用 v2 算过了"，下次真有数据也不会再重放。
            guard let score else {
                rebuilt.append(updated)
                continue
            }
            updated.recoveryScore = score
            updated.recoveryAlgorithmVersion = RecoveryAlgorithm.version
            // 数到的是"这条被重放并盖了戳"，不只是"分数变了"：只盖戳没改分
            // 的记录同样必须落盘，否则每次启动都从头重放一遍。
            changed += 1
            rebuilt.append(updated)
        }

        healthHistory = rebuilt
        // 首页那个大数字来自 `recovery`，不在 healthHistory 里，得跟着一起走，
        // 否则重算完首页和趋势图会对不上。
        if let latest = rebuilt.last, let score = latest.recoveryScore {
            recovery = RecoverySnapshot(
                score: score,
                status: RecoveryLevel(score: score).title,
                deltaFromYesterday: rebuilt.dropLast().last?.recoveryScore
                    .map { score - $0 } ?? 0,
                statusKey: RecoveryLevel(score: score).titleKey
            )
        }
        return changed
    }

    func sanitizedForProduction() -> AsterState {
        var sanitized = self
        // Google Health entries seeded by the QA mock account are labeled as
        // such; a production launch must never present them as real reads.
        // This also heals state files polluted by pre-fix mock sessions.
        let containsMockGoogleHealth = sanitized.googleHealthMetrics.contains {
            ($0.detail?.contains("模拟账户") ?? false) ||
                ($0.source?.contains("模拟") ?? false)
        }
        if containsMockGoogleHealth {
            sanitized.googleHealthMetrics = []
            sanitized.googleHealthCoverage = .empty
            sanitized.sedentaryPeriods = []
            sanitized.heartRateSeries = []
        }
        // A mock session's coach transcript tells the user their actions are
        // sandboxed. Carried into a real account it is actively false, so it
        // must not survive a production launch.
        sanitized.coachMessages = sanitized.coachMessages.filter {
            !$0.content.contains("这是模拟账户")
        }
        // 同理：模拟账户生成的每日分析写的是演示数据的结论，进入真实
        // 账户后每一句都是假的。
        if sanitized.agentInsight?.providerLabel.contains("模拟") == true {
            sanitized.agentInsight = nil
        }
        let invalidSleepValues: Set<String> = [
            "0时",
            "0时0分",
            "0 分钟",
            "0分钟",
        ]
        sanitized.metrics = sanitized.metrics.map { metric in
            guard
                metric.id == .sleep,
                invalidSleepValues.contains(metric.value)
            else {
                return metric
            }
            return HealthMetric(
                id: .sleep,
                title: metric.title,
                value: "—",
                detail: L("health.sleep.unavailable"),
                samples: []
            )
        }
        sanitized.healthHistory = sanitized.healthHistory.map { record in
            var record = record
            if let sleepMinutes = record.sleepMinutes, sleepMinutes <= 0 {
                record.sleepMinutes = nil
                record.recoveryScore = DailyHealthRecord.recoveryScore(
                    for: LiveHealthSummary(
                        sleepMinutes: nil,
                        hrvMilliseconds: record.hrvMilliseconds,
                        hrvMethod: record.hrvMethod,
                        restingHeartRate: record.restingHeartRate,
                        steps: record.steps
                    )
                )
                record.recoveryAlgorithmVersion = record.recoveryScore == nil
                    ? nil
                    : RecoveryAlgorithm.version
            }
            return record
        }
        if sanitized.healthDetails.sleep.asleepMinutes <= 0,
           !sanitized.healthDetails.sleep.hasStageBreakdown
        {
            sanitized.healthDetails.sleep =
                HealthDetailsSnapshot.unavailable.sleep
            if sanitized.healthDetails.biologicalAge == nil {
                sanitized.healthDetails.origin = .unavailable
            }
        }

        let bundledMetricValues: Set<String> = [
            "6时48分",
            "62 毫秒",
            "54 次/分",
            "8,426",
        ]
        let bundledTimelineTitles: Set<String> = [
            "早餐",
            "连续 3 场会议",
            "午餐",
            "散步 15 分钟",
            "晚间咖啡",
        ]
        let bundledMetricMatches = sanitized.metrics.filter {
            bundledMetricValues.contains($0.value)
        }.count
        let bundledTimelineMatches = sanitized.timeline.filter {
            bundledTimelineTitles.contains($0.title)
        }.count
        let containsBundledDemo =
            sanitized.healthDetails.origin == .demo ||
            bundledMetricMatches >= 3 ||
            bundledTimelineMatches >= 3
        guard containsBundledDemo else {
            return sanitized
        }

        var state = AsterState.production
        state.bodyMeasurements = sanitized.bodyMeasurements
        state.birthDate = sanitized.birthDate
        state.biologicalSex = sanitized.biologicalSex
        state.coachMessages = sanitized.coachMessages
        state.googleHealthMetrics = sanitized.googleHealthMetrics
        state.googleHealthCoverage = sanitized.googleHealthCoverage
        return state
    }

    /// 内置样例数据（`preview`）写死时用的时区。
    ///
    /// 样例里的「7:00」是一个墙钟时间，不是某个绝对时刻。写和读必须用同一个时区，
    /// 否则同一份样例在不同机器上会解出不同的小时 —— 这类 bug 在开发机上永远看不见，
    /// 只有换时区（例如 CI 跑 UTC）才暴露。
    static let authoringTimeZone = TimeZone(secondsFromGMT: 0)!

    /// 读取样例数据墙钟时间用的日历。不要拿它做任何跟用户当天有关的计算 ——
    /// 那些必须用调用方传进来的日历。
    static let authoringCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = AsterState.authoringTimeZone
        return c
    }()

    static func starter(
        for date: Date = Date(),
        calendar inputCalendar: Calendar = .autoupdatingCurrent
    ) -> AsterState {
        let calendar = inputCalendar
        let startOfDay = calendar.startOfDay(for: date)
        var state = AsterState.preview

        // 样例数据的时间戳是按 UTC 墙钟写死的（见 AsterState.preview）。
        // 取「几点几分」必须用写它时的同一个日历，否则读出来的小时会跟着
        // 运行机器的时区漂移 —— 同一份样例在东八区读出 7:00、在 UTC 读出别的值。
        // 取到时分之后，再用调用方的日历把它落到用户当天，这一步才该用用户时区。
        let authoringCalendar = AsterState.authoringCalendar

        state.timeline = state.timeline.map { event in
            let components = authoringCalendar.dateComponents([.hour, .minute], from: event.timestamp)
            let timestamp = calendar.date(
                bySettingHour: components.hour ?? 0,
                minute: components.minute ?? 0,
                second: 0,
                of: startOfDay
            ) ?? startOfDay

            return TimelineEvent(
                id: event.id,
                timestamp: timestamp,
                kind: event.kind,
                title: event.title,
                subtitle: event.subtitle,
                trailing: event.trailing
            )
        }
        state.timeline.sort { $0.timestamp < $1.timestamp }
        state.mealRecords = state.mealRecords.map { record in
            let components = authoringCalendar.dateComponents(
                [.hour, .minute],
                from: record.timestamp
            )
            return MealRecord(
                id: record.id,
                timestamp: calendar.date(
                    bySettingHour: components.hour ?? 0,
                    minute: components.minute ?? 0,
                    second: 0,
                    of: startOfDay
                ) ?? startOfDay,
                title: record.title,
                calories: record.calories,
                proteinGrams: record.proteinGrams,
                carbohydrateGrams: record.carbohydrateGrams,
                fatGrams: record.fatGrams,
                visibleGroups: record.visibleGroups
            )
        }
        return state
    }

    /// A complete, deterministic account used only when the Debug iOS app is
    /// launched with `--mock-account`. Callers must keep it isolated from
    /// production persistence and clearly label it as synthetic in the UI.
    /// - Parameter sourceName: 这批记录对外显示的数据来源名。
    ///
    ///   默认值带「QA 模拟」前缀，QA 走查时一眼能看出记录不是真的。
    ///   只有拍 App Store 截图时才传别的值——那时候要显示真实用户会看到的来源名。
    ///   真实来源取自 HealthKit 的 `HKSource.name`，连了 Fitbit 的用户看到的就是
    ///   「Fitbit」，所以截图传 "Fitbit" 不是编造，而是还原真实场景。
    ///
    ///   注意来源名必须仍能被 `HealthDataOrigin.isFitbitWriter` 识别（含
    ///   "fitbit" 或 "google health"），否则数据会被当成非 Fitbit 来源处理。
    static func mockAccount(
        for date: Date = Date(),
        calendar inputCalendar: Calendar = .autoupdatingCurrent,
        sourceName: String = L("demo.source.qaFitbit")
    ) -> AsterState {
        let calendar = inputCalendar
        var state = starter(for: date, calendar: calendar)
        let startOfDay = calendar.startOfDay(for: date)
        let previousDay = calendar.date(
            byAdding: .day,
            value: -1,
            to: startOfDay
        ) ?? startOfDay.addingTimeInterval(-24 * 60 * 60)
        let mockBedtime = calendar.date(
            bySettingHour: 23,
            minute: 15,
            second: 0,
            of: previousDay
        ) ?? previousDay
        let mockWakeTime = calendar.date(
            bySettingHour: 7,
            minute: 5,
            second: 0,
            of: startOfDay
        ) ?? startOfDay
        state.healthDetails.sleep = SleepDetailSnapshot(
            bedtime: mockBedtime,
            wakeTime: mockWakeTime,
            stageMinutes: [.core: 250, .deep: 75, .rem: 83],
            reportedAsleepMinutes: 408,
            segments: [],
            qualityScore: 84,
            source: sourceName,
            isLive: false
        )
        state.healthDetails.origin = .demo

        let catalog: [(String, String, Double, String)] = [
            ("active-energy-burned", "activity", 486, "kcal"),
            ("active-minutes", "activity", 74, "min"),
            ("active-zone-minutes", "activity", 42, "min"),
            ("activity-level", "activity", 2, "level"),
            ("altitude", "activity", 38, "m"),
            ("calories-in-heart-rate-zone", "activity", 212, "kcal"),
            ("daily-vo2-max", "activity", 46.2, "ml/kg/min"),
            ("distance", "activity", 6.4, "km"),
            ("exercise", "activity", 32, "min"),
            ("floors", "activity", 12, "floor"),
            ("run-vo2-max", "activity", 47.1, "ml/kg/min"),
            ("sedentary-period", "activity", 3, "period"),
            ("steps", "activity", 8_426, "step"),
            ("swim-lengths-data", "activity", 20, "length"),
            ("time-in-heart-rate-zone", "activity", 38, "min"),
            ("total-calories", "activity", 2_146, "kcal"),
            ("vo2-max", "activity", 46.8, "ml/kg/min"),
            ("blood-glucose", "vitals", 5.1, "mmol/L"),
            ("body-fat", "vitals", 19.8, "%"),
            ("daily-heart-rate-variability", "vitals", 62, "ms"),
            ("daily-heart-rate-zones", "vitals", 5, "zone"),
            ("daily-oxygen-saturation", "vitals", 97, "%"),
            ("daily-respiratory-rate", "vitals", 15.2, "breath/min"),
            ("daily-resting-heart-rate", "vitals", 54, "bpm"),
            ("heart-rate", "vitals", 72, "bpm"),
            ("heart-rate-variability", "vitals", 58, "ms"),
            ("height", "vitals", 169, "cm"),
            ("oxygen-saturation", "vitals", 98, "%"),
            ("respiratory-rate-sleep-summary", "vitals", 14.8, "breath/min"),
            ("weight", "vitals", 68.3, "kg"),
            ("sleep", "sleep", 408, "min"),
            ("food", "nutrition", 36, "item"),
            ("food-measurement-unit", "nutrition", 12, "unit"),
            ("hydration-log", "nutrition", 1_650, "ml"),
            ("nutrition-log", "nutrition", 1_150, "kcal"),
            ("electrocardiogram", "sensitive", 1, "result"),
            ("irregular-rhythm-notification", "sensitive", 0, "notification"),
        ]

        state.googleHealthMetrics = catalog.enumerated().map { index, item in
            GoogleHealthMetricSummary(
                id: item.0,
                title: L("demo.google.\(item.0).title"),
                category: item.1,
                status: .available,
                displayValue: L("demo.google.\(item.0).value"),
                numericValue: item.2,
                unit: item.3,
                period: GoogleHealthPeriod.today.rawValue,
                source: sourceName,
                observedAt: date.addingTimeInterval(Double(-index * 600)),
                detail: L("demo.dataSource.detail"),
                error: nil
            )
        }
        state.googleHealthCoverage = GoogleHealthCoverage(
            catalogTotal: catalog.count,
            modelMapped: catalog.count,
            authorizedTypes: catalog.count,
            availableTypes: catalog.count,
            emptyTypes: 0,
            failedTypes: 0,
            permissionRequiredTypes: 0
        )
        func sedentaryTime(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(
                bySettingHour: hour,
                minute: minute,
                second: 0,
                of: startOfDay
            ) ?? startOfDay
        }
        state.sedentaryPeriods = [
            SedentaryPeriod(
                id: "qa-sedentary-morning",
                startedAt: sedentaryTime(9, 2),
                endedAt: sedentaryTime(9, 35),
                durationMinutes: 33,
                source: sourceName
            ),
            SedentaryPeriod(
                id: "qa-sedentary-lunch",
                startedAt: sedentaryTime(12, 17),
                endedAt: sedentaryTime(13, 36),
                durationMinutes: 79,
                source: sourceName
            ),
            SedentaryPeriod(
                id: "qa-sedentary-afternoon",
                startedAt: sedentaryTime(13, 39),
                endedAt: sedentaryTime(15, 14),
                durationMinutes: 95,
                source: sourceName
            ),
        ]
        // QA 账户也要能看到那条全天曲线，否则这段 UI 只有真连了 Google
        // 才验得了。形状照真实的一天走：夜间低、起床抬升、午后一个活动峰。
        state.heartRateSeries = stride(from: 0, to: 24 * 12, by: 1).compactMap {
            slot in
            let minutesFromMidnight = slot * 5
            guard
                let time = calendar.date(
                    byAdding: .minute,
                    value: minutesFromMidnight,
                    to: startOfDay
                ),
                time <= date
            else {
                return nil
            }
            let hour = Double(minutesFromMidnight) / 60
            let base: Double = switch hour {
            case ..<6.5: 54
            case ..<9: 68
            case ..<13: 76
            case ..<15: 92
            case ..<21: 74
            default: 62
            }
            // 固定的锯齿，不用随机数——QA 截图之间的差异应该来自代码改动，
            // 不是来自每次启动都换一条曲线。
            let wobble = Double((slot * 7) % 11) - 5
            return HeartRateSample(
                beatsPerMinute: base + wobble,
                observedAt: time
            )
        }
        state.healthHistory = (0..<30).map { offset in
            let day = calendar.date(
                byAdding: .day,
                value: offset - 29,
                to: startOfDay
            ) ?? startOfDay
            let asleep = 380 + (offset * 11) % 85
            // 分期按总时长切分，三段相加恒等于总时长，免得模拟数据自相矛盾。
            let deep = Int(Double(asleep) * 0.17) + (offset * 3) % 9
            let rem = Int(Double(asleep) * 0.21) + (offset * 5) % 11
            return DailyHealthRecord(
                date: day,
                sleepMinutes: asleep,
                coreSleepMinutes: asleep - deep - rem,
                deepSleepMinutes: deep,
                remSleepMinutes: rem,
                hrvMilliseconds: 48 + (offset * 7) % 21,
                // 模拟账户扮演的是一块 Apple Watch，口径跟着写成 SDNN，
                // 否则同方法过滤会把整个演示基线判为空。
                hrvMethod: .sdnn,
                restingHeartRate: 52 + (offset * 5) % 10,
                // 夜间最低心率通常比静息心率再低几拍；这里不让它和静息
                // 心率完全同步，否则模拟账号里三路信号永远一起动，看不出
                // 它们是各自独立判定的。
                nightlyLowHeartRate: 47 + (offset * 5) % 10 + offset % 3,
                steps: 5_600 + (offset * 719) % 6_000,
                recoveryScore: 64 + (offset * 9) % 27,
                sources: [sourceName]
            )
        }

        // The headline cards, the recovery score and the recovery explanation
        // must all describe the same day. Deriving them from the last history
        // record keeps every screen consistent instead of letting the bundled
        // display strings drift away from the generated history.
        if let today = state.healthHistory.last {
            state.apply(
                health: LiveHealthSummary(
                    sleepMinutes: today.sleepMinutes,
                    hrvMilliseconds: today.hrvMilliseconds,
                    hrvMethod: today.hrvMethod,
                    restingHeartRate: today.restingHeartRate,
                    steps: today.steps
                ),
                at: today.date,
                source: sourceName,
                calendar: calendar
            )
        }
        state.metrics = state.metrics.map {
            HealthMetric(
                id: $0.id,
                title: $0.title,
                value: $0.value,
                detail: L("metric.detail.mock"),
                samples: $0.samples,
                source: .mock
            )
        }

        _ = try? state.addBodyMeasurement(
            weightKilograms: 68.8,
            heightCentimeters: 169,
            at: calendar.date(byAdding: .day, value: -21, to: date) ?? date
        )
        // 带上腰围，否则功能年龄那边「用最近一次身体测量」的回填在走查里
        // 永远看不见——它只在有腰围＋身高时才出现。
        _ = try? state.addBodyMeasurement(
            weightKilograms: 68.3,
            heightCentimeters: 169,
            waistCentimeters: 79,
            at: date
        )
        state.birthDate = calendar.date(
            from: DateComponents(year: 1990, month: 6, day: 18)
        )
        state.biologicalSex = .male

        // 两次完整的体能自测，隔 70 天。只填一次的话趋势卡在 QA 里永远
        // 是「再测一次就能看到变化」，那张卡等于没法预览。
        let mockFunctionalPanels: [(Int, [FunctionalTest: Double])] = [
            (70, [
                .pushups: 22,
                .gripStrength: 41,
                .reactionTime: 285,
                .oneLegStand: 14,
                .sitAndRise: 7.5,
                .sitAndReach: -2,
                .waistToHeightRatio: 0.49,
            ]),
            (0, [
                .pushups: 30,
                .gripStrength: 44,
                .reactionTime: 268,
                .oneLegStand: 21,
                .sitAndRise: 8.5,
                .sitAndReach: 1,
                .waistToHeightRatio: 0.47,
            ]),
        ]
        for (daysAgo, panel) in mockFunctionalPanels {
            let measuredAt = calendar.date(byAdding: .day, value: -daysAgo, to: date) ?? date
            for (test, value) in panel {
                state.updateFunctionalTest(
                    test,
                    value: value,
                    on: measuredAt,
                    calendar: calendar
                )
            }
        }

        // 两周的心情打卡。没有这一段，「心情 × 身体负荷」那张卡在 QA 里
        // 永远达不到对照门槛，等于没法预览。中间夹几天不记，因为真实用户
        // 本来就会漏——对照逻辑必须在有缺口的数据上也讲得通。
        let mockMoods: [(Int, Int, MoodValence, [MoodFactor])] = [
            (13, 21, .neutral, []),
            (12, 20, .unpleasant, [.work]),
            (11, 22, .pleasant, [.exercise]),
            (9, 19, .veryUnpleasant, [.work, .sleep]),
            (8, 21, .unpleasant, [.sleep]),
            (7, 20, .neutral, []),
            (5, 18, .pleasant, [.relationships]),
            (4, 21, .veryUnpleasant, [.work]),
            (3, 20, .unpleasant, [.body]),
            (2, 22, .neutral, []),
            (1, 20, .pleasant, [.exercise]),
            (0, 9, .neutral, []),
        ]
        for (offset, hour, valence, factors) in mockMoods {
            guard
                let day = calendar.date(byAdding: .day, value: -offset, to: date),
                let recordedAt = calendar.date(
                    bySettingHour: hour,
                    minute: 0,
                    second: 0,
                    of: day
                )
            else {
                continue
            }
            state.addMoodCheckIn(
                MoodCheckIn(
                    recordedAt: recordedAt,
                    valence: valence,
                    factors: factors
                )
            )
        }
        return state
    }

    static var preview: AsterState {
        // 日历的时区必须跟下面 base 的 UTC 对齐。
        // 之前这里是未钉时区的日历（跟随运行机器），而 base 显式钉在 UTC，
        // 于是 time() 设出来的绝对时刻会随机器时区整体平移，
        // 下游按墙钟小时读回来就不一致了。样例数据必须是确定的。
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = AsterState.authoringTimeZone
        let base = calendar.date(
            from: DateComponents(
                calendar: calendar,
                timeZone: AsterState.authoringTimeZone,
                year: 2026,
                month: 5,
                day: 1
            )
        ) ?? Date(timeIntervalSince1970: 1_778_112_000)

        func time(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
        }

        return AsterState(
            recovery: RecoverySnapshot(
                score: 84,
                status: L("recovery.status.focus"),
                deltaFromYesterday: 12,
                statusKey: "recovery.status.focus"
            ),
            metrics: [
                HealthMetric(
                    id: .sleep,
                    title: L("metric.sleep.title"),
                    value: L("demo.metric.sleepValue"),
                    detail: L("demo.metric.good"),
                    samples: [0.2, 0.35, 0.5, 0.4, 0.72, 0.55, 0.38, 0.6, 0.8, 0.45]
                ),
                HealthMetric(
                    id: .hrv,
                    title: L("metricKind.hrv.title"),
                    value: L("demo.metric.hrvValue"),
                    detail: L("demo.metric.baseline"),
                    samples: [0.35, 0.3, 0.48, 0.42, 0.61, 0.38, 0.55, 0.72, 0.5, 0.63]
                ),
                HealthMetric(
                    id: .activeEnergy,
                    title: L("metricKind.activeEnergy.title"),
                    value: L("demo.metric.activeEnergyValue"),
                    detail: L("demo.metric.activeEnergyDetail"),
                    samples: [0.18, 0.28, 0.36, 0.24, 0.45, 0.3, 0.4, 0.26, 0.38, 0.32]
                ),
                HealthMetric(
                    id: .steps,
                    title: L("metric.steps.title"),
                    value: "8,426",
                    detail: L("demo.metric.stepsGoal"),
                    samples: [0.12, 0.24, 0.28, 0.42, 0.35, 0.58, 0.52, 0.72, 0.84, 0.62]
                ),
            ],
            currentMeal: MealDraft(
                title: L("demo.meal.dinner"),
                items: [
                    MealItem(
                        name: L("demo.food.salmonRice"),
                        quantity: 1,
                        unit: L("meal.unit.serving"),
                        caloriesPerUnit: 650,
                        confidence: 0.86
                    ),
                    MealItem(
                        name: L("demo.food.misoSoup"),
                        quantity: 1,
                        unit: L("meal.unit.cup"),
                        caloriesPerUnit: 80,
                        confidence: 0.92
                    ),
                    MealItem(
                        name: L("demo.food.greenTea"),
                        quantity: 1,
                        unit: L("meal.unit.cup"),
                        caloriesPerUnit: 0,
                        confidence: 0.97
                    ),
                ]
            ),
            timeline: [
                TimelineEvent(
                    // 与下方 mealRecords 里的早餐保持同一时间，避免两页显示矛盾。
                    timestamp: time(7, 58),
                    kind: .meal,
                    title: L("demo.meal.breakfast"),
                    subtitle: L("demo.food.latteSandwich"),
                    trailing: "420 kcal"
                ),
                TimelineEvent(
                    timestamp: time(10, 0),
                    kind: .calendar,
                    title: L("demo.calendar.threeMeetings"),
                    subtitle: "10:00–12:00"
                ),
                TimelineEvent(
                    timestamp: time(13, 14),
                    kind: .meal,
                    title: L("demo.meal.lunch"),
                    subtitle: L("demo.food.salmonRice"),
                    trailing: "730 kcal"
                ),
                TimelineEvent(
                    timestamp: time(16, 30),
                    kind: .movement,
                    title: L("demo.timeline.walk"),
                    subtitle: L("demo.timeline.agentSuggestion")
                ),
                TimelineEvent(
                    timestamp: time(21, 30),
                    kind: .caffeine,
                    title: L("demo.timeline.eveningCoffee"),
                    subtitle: L("demo.timeline.decaf"),
                    trailing: L("demo.timeline.caffeine", "5")
                ),
            ],
            healthDetails: .preview,
            mealRecords: [
                MealRecord(
                    timestamp: time(7, 58),
                    title: L("demo.meal.breakfast"),
                    calories: 420,
                    proteinGrams: 22,
                    carbohydrateGrams: 48,
                    fatGrams: 14
                ),
                MealRecord(
                    timestamp: time(13, 14),
                    title: L("demo.meal.lunch"),
                    calories: 730,
                    proteinGrams: 42,
                    carbohydrateGrams: 76,
                    fatGrams: 24
                ),
            ]
        )
    }
}
