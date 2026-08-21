import Foundation

/// 已经发出去的一条提醒在本机留下的记录。
///
/// 通知本身是一次性的：用户在锁屏上划掉，或者手机在口袋里响了一声，
/// 这条提醒就再也找不回来了。首页的铃铛要能回答「刚才那条说了什么」，
/// 就必须有这份本机记录。
///
/// 记录里存的是当时真的发出去的那段文字，不是事后重新算一遍的结论——
/// 重新算出来的数字和用户当时看到的对不上，比不显示更糟。
public struct DeliveredReminder: Identifiable, Codable, Equatable, Sendable {
    /// 这段文案是谁写的。界面上必须标出来：本机规则拼的一句话和
    /// 发到云端模型换回来的一句话，用户有权知道区别。
    public enum CopyOrigin: String, Codable, Sendable {
        /// 完全由本机规则和本机读数拼成。
        case localRule
        /// 本机结论 + 当天那次 AI 分析里的一条行动建议。
        case agentAssisted
    }

    public let id: String
    /// 对应的通知请求标识，用来和系统通知中心里的记录去重。
    public let requestIdentifier: String
    public let kind: WellnessReminderKind
    public let title: String
    public let body: String
    public let deliveredAt: Date
    public let origin: CopyOrigin
    /// `agentAssisted` 时是模型服务商名称；`localRule` 时为 nil。
    public let providerLabel: String?
    public var readAt: Date?

    public init(
        requestIdentifier: String,
        kind: WellnessReminderKind,
        title: String,
        body: String,
        deliveredAt: Date,
        origin: CopyOrigin = .localRule,
        providerLabel: String? = nil,
        readAt: Date? = nil
    ) {
        self.requestIdentifier = requestIdentifier
        self.kind = kind
        self.title = title
        self.body = body
        self.deliveredAt = deliveredAt
        self.origin = origin
        self.providerLabel = origin == .agentAssisted ? providerLabel : nil
        self.readAt = readAt
        // 喝水这类重复提醒每天用同一个请求标识，只有送达时间能区分它们。
        id = "\(requestIdentifier)#\(Int(deliveredAt.timeIntervalSince1970))"
    }

    public var isRead: Bool {
        readAt != nil
    }

    /// 卡片角上那行来源说明。
    public var originLabel: String {
        switch origin {
        case .localRule:
            L("reminder.origin.localRule")
        case .agentAssisted:
            if let providerLabel, !providerLabel.isEmpty {
                L("reminder.origin.agentAssistedWithProvider", providerLabel)
            } else {
                L("reminder.origin.agentAssistedCloud")
            }
        }
    }
}

/// 从本机卡片进入教练时展示的上下文。`detail` 只在本机显示；真正预填进
/// 输入框的是不含健康读数的 `suggestedPrompt`，发送仍由用户确认。
public struct CoachLaunchContext: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let suggestedPrompt: String
    /// 打开教练页时想请求哪些数据。只决定授权卡的**预勾选**，
    /// 发送与否仍然是用户按"仅授权这一次"那一下。
    public let requestedCapabilities: Set<AIDataCapabilityID>

    public init(
        id: String,
        title: String,
        detail: String,
        suggestedPrompt: String,
        requestedCapabilities: Set<AIDataCapabilityID> = []
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.suggestedPrompt = suggestedPrompt
        self.requestedCapabilities = requestedCapabilities
    }

    public static func reminder(_ reminder: DeliveredReminder) -> Self {
        Self(
            id: "reminder:\(reminder.id)",
            title: reminder.title,
            detail: reminder.body,
            suggestedPrompt: L(
                "coach.context.reminderPrompt",
                reminder.kind.displayName
            )
        )
    }

    public static func exerciseReadiness(_ assessment: ExerciseReadinessAssessment) -> Self {
        Self(
            id: "exercise-readiness",
            title: L("coach.context.exerciseTitle"),
            detail: ([assessment.guidance] + assessment.evidence.prefix(2))
                .joined(separator: "\n"),
            suggestedPrompt: L(
                "coach.context.exercisePrompt",
                assessment.level.title,
                assessment.guidance
            )
        )
    }

    public static func dailyLoad(_ assessment: DailyLoadAssessment) -> Self {
        Self(
            id: "daily-load",
            title: L("coach.context.dailyLoadTitle"),
            detail: [assessment.level.title, assessment.detail]
                .joined(separator: "\n"),
            suggestedPrompt: L(
                "coach.context.dailyLoadPrompt",
                assessment.level.title
            )
        )
    }

    public static func mood(_ digest: MoodCheckInDigest) -> Self {
        Self(
            id: "mood",
            title: L("coach.context.moodTitle"),
            detail: [digest.title, digest.detail].joined(separator: "\n"),
            suggestedPrompt: L("coach.context.moodPrompt", digest.title)
        )
    }

    public static func moodLoad(_ overlap: MoodLoadOverlap) -> Self {
        Self(
            id: "mood-load",
            title: L("coach.context.moodLoadTitle"),
            detail: [overlap.title, overlap.detail, overlap.caveat]
                .joined(separator: "\n"),
            suggestedPrompt: L("coach.context.moodLoadPrompt", overlap.title)
        )
    }

    public static func sedentary(_ summary: SedentaryDaySummary?) -> Self {
        Self(
            id: "sedentary",
            title: L("coach.context.sedentaryTitle"),
            detail: summary.map {
                L(
                    "coach.context.sedentaryDetail",
                    $0.totalMinutes,
                    $0.periods.count
                )
            } ?? L("coach.context.sedentaryNoDetail"),
            suggestedPrompt: L("coach.context.sedentaryPrompt")
        )
    }

    public static func insightFollowUp(question: String, reply: String) -> Self {
        let cleanQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanReply = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(
            id: "insight-follow-up",
            title: L("coach.context.insightTitle"),
            detail: [cleanQuestion, cleanReply]
                .filter { !$0.isEmpty }
                .joined(separator: "\n"),
            suggestedPrompt: L("coach.context.insightPrompt")
        )
    }
}

