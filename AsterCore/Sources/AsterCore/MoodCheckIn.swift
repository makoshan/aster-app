import Foundation

/// 主观心情打卡。
///
/// HRV 和静息心率只说得清身体负荷，说不清心理压力——`DailyLoadEstimator`
/// 的注释里已经承认了这一点，压力提醒的正文也照实写着「不一定代表心理压力」。
/// 传感器测不到的那一半，直接问人：用户自己滑一个当下的感受，和同一天的
/// 客观读数摆在一起，才有「标记烦躁的那几天 HRV 确实也低」这种站得住的说法。
///
/// 刻意不把自评折算成 0–100 的压力分。自评是一句证词，不是一次测量，
/// 数值化只会让人误以为它和 HRV 是同一种东西。
public enum MoodValence: Int, CaseIterable, Codable, Equatable, Sendable, Comparable {
    case veryUnpleasant = -2
    case unpleasant = -1
    case neutral = 0
    case pleasant = 1
    case veryPleasant = 2

    public var title: String {
        // `rawValue` 是 -2…2，直接拼进 key 会得到 `mood.valence.-2.title`
        // 这种没人看得懂的条目。译者读的是文案表，key 得说人话。
        let name = switch self {
        case .veryUnpleasant: "veryUnpleasant"
        case .unpleasant: "unpleasant"
        case .neutral: "neutral"
        case .pleasant: "pleasant"
        case .veryPleasant: "veryPleasant"
        }
        return L("mood.valence.\(name).title")
    }

    /// 滑杆两端的固定标签，中间的词跟着当前档位变。
    public static var lowestTitle: String { veryUnpleasant.title }
    public static var highestTitle: String { veryPleasant.title }

    /// 偏负面的一侧。对照分析只关心「难受的那几天」，中性不算。
    public var isUnpleasant: Bool {
        self == .veryUnpleasant || self == .unpleasant
    }

