import Foundation

// Mini-Pi：有界洞察管线。
//
// 不是开放的 Agent Loop——流程固定为
// Observe(事件) → Retrieve(上下文) → Detect(规则) → Compose(模板)
// → Validate(校验) → Deliver(频控)，单次触发最多产出一张卡。
// 规则层先产 facts，文案层只能改写这些 facts，不能新增数字或因果；
// 所以每张卡都能回溯到具体证据，模型（未来接入时）也编造不出趋势。

// MARK: - 领域事件

public enum DomainEventKind: String, Codable, CaseIterable, Sendable {
    case appSessionStarted
    case moodCheckInLogged
    case mealLogged
    case workoutCompleted
    case breathingSessionCompleted
    case coachQuestionAsked
    case manualDataEntry
}

public struct DomainEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let kind: DomainEventKind
    public let occurredAt: Date
    /// 结构化事实，全部字符串。事件不做业务判断，判断留给规则层。
    public let facts: [String: String]

    public init(
        id: UUID = UUID(),
        kind: DomainEventKind,
        occurredAt: Date = Date(),
        facts: [String: String] = [:]
    ) {
        self.id = id
        self.kind = kind
        self.occurredAt = occurredAt
        self.facts = facts
    }
}

public struct AgentEventLog: Codable, Equatable, Sendable {
    public static let entryLimit = 400
    public static let retentionDays = 30

    public private(set) var entries: [DomainEvent]

    public init(entries: [DomainEvent] = []) {
        self.entries = entries.sorted { $0.occurredAt < $1.occurredAt }
    }

    public mutating func record(_ event: DomainEvent, now: Date = Date()) {
        entries.append(event)
        entries.sort { $0.occurredAt < $1.occurredAt }
        let cutoff = now.addingTimeInterval(
            -TimeInterval(Self.retentionDays) * 24 * 60 * 60
        )
        entries.removeAll { $0.occurredAt < cutoff }
        if entries.count > Self.entryLimit {
            entries.removeFirst(entries.count - Self.entryLimit)
        }
    }

    public func events(ofKind kind: DomainEventKind, since: Date) -> [DomainEvent] {
        entries.filter { $0.kind == kind && $0.occurredAt >= since }
    }

    /// 事件落在多少个不同的自然日里。「这周打开了几天」看的是天数不是次数，
    /// 一天狂开十次不该被当成七天的习惯。
    public func distinctDays(
        ofKind kind: DomainEventKind,
        since: Date,
        calendar: Calendar
    ) -> Int {
        Set(
            events(ofKind: kind, since: since)
                .map { calendar.startOfDay(for: $0.occurredAt) }
        ).count
    }
}

// MARK: - 规则层

public struct AgentRuleContext: Sendable {
    public let events: AgentEventLog
    public let moodCheckIns: [MoodCheckIn]
    public let reminderInbox: ReminderInbox
    /// 近 7 天的运动次数由调用方从 state 算好传进来：同步来的锻炼
    /// 不产事件，只看事件会把有在动的人误判成没动。
    public let recentWorkoutCount: Int
    /// 可比性规则要看逐条观测的来源与口径，所以要的是记录本身，
    /// 不是已经被压成单值的那一层。
    public let healthHistory: [DailyHealthRecord]
    public let now: Date
    public let calendar: Calendar

    public init(
        events: AgentEventLog,
        moodCheckIns: [MoodCheckIn],
        reminderInbox: ReminderInbox,
        recentWorkoutCount: Int,
        healthHistory: [DailyHealthRecord] = [],
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) {
        self.events = events
        self.moodCheckIns = moodCheckIns
        self.reminderInbox = reminderInbox
        self.recentWorkoutCount = recentWorkoutCount
        self.healthHistory = healthHistory
        self.now = now
        self.calendar = calendar
    }
}

public enum AgentCandidateKind: String, Codable, Sendable {
    case insight
    case question
}