public extension DeliveredReminder {
    var coachLaunchContext: CoachLaunchContext { .reminder(self) }
}

public extension ExerciseReadinessAssessment {
    var coachLaunchContext: CoachLaunchContext { .exerciseReadiness(self) }
}

public extension DailyLoadAssessment {
    var coachLaunchContext: CoachLaunchContext { .dailyLoad(self) }
}

public extension MoodCheckInDigest {
    var coachLaunchContext: CoachLaunchContext { .mood(self) }
}

public extension MoodLoadOverlap {
    var coachLaunchContext: CoachLaunchContext { .moodLoad(self) }
}

public extension SedentaryDaySummary {
    var coachLaunchContext: CoachLaunchContext { .sedentary(self) }
}

/// 首页铃铛背后的提醒记录。
///
/// 只保留最近两周、最多 40 条：这是一份「刚才那条说了什么」的回看列表，
/// 不是健康档案。旧记录留着只会让人以为它是完整历史。
public struct ReminderInbox: Codable, Equatable, Sendable {
    public static let retentionDays = 14
    public static let entryLimit = 40
    /// 同一个请求标识在这个时间窗内重复出现，算同一条。
    ///
    /// 即时提醒是「1 秒后触发」，我们在排程时就记一笔；等它真的送达，
    /// 再从系统通知中心镜像回来时会带上稍晚的时间戳。没有这个窗口，
    /// 同一次打扰会在列表里出现两遍。
    public static let duplicateWindow: TimeInterval = 120

    /// 新的在前。
    public private(set) var entries: [DeliveredReminder]

    public init(entries: [DeliveredReminder] = []) {
        self.entries = entries.sorted { $0.deliveredAt > $1.deliveredAt }
    }

    public var unreadCount: Int {
        entries.filter { !$0.isRead }.count
    }

    public var latestDeliveredAt: Date? {
        entries.first?.deliveredAt
    }

