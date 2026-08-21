import Foundation

/// 每日简报：早上主动推给用户的那一条。
///
/// 和其他提醒的区别在于它不是「到点了该喝水」，而是「昨晚睡得怎么样、
/// 今天天气如何、所以今天这一件事值得做」。三样东西缺一条就退一档，
/// 但只要还有一句真话可说就照发——空着不发，用户只会以为功能坏了。
///
/// 通知本身放不下一整段分析。标题给结论，正文给一句理由加一个动作，
/// 详细内容留在 App 里；正文超长会被系统截断，截断处正好落在半句话上
/// 比不写还糟。
public struct DailyBriefing: Equatable, Sendable {
    /// 通知正文的硬上限。iOS 锁屏上大约就显示这么多。
    public static let bodyLimit = 150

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
        self.providerLabel = origin == .agentAssisted ? providerLabel : nil
    }
}

public enum DailyBriefingComposer {
    /// 优先用当天那次 AI 分析的结论——那才是「结合了天气和睡眠」的那句话。
    /// 没有分析、或分析是昨天的，就退回本机规则拼的一句，并如实标成本机文案。
    public static func compose(
        insight: AgentInsightSnapshot?,
        weather: WeatherSnapshot?,
        sleepMinutes: Int?,
        recoveryScore: Int?,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> DailyBriefing? {
        if
            let insight,
            calendar.isDate(insight.generatedAt, inSameDayAs: now),
            !insight.insight.title.isEmpty,
            !insight.insight.body.isEmpty
        {
            return DailyBriefing(
                title: insight.insight.title,
                body: clamp(agentBody(insight)),
                origin: .agentAssisted,
                providerLabel: insight.providerLabel
            )
        }
        guard
            let body = localBody(
                weather: weather,
                sleepMinutes: sleepMinutes,
                recoveryScore: recoveryScore,
                now: now
            )
        else {
            return nil
        }
        return DailyBriefing(
            title: localTitle(sleepMinutes: sleepMinutes, recoveryScore: recoveryScore),
            body: clamp(body),
            origin: .localRule,
            providerLabel: nil
        )
    }

    /// 分析正文加上第一条建议。结论说完却不说该做什么，通知就只是个感叹。
    private static func agentBody(_ snapshot: AgentInsightSnapshot) -> String {
        var parts = [snapshot.insight.body]
        if let action = snapshot.insight.actions.first {
            parts.append(L("briefing.todayAction", action.title))
        }
        return parts.joined(separator: " ")
    }

    private static func localTitle(
        sleepMinutes: Int?,
        recoveryScore: Int?
    ) -> String {
        if let sleepMinutes, sleepMinutes > 0 {
            return L("briefing.sleep", duration(sleepMinutes))
        }
        if let recoveryScore, recoveryScore > 0 {
            return L("briefing.recovery", "\(recoveryScore)")
        }
        return L("briefing.bodyState")
    }

    /// 本机版本只陈述读到的事实和天气，不冒充分析。
    private static func localBody(
        weather: WeatherSnapshot?,
        sleepMinutes: Int?,
        recoveryScore: Int?,
        now: Date
    ) -> String? {
        var sentences: [String] = []
        if let recoveryScore, recoveryScore > 0 {
            sentences.append(L("briefing.recoverySentence", "\(recoveryScore)"))
        }
        if let weather, weather.isFresh(at: now) {
            sentences.append(L("briefing.weather", weather.placeName ?? "", weather.summaryLine))
            if weather.condition.discouragesOutdoorActivity {
                sentences.append(L("briefing.weather.indoor"))
            } else if weather.isHot {
                sentences.append(L("briefing.weather.noon"))
            } else if weather.isCold {
                sentences.append(L("briefing.weather.warmup"))
            }
        }
        guard !sentences.isEmpty else { return nil }
        return sentences.joined()
    }

    private static func clamp(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > DailyBriefing.bodyLimit else { return trimmed }
        // 截在句号上，不留半句话。
        let head = trimmed.prefix(DailyBriefing.bodyLimit)
        if let stop = head.lastIndex(where: { "。！？.!?".contains($0) }) {
            return String(head[...stop])
        }
        return String(head) + "…"
    }

    private static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return L("briefing.duration.minutes", "\(minutes)") }
        let remainder = minutes % 60
        return remainder == 0
            ? L("briefing.duration.hours", "\(minutes / 60)")
            : L("briefing.duration.hoursMinutes", "\(minutes / 60)", "\(remainder)")
    }
}

public enum DailyBriefingPolicy {
    /// 早于这个点不推。六点半把人吵醒去看「昨晚睡得不错」是反效果。
    public static let earliestHour = 7
    /// 晚于这个点也不推——中午过后再说「今天该怎么安排」已经晚了，
    /// 那条建议留在 App 里就好。
    public static let latestHour = 12

    public struct Conditions: Equatable, Sendable {
        public let isEnabled: Bool
        public let isMockAccount: Bool
        public let notificationsAuthorized: Bool

        public init(
            isEnabled: Bool,
            isMockAccount: Bool,
            notificationsAuthorized: Bool
        ) {
            self.isEnabled = isEnabled
            self.isMockAccount = isMockAccount
            self.notificationsAuthorized = notificationsAuthorized
        }
    }

    public static func shouldDeliver(
        conditions: Conditions,
        lastDeliveredAt: Date?,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> Bool {
        guard
            conditions.isEnabled,
            !conditions.isMockAccount,
            conditions.notificationsAuthorized
        else {
            return false
        }
        let hour = calendar.component(.hour, from: now)
        guard hour >= earliestHour, hour < latestHour else { return false }
        // 一天一条。后台刷新一天可能被唤醒好几次，不去重就会连推几条
        // 内容几乎一样的通知。
        guard let lastDeliveredAt else { return true }
        return !calendar.isDate(lastDeliveredAt, inSameDayAs: now)
    }
}