public struct AgentInsightCandidate: Equatable, Sendable {
    public let ruleID: String
    public let kind: AgentCandidateKind
    public let confidence: Double
    /// 规则算出来的事实。文案里出现的每个数字都必须能在这里找到。
    public let facts: [String: String]
    /// 证据引用：事件 id、提醒 id 或聚合说明。给调试页和验收用。
    public let evidenceRefs: [String]
    /// 这条建议对应哪一屏。有值时卡片可点，点了直接落到能做这件事的地方——
    /// 建议"从 5 分钟呼吸开始"却要用户自己去翻，等于没建议。
    public let destination: AgentActionDestination?
    public let dedupKey: String
    /// Compiled skill that produced this candidate. Nil is accepted for legacy
    /// direct rule tests; the shipping pipeline always fills it.
    public let skillID: String?
    public let actionToolCall: AgentToolCall?

    public init(
        ruleID: String,
        kind: AgentCandidateKind,
        confidence: Double,
        facts: [String: String],
        evidenceRefs: [String],
        destination: AgentActionDestination? = nil,
        dedupKey: String,
        skillID: String? = nil,
        actionToolCall: AgentToolCall? = nil
    ) {
        self.ruleID = ruleID
        self.kind = kind
        self.confidence = confidence
        self.facts = facts
        self.evidenceRefs = evidenceRefs
        self.destination = destination
        self.dedupKey = dedupKey
        self.skillID = skillID
        self.actionToolCall = actionToolCall
    }

    func withSkillProvenance(
        skillID: String,
        actionToolCall: AgentToolCall?
    ) -> AgentInsightCandidate {
        AgentInsightCandidate(
            ruleID: ruleID,
            kind: kind,
            confidence: confidence,
            facts: facts,
            evidenceRefs: evidenceRefs,
            destination: destination,
            dedupKey: dedupKey,
            skillID: skillID,
            actionToolCall: actionToolCall
        )
    }
}

public enum AgentRuleEngine {
    public static let ruleFatigueID = "R-FAT-01"
    public static let ruleMoodStreakID = "R-MOOD-01"
    public static let ruleActivityGapID = "R-ACT-GAP-01"
    public static let ruleHRVMultiSourceID = "R-HRV-MULTI-01"
    public static let ruleHRVSourceChangeID = "R-HRV-SRC-01"

    static let windowDays = 7
    static let fatigueThreshold = 3
    static let moodStreakThreshold = 3
    static let activeDaysThreshold = 3

    /// 规则按固定顺序全部评估，排序交给管线。规则之间互不知情，
    /// 「同类洞察别连着发」是投递策略的事，不在这里显式协调。
    public static func evaluate(_ context: AgentRuleContext) -> [AgentInsightCandidate] {
        [
            evaluateReminderFatigue(context),
            evaluateMoodStreak(context),
            evaluateActivityGap(context),
            evaluateHRVMultiSource(context),
            evaluateHRVSourceChange(context),
        ].compactMap { $0 }
    }