    /// 记下一条提醒。重复或已经超出保留期的返回 false，
    /// 方便调用方跳过一次落盘。
    @discardableResult
    public mutating func record(
        _ reminder: DeliveredReminder,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> Bool {
        let isDuplicate = entries.contains {
            $0.requestIdentifier == reminder.requestIdentifier &&
                abs($0.deliveredAt.timeIntervalSince(reminder.deliveredAt))
                    < Self.duplicateWindow
        }
        guard !isDuplicate else {
            return false
        }
        entries.append(reminder)
        entries.sort { $0.deliveredAt > $1.deliveredAt }
        prune(now: now, calendar: calendar)
        return entries.contains { $0.id == reminder.id }
    }

    @discardableResult
    public mutating func markAllRead(at date: Date = Date()) -> Bool {
        guard unreadCount > 0 else {
            return false
        }
        entries = entries.map { entry in
            var updated = entry
            if updated.readAt == nil {
                updated.readAt = date
            }
            return updated
        }
        return true
    }

    /// 从通知点进来时只标记那一条，别把用户没看过的其它提醒也吞掉。
    @discardableResult
    public mutating func markLatestRead(
        kind: WellnessReminderKind,
        at date: Date = Date()
    ) -> Bool {
        guard
            let index = entries.firstIndex(where: {
                $0.kind == kind && !$0.isRead
            })
        else {
            return false
        }
        entries[index].readAt = date
        return true
    }

    private mutating func prune(now: Date, calendar: Calendar) {
        if
            let cutoff = calendar.date(
                byAdding: .day,
                value: -Self.retentionDays,
                to: now
            )
        {
            entries.removeAll { $0.deliveredAt < cutoff }
        }
        if entries.count > Self.entryLimit {
            entries.removeLast(entries.count - Self.entryLimit)
        }
    }
}

/// 点开一条通知之后该落在哪里。
public enum WellnessReminderDestination: String, Codable, Sendable {
    /// 首页的提醒记录列表。
    case reminderInbox
    /// 呼吸练习——压力提醒的正文就是让人先慢下来一分钟，
    /// 点开却只看到一个列表等于让用户自己再找一遍。
    case breathingSession
}

public extension WellnessReminderKind {
    var notificationDestination: WellnessReminderDestination {
        switch self {
        case .stress: .breathingSession
        // 节点落回首页：那条洞察卡片和它的追问就在那一屏上。
        case .hydration, .sedentary, .eveningRoutine, .healthNudge, .dailyBriefing, .milestone: .reminderInbox
        }
    }

    var displayName: String {
        switch self {
        case .stress: L("reminder.kind.stress")
        case .hydration: L("reminder.kind.hydration")
        case .sedentary: L("reminder.kind.sedentary")
        case .eveningRoutine: L("reminder.kind.eveningRoutine")
        case .healthNudge: L("reminder.kind.healthNudge")
        case .dailyBriefing: L("reminder.kind.dailyBriefing")
        case .milestone: L("reminder.kind.milestone")
        }
    }

    var symbolName: String {
        switch self {
        case .stress: "bolt.heart.fill"
        case .hydration: "drop.fill"
        case .sedentary: "figure.walk"
        case .eveningRoutine: "moon.stars.fill"
        case .healthNudge: "heart.text.square.fill"
        case .dailyBriefing: "sun.horizon.fill"
        case .milestone: "flag.checkered"
        }
    }
}

/// 通知 `userInfo` 里的键。点开通知要能知道这是哪一类提醒、
/// 该去哪一屏，靠标题里的字符串反推是猜。
public enum ReminderNotificationUserInfoKey {
    public static let kind = "pulse.reminder.kind"
    public static let destination = "pulse.reminder.destination"
    public static let origin = "pulse.reminder.origin"
    public static let providerLabel = "pulse.reminder.provider"
}

public struct ComposedReminderCopy: Equatable, Sendable {
    public let title: String
    public let body: String
    public let origin: DeliveredReminder.CopyOrigin
    public let providerLabel: String?

    public init(
        title: String,
        body: String,
        origin: DeliveredReminder.CopyOrigin,
        providerLabel: String?
    ) {
        self.title = title
        self.body = body
        self.origin = origin
        self.providerLabel = providerLabel
    }
}

/// 把本机结论和当天那次 AI 分析拼成一条通知文案。
///
/// 顺序不能反：本机测出来的那句话（HRV 比基线低多少）永远在前面，
/// 而且永远不会被模型的话替换掉。模型这里只能追加一句「今天可以做什么」，
/// 而且只在它真的分析过今天的数据时才追加——昨天的建议配今天的读数，
/// 读起来像是模型看过这次异常，其实没有。
public enum ReminderCopyComposer {
    /// 通知横幅展开后大约就这个长度，再长的部分用户根本看不到。
    public static let bodyLimit = 260

    public static func compose(
        title: String,
        body: String,
        insight: AgentInsightSnapshot?,
        isAutoInsightEnabled: Bool,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> ComposedReminderCopy {
        let local = ComposedReminderCopy(
            title: title,
            body: body,
            origin: .localRule,
            providerLabel: nil
        )
        guard isAutoInsightEnabled, let insight else {
            return local
        }
        // 自动分析关掉之后残留的那份快照不能再拿来用：用户关掉开关的意思
        // 就是不想再看到云端产物。
        guard calendar.isDate(insight.generatedAt, inSameDayAs: now) else {
            return local
        }
        let action = insight.insight.actions.first?.title
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !action.isEmpty else {
            return local
        }
        let suffix = L("reminder.aiSuffix", action)
        let merged = "\(body)\n\(suffix)"
        guard merged.count <= bodyLimit else {
            return local
        }
        return ComposedReminderCopy(
            title: title,
            body: merged,
            origin: .agentAssisted,
            providerLabel: insight.providerLabel
        )
    }
}