    /// 滑杆给的是连续值，落到最近的档位上。超出范围时夹到两端，
    /// 而不是返回 nil——滑杆不该有「无效位置」。
    public init(closestTo score: Double) {
        let clamped = min(max(score, -2), 2)
        self = MoodValence(rawValue: Int(clamped.rounded())) ?? .neutral
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// 打卡时可选的归因标签。刻意做成可选：强制归因会让人为了过这一关
/// 随手点一个，那条标签之后只会污染对照分析。
public enum MoodFactor: String, CaseIterable, Codable, Equatable, Sendable {
    case work
    case sleep
    case relationships
    case body
    case exercise
    case intake

    public var title: String {
        L("mood.factor.\(rawValue).title")
    }

    public var systemImage: String {
        switch self {
        case .work: "laptopcomputer"
        case .sleep: "moon.zzz.fill"
        case .relationships: "person.2.fill"
        case .body: "cross.case.fill"
        case .exercise: "figure.run"
        case .intake: "fork.knife"
        }
    }
}

public struct MoodCheckIn: Identifiable, Codable, Equatable, Sendable {
    public static let noteCharacterLimit = 200

    public let id: UUID
    public let recordedAt: Date
    public let valence: MoodValence
    public let factors: [MoodFactor]
    public let note: String?

    public init(
        id: UUID = UUID(),
        recordedAt: Date,
        valence: MoodValence,
        factors: [MoodFactor] = [],
        note: String? = nil
    ) {
        self.id = id
        self.recordedAt = recordedAt
        self.valence = valence
        // 去重并按枚举顺序归一：同样两个标签换个点选顺序，存出来得是同一条记录。
        self.factors = MoodFactor.allCases.filter(factors.contains)
        if let clean = note?.trimmingCharacters(in: .whitespacesAndNewlines),
           !clean.isEmpty
        {
            self.note = String(clean.prefix(Self.noteCharacterLimit))
        } else {
            self.note = nil
        }
    }

    /// 时间线行的副标题：先标签后备注，两者都没有就说明这是一条纯档位记录。
    public var timelineSubtitle: String {
        var parts: [String] = []
        if !factors.isEmpty {
            parts.append(factors.map(\.title).joined(separator: L("narrative.listSeparator")))
        }
        if let note {
            parts.append(note)
        }
        return parts.isEmpty ? L("mood.ownNote") : parts.joined(separator: " · ")
    }
}

/// 压力提醒发出去之后的追问。
///
/// 提醒只敢说「身体负荷可能正在升高，不一定代表心理压力」——因为本机
/// 确实分不清。分得清的只有本人。趁着那一刻还没过去问一句，这条判定
/// 才有标签；等到晚上再回忆，答案已经不是当时那个了。
public struct MoodFollowUpPrompt: Equatable, Sendable {
    /// 超过这么久就不追问了。三小时之外的「你刚才怎么样」是在考记忆力。
    public static let window: TimeInterval = 3 * 60 * 60

    public let reminderDeliveredAt: Date
    public let timeLabel: String

    public var title: String { L("mood.followUp.title", timeLabel) }

    public var detail: String {
        L("mood.followUp.detail")
    }
}

/// 首页卡要说的那两行。把取值和措辞放在 Core 里，视图只负责画。
public struct MoodCheckInDigest: Equatable, Sendable {
    public let latest: MoodCheckIn?
    public let count: Int
    /// 当天几条自评的平均分，-2…2。一条都没有时是 nil，不是 0——
    /// 「没记录」和「记了个平和」是两回事。
    public let averageScore: Double?
    /// 刚发过压力提醒、且提醒之后还没记过感受时才有值。
    public let followUp: MoodFollowUpPrompt?
    private let latestTimeLabel: String?

    public init(
        latest: MoodCheckIn?,
        count: Int,
        averageScore: Double?,
        followUp: MoodFollowUpPrompt? = nil,
        latestTimeLabel: String?
    ) {
        self.latest = latest
        self.count = max(0, count)
        self.averageScore = averageScore
        self.followUp = followUp
        self.latestTimeLabel = latestTimeLabel
    }

    public static func make(
        from checkIns: [MoodCheckIn],
        reminders: ReminderInbox = ReminderInbox(),
        day: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> MoodCheckInDigest {
        let followUp = pendingFollowUp(
            checkIns: checkIns,
            reminders: reminders,
            now: day,
            calendar: calendar
        )
        let today = checkIns
            .filter { calendar.isDate($0.recordedAt, inSameDayAs: day) }
            .sorted { $0.recordedAt < $1.recordedAt }
        guard let latest = today.last else {
            return MoodCheckInDigest(
                latest: nil,
                count: 0,
                averageScore: nil,
                followUp: followUp,
                latestTimeLabel: nil
            )
        }
        let total = today.reduce(0) { $0 + Double($1.valence.rawValue) }
        return MoodCheckInDigest(
            latest: latest,
            count: today.count,
            averageScore: total / Double(today.count),
            followUp: followUp,
            latestTimeLabel: clockLabel(for: latest.recordedAt, calendar: calendar)
        )
    }

    /// 最近一条压力提醒之后还没记过感受，就该追问。「之后」按提醒送达
    /// 时间算，不按当天算：早上记过一条，不代表下午那次提醒有了答案。
    private static func pendingFollowUp(
        checkIns: [MoodCheckIn],
        reminders: ReminderInbox,
        now: Date,
        calendar: Calendar
    ) -> MoodFollowUpPrompt? {
        guard
            let reminder = reminders.entries.first(where: { $0.kind == .stress })
        else {
            return nil
        }
        let age = now.timeIntervalSince(reminder.deliveredAt)
        guard age >= 0, age <= MoodFollowUpPrompt.window else {
            return nil
        }
        guard !checkIns.contains(where: { $0.recordedAt >= reminder.deliveredAt })
        else {
            return nil
        }
        return MoodFollowUpPrompt(
            reminderDeliveredAt: reminder.deliveredAt,
            timeLabel: clockLabel(for: reminder.deliveredAt, calendar: calendar)
        )
    }

    public var hasCheckInToday: Bool { latest != nil }

    public var title: String {
        latest?.valence.title ?? L("mood.digest.empty.title")
    }

    public var detail: String {
        guard let latest else {
            return L("mood.digest.empty.detail")
        }
        var parts: [String] = []
        if let latestTimeLabel {
            parts.append(L("mood.digest.recordedAt", latestTimeLabel))
        }
        if count > 1 {
            parts.append(L("mood.digest.countToday", count))
        }
        if !latest.factors.isEmpty {
            parts.append(latest.factors.map(\.title).joined(separator: L("narrative.listSeparator")))
        } else if let note = latest.note {
            parts.append(note)
        }
        return parts.isEmpty ? L("mood.digest.recorded") : parts.joined(separator: " · ")
    }

    public var actionTitle: String {
        hasCheckInToday ? L("mood.digest.action.again") : L("mood.digest.action.first")
    }

    private static func clockLabel(for date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