    /// R-HRV-MULTI-01（高频，日常）：同一天出现多条来源的 HRV。
    ///
    /// 这是多源用户每天都会碰到的那件事，也是 T1 之后兼容投影归 nil、
    /// 首页少一个数字的正确出口：不选赢家，把两条并排放出来，说清楚
    /// 它们为什么不一样。「臂带 RMSSD 44ms 与 Apple SDNN 65ms 是不同
    /// 统计量，不构成矛盾，各自与各自的基线比。」
    static func evaluateHRVMultiSource(
        _ context: AgentRuleContext
    ) -> AgentInsightCandidate? {
        guard
            let today = context.healthHistory.last(where: {
                context.calendar.isDate($0.date, inSameDayAs: context.now)
            }),
            today.hrvObservations.count >= 2
        else { return nil }

        let tracks = Comparability.tracks(today.hrvObservations)
        // 同口径同来源的重复同步不构成"多源"，那只是同一条读了两次。
        guard
            let first = today.hrvObservations.first,
            today.hrvObservations.contains(where: {
                Comparability.verdict(first, $0) != .comparable
            })
        else { return nil }

        // 卡上出现的是人看得懂的名字，存的是稳定 id——两者在这里换手。
        let readings = today.hrvObservations
            .map {
                "\(HealthSourceID.displayName($0.source)) "
                    + "\($0.method.rawValue.uppercased()) \($0.value)ms"
            }
            .joined(separator: " / ")
        let verdict = tracks.count > 1
            ? Comparability.Reason.differentStatistic
            : Comparability.Reason.differentSource
        return AgentInsightCandidate(
            ruleID: ruleHRVMultiSourceID,
            kind: .insight,
            confidence: 0.8,
            facts: [
                "readings": readings,
                "trackCount": "\(tracks.count)",
                "sourceCount": "\(Set(today.hrvObservations.map(\.source)).count)",
                "reason": verdict.rawValue,
                "citation": verdict.citation,
            ],
            evidenceRefs: today.hrvObservations.map {
                $0.rawEnvelopeID ?? "observation:\($0.source):\($0.method.rawValue)"
            },
            dedupKey: "\(ruleHRVMultiSourceID):\(context.calendar.startOfDay(for: context.now).timeIntervalSince1970)"
        )
    }

    /// R-HRV-SRC-01（低频，换设备时刻）：同一口径下来源变了。
    ///
    /// 说的是"基线要重新学"，不是"新设备更准"。没有重叠佩戴校准，
    /// 断言哪个是真相就是编。
    static func evaluateHRVSourceChange(
        _ context: AgentRuleContext
    ) -> AgentInsightCandidate? {
        // 只看最近有观测的两天，避免翻旧账：换源是个时刻，不是个状态。
        let recent = context.healthHistory
            .filter { !$0.hrvObservations.isEmpty }
            .suffix(2)
        guard
            recent.count == 2,
            let previous = recent.first?.hrvObservations,
            let latest = recent.last?.hrvObservations,
            // 同日多源那件事归上一条规则管，这里只管"昨天一条、今天另一条"
            previous.count == 1, latest.count == 1,
            let before = previous.first, let after = latest.first,
            case .comparableWithCaution(reason: .differentSource) =
                Comparability.verdict(before, after)
        else { return nil }

        return AgentInsightCandidate(
            ruleID: ruleHRVSourceChangeID,
            kind: .insight,
            confidence: 0.75,
            facts: [
                "previousSource": before.source,
                "currentSource": after.source,
                "method": after.method.rawValue.uppercased(),
                "citation": Comparability.Reason.differentSource.citation,
            ],
            evidenceRefs: [before, after].map {
                $0.rawEnvelopeID ?? "observation:\($0.source):\($0.method.rawValue)"
            },
            dedupKey: "\(ruleHRVSourceChangeID):\(before.source)->\(after.source)"
        )
    }

    /// R-FAT-01：近 7 天发了 ≥3 条提醒且一条没读。继续按原频率发
    /// 只会换来关通知，先问一句比装作没看见诚实。
    static func evaluateReminderFatigue(_ context: AgentRuleContext) -> AgentInsightCandidate? {
        let since = context.now.addingTimeInterval(-TimeInterval(windowDays) * 24 * 60 * 60)
        let recent = context.reminderInbox.entries.filter { $0.deliveredAt >= since }
        guard recent.count >= fatigueThreshold, recent.allSatisfy({ !$0.isRead }) else {
            return nil
        }
        return AgentInsightCandidate(
            ruleID: ruleFatigueID,
            kind: .question,
            confidence: 0.85,
            facts: [
                "deliveredCount": "\(recent.count)",
                "windowDays": "\(windowDays)",
            ],
            evidenceRefs: recent.map { "reminder:\($0.id)" },
            dedupKey: ruleFatigueID
        )
    }

    /// R-MOOD-01：连续 ≥3 个自然日都有「不愉快」打卡。只陈述连续性，
    /// 不猜原因——原因该由用户看对照后自己说。
    static func evaluateMoodStreak(_ context: AgentRuleContext) -> AgentInsightCandidate? {
        let calendar = context.calendar
        // 按自然日聚合：某天只要有一条不愉快打卡就算「不舒服的一天」。
        let unpleasantDays = Set(
            context.moodCheckIns
                .filter { $0.valence.isUnpleasant }
                .map { calendar.startOfDay(for: $0.recordedAt) }
        )
        guard !unpleasantDays.isEmpty else { return nil }

        // 从最近一天往回数连续段。连续段必须挨着现在（今天或昨天），
        // 上个月的一段低谷不该今天才提。
        guard let latest = unpleasantDays.max() else { return nil }
        let today = calendar.startOfDay(for: context.now)
        guard let dayGap = calendar.dateComponents([.day], from: latest, to: today).day,
              dayGap <= 1 else {
            return nil
        }
        var streak = 0
        var cursor = latest
        while unpleasantDays.contains(cursor) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else {
                break
            }
            cursor = previous
        }
        guard streak >= moodStreakThreshold else { return nil }

        let streakStart = calendar.date(byAdding: .day, value: -(streak - 1), to: latest) ?? latest
        let evidence = context.moodCheckIns
            .filter {
                $0.valence.isUnpleasant
                    && calendar.startOfDay(for: $0.recordedAt) >= streakStart
            }
            .map { "moodCheckIn:\($0.id.uuidString)" }
        return AgentInsightCandidate(
            ruleID: ruleMoodStreakID,
            kind: .insight,
            confidence: 0.8,
            facts: ["streakDays": "\(streak)"],
            evidenceRefs: evidence,
            dedupKey: ruleMoodStreakID
        )
    }

    /// R-ACT-GAP-01：近 7 天打开 App ≥3 天，却没有任何运动或呼吸练习。
    /// 人明明在场，缺的只是一个够小的起点。
    static func evaluateActivityGap(_ context: AgentRuleContext) -> AgentInsightCandidate? {
        let since = context.now.addingTimeInterval(-TimeInterval(windowDays) * 24 * 60 * 60)
        let activeDays = context.events.distinctDays(
            ofKind: .appSessionStarted,
            since: since,
            calendar: context.calendar
        )
        guard activeDays >= activeDaysThreshold else { return nil }
        let workoutEvents = context.events.events(ofKind: .workoutCompleted, since: since)
        let breathingEvents = context.events.events(ofKind: .breathingSessionCompleted, since: since)
        guard workoutEvents.isEmpty, breathingEvents.isEmpty,
              context.recentWorkoutCount == 0 else {
            return nil
        }
        return AgentInsightCandidate(
            ruleID: ruleActivityGapID,
            kind: .question,
            confidence: 0.7,
            facts: [
                "activeDays": "\(activeDays)",
                "windowDays": "\(windowDays)",
                "suggestionMinutes": "5",
            ],
            evidenceRefs: ["events:appSessionStarted:\(activeDays)d", "workouts:7d:0"],
            // 这张卡的建议和 action 文案都是"开始呼吸练习"，落点必须一致：
            // 点了跳去运动页，等于按钮写 A 做 B。
            destination: .breathingSession,
            dedupKey: ruleActivityGapID
        )
    }
}

// MARK: - 文案层（模板）

/// 卡片建议的落点。规则知道自己在建议什么，所以由规则给出；
/// 模型生成的洞察没有这个字段——它不该替用户决定跳去哪一屏。
public enum AgentActionDestination: String, Codable, Equatable, Sendable {
    case breathingSession
    case workout
    case mealLog
}

public struct AgentInsightDraft: Equatable, Sendable {
    public let title: String
    public let body: String
    public let actionLabel: String?
}

/// V1 默认走模板：规则保证证据，模板保证不越权。模型接进来时
/// 也只是替换这一层，前后各层一行不改。
public enum AgentTemplateComposer {
    public static func compose(_ candidate: AgentInsightCandidate) -> AgentInsightDraft? {
        compose(ruleID: candidate.ruleID, facts: candidate.facts)
    }

    /// 按 ruleID + facts 拼文案。`language` 传 nil 时跟随 App 当前语言——
    /// 卡片显示时走这里重拼，切语言后旧卡也会跟着换，不回放存储的快照。
    public static func compose(
        ruleID: String,
        facts: [String: String],
        language: AppLanguage? = nil
    ) -> AgentInsightDraft? {
        func text(_ key: String, _ arguments: String...) -> String {
            let format = language.map { L(key, language: $0) } ?? L(key)
            guard !arguments.isEmpty else { return format }
            return String(format: format, arguments: arguments)
        }
        switch ruleID {
        case AgentRuleEngine.ruleFatigueID:
            guard let count = facts["deliveredCount"],
                  let window = facts["windowDays"] else { return nil }
            return AgentInsightDraft(
                title: text("agent.rule.fatigue.title"),
                body: text("agent.rule.fatigue.body", window, count),
                actionLabel: text("agent.rule.fatigue.action")
            )
        case AgentRuleEngine.ruleMoodStreakID:
            guard let streak = facts["streakDays"] else { return nil }
            return AgentInsightDraft(
                title: text("agent.rule.moodStreak.title"),
                body: text("agent.rule.moodStreak.body", streak),
                actionLabel: text("agent.rule.moodStreak.action")
            )
        case AgentRuleEngine.ruleActivityGapID:
            guard let active = facts["activeDays"],
                  let window = facts["windowDays"],
                  let minutes = facts["suggestionMinutes"] else { return nil }
            return AgentInsightDraft(
                title: text("agent.rule.activityGap.title"),
                body: text("agent.rule.activityGap.body", window, active, minutes),
                actionLabel: text("agent.rule.activityGap.action")
            )
        case AgentRuleEngine.ruleHRVMultiSourceID:
            guard let readings = facts["readings"] else { return nil }
            // 两条文案的区别只在"为什么不一样"：口径不同 vs 设备不同。
            // 都不给结论，都不选赢家。
            let isDifferentStatistic =
                facts["reason"] == Comparability.Reason.differentStatistic.rawValue
            return AgentInsightDraft(
                title: text("agent.rule.hrvMultiSource.title"),
                body: text(
                    isDifferentStatistic
                        ? "agent.rule.hrvMultiSource.body.method"
                        : "agent.rule.hrvMultiSource.body.source",
                    readings
                ),
                actionLabel: nil
            )
        case AgentRuleEngine.ruleHRVSourceChangeID:
            guard let previous = facts["previousSource"],
                  let current = facts["currentSource"],
                  let method = facts["method"] else { return nil }
            // facts 里装的是稳定 id，渲染时换成显示名——用户不该看见 aster-band。
            return AgentInsightDraft(
                title: text("agent.rule.hrvSourceChange.title"),
                body: text(
                    "agent.rule.hrvSourceChange.body",
                    HealthSourceID.displayName(previous),
                    HealthSourceID.displayName(current),
                    method
                ),
                actionLabel: nil
            )
        default:
            return nil
        }
    }
}

// MARK: - 校验层

public enum AgentInsightValidator {
    /// 评判人格、制造焦虑的说法一律不出门，不管是谁写的。
    static let bannedPhrases = [
        "你应该坚持", "偷懒", "很差", "太差", "不自律", "不够努力",
    ]
    static let titleCharacterLimit = 20
    static let bodyCharacterLimit = 120

    /// 正文里的每个数字都必须能在 facts 里找到出处。模板层看似不会
    /// 编数字，但这条校验防的是将来接模型的那天——现在就把闸装好。
    public static func validate(
        _ draft: AgentInsightDraft,
        candidate: AgentInsightCandidate
    ) -> Bool {
        guard draft.title.count <= titleCharacterLimit,
              draft.body.count <= bodyCharacterLimit else {
            return false
        }
        let combined = draft.title + draft.body + (draft.actionLabel ?? "")
        for phrase in bannedPhrases where combined.contains(phrase) {
            return false
        }
        let allowedNumbers = Set(candidate.facts.values)
        for number in numbers(in: draft.body) where !allowedNumbers.contains(number) {
            return false
        }
        return true
    }

    /// 只认阿拉伯数字。「一条都没点开」里的「一」是措辞不是数据主张，
    /// `Character.isNumber` 会把中文数词也抓进来，那样正常文案全过不了。
    static func numbers(in text: String) -> [String] {
        var results: [String] = []
        var current = ""
        for character in text {
            if character.isASCII, character.isWholeNumber {
                current.append(character)
            } else if !current.isEmpty {
                results.append(current)
                current = ""
            }
        }
        if !current.isEmpty { results.append(current) }
        return results
    }
}

// MARK: - 投递层

public struct AgentDeliveryLedger: Codable, Equatable, Sendable {
    /// dedupKey → 最近一次投递时间。台账只记「发过什么」，
    /// 不记正文——正文在卡片里，删卡不影响频控。
    public private(set) var lastDelivery: [String: Date]

    public init(lastDelivery: [String: Date] = [:]) {
        self.lastDelivery = lastDelivery
    }

    public mutating func recordDelivery(key: String, at date: Date) {
        lastDelivery[key] = date
    }

    public func lastDelivery(for key: String) -> Date? {
        lastDelivery[key]
    }

    public func deliveredCount(on day: Date, calendar: Calendar) -> Int {
        let target = calendar.startOfDay(for: day)
        return lastDelivery.values.count {
            calendar.startOfDay(for: $0) == target
        }
    }
}

public enum AgentDeliveryPolicy {
    /// 每天最多一张卡。洞察是配菜，不是推送 KPI。
    public static let dailyLimit = 1

    /// 同一条规则的冷却天数。回答过的问题不用天天问。
    public static func cooldownDays(forRule ruleID: String) -> Int {
        switch ruleID {
        case AgentRuleEngine.ruleMoodStreakID: 5
        default: 7
        }
    }

    public static func admits(
        _ candidate: AgentInsightCandidate,
        ledger: AgentDeliveryLedger,
        now: Date,
        calendar: Calendar
    ) -> Bool {
        if ledger.deliveredCount(on: now, calendar: calendar) >= dailyLimit {
            return false
        }
        if let last = ledger.lastDelivery(for: candidate.dedupKey) {
            let cooldown = TimeInterval(cooldownDays(forRule: candidate.ruleID)) * 24 * 60 * 60
            if now.timeIntervalSince(last) < cooldown {
                return false
            }
        }
        return true
    }
}

// MARK: - 产物与管线

public struct DeliveredAgentCard: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let ruleID: String
    public let kind: AgentCandidateKind
    public let title: String
    public let body: String
    public let actionLabel: String?
    /// 留着 facts 是为了显示时按当前语言重拼。存下的 title/body 只是
    /// 生成那一刻的快照，语言切换后不该继续念旧稿。
    public let facts: [String: String]
    public let confidence: Double
    public let evidenceRefs: [String]
    public let createdAt: Date
    public let skillID: String
    public let actionToolCall: AgentToolCall?

    public init(
        id: UUID = UUID(),
        ruleID: String,
        kind: AgentCandidateKind,
        title: String,
        body: String,
        actionLabel: String?,
        facts: [String: String] = [:],
        confidence: Double,
        evidenceRefs: [String],
        createdAt: Date,
        skillID: String = "mini-pi.legacy",
        actionToolCall: AgentToolCall? = nil
    ) {
        self.id = id
        self.ruleID = ruleID
        self.kind = kind
        self.title = title
        self.body = body
        self.actionLabel = actionLabel
        self.facts = facts
        self.confidence = confidence
        self.evidenceRefs = evidenceRefs
        self.createdAt = createdAt
        self.skillID = skillID
        self.actionToolCall = actionToolCall
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        ruleID = try container.decode(String.self, forKey: .ruleID)
        kind = try container.decode(AgentCandidateKind.self, forKey: .kind)
        title = try container.decode(String.self, forKey: .title)
        body = try container.decode(String.self, forKey: .body)
        actionLabel = try container.decodeIfPresent(String.self, forKey: .actionLabel)
        // 旧卡没有 facts：重拼不了就回落到存下的快照，不算错误。
        facts = try container.decodeIfPresent(
            [String: String].self, forKey: .facts
        ) ?? [:]
        confidence = try container.decode(Double.self, forKey: .confidence)
        evidenceRefs = try container.decode([String].self, forKey: .evidenceRefs)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        let fallback = AgentSkillRegistry.builtInDefinition(forRuleID: ruleID)
        skillID = try container.decodeIfPresent(String.self, forKey: .skillID)
            ?? fallback?.manifest.id
            ?? "mini-pi.legacy"
        actionToolCall = try container.decodeIfPresent(
            AgentToolCall.self, forKey: .actionToolCall
        ) ?? fallback?.actionTool.map { AgentToolCall(toolID: $0) }
    }

    /// 显示入口：优先按当前语言重拼，facts 不全（旧卡）才用快照。
    public func displayDraft(language: AppLanguage? = nil) -> AgentInsightDraft {
        AgentTemplateComposer.compose(ruleID: ruleID, facts: facts, language: language)
            ?? AgentInsightDraft(title: title, body: body, actionLabel: actionLabel)
    }
}

public enum AgentInsightPipeline {
    public struct Outcome: Equatable, Sendable {
        public let cards: [DeliveredAgentCard]
        public let ledger: AgentDeliveryLedger
        public let auditEntries: [AgentToolAuditEntry]
    }

    /// 固定链，纯函数：同样的输入永远给同样的卡。失败（模板缺字段、
    /// 校验不过、频控拦下）都是静默跳过——洞察缺席比出错的洞察便宜。
    public static func run(
        context: AgentRuleContext,
        ledger: AgentDeliveryLedger
    ) -> Outcome {
        var ledger = ledger
        var cards: [DeliveredAgentCard] = []
        guard let skillOutput = try? AgentSkillRunner.runBuiltInSkills(context: context) else {
            return Outcome(cards: [], ledger: ledger, auditEntries: [])
        }
        let candidates = skillOutput.candidates
            .sorted { $0.confidence > $1.confidence }
        for candidate in candidates {
            guard AgentDeliveryPolicy.admits(
                candidate,
                ledger: ledger,
                now: context.now,
                calendar: context.calendar
            ) else { continue }
            guard let draft = AgentTemplateComposer.compose(candidate),
                  AgentInsightValidator.validate(draft, candidate: candidate) else {
                continue
            }
            cards.append(
                DeliveredAgentCard(
                    ruleID: candidate.ruleID,
                    kind: candidate.kind,
                    title: draft.title,
                    body: draft.body,
                    actionLabel: draft.actionLabel,
                    facts: candidate.facts,
                    confidence: candidate.confidence,
                    evidenceRefs: candidate.evidenceRefs,
                    createdAt: context.now,
                    skillID: candidate.skillID ?? "mini-pi.legacy",
                    actionToolCall: candidate.actionToolCall
                )
            )
            ledger.recordDelivery(key: candidate.dedupKey, at: context.now)
        }
        return Outcome(
            cards: cards,
            ledger: ledger,
            auditEntries: skillOutput.auditEntries
        )
    }
}
