import Foundation

/// 每日 AI 分析。
///
/// 聊天里的健康数据是「一次提问、逐项授权、5 分钟失效」的临时授权，
/// 那套模型没法自动跑：没有提问就没有授权。所以自动分析走另一条明确
/// 的路——用户在设置里单独打开一个开关，开关旁边写死这次会发送哪些
/// 字段（就是 `AgentInsightInput.sharedFieldNames` 返回的那几项），
/// 除此之外的任何数据都不会进入请求体。开关默认关闭；关掉之后不再有
/// 任何自动请求。
///
/// 发出去的是数值汇总，不含原始样本、时间戳序列、GPS、设备标识和
/// 聊天记录。回来的结果只落在本机加密存储里。
public struct AgentInsightInput: Codable, Equatable, Sendable {
    /// 当天读数。缺失项直接不出现在 JSON 里，不会被补成 0。
    public struct Today: Codable, Equatable, Sendable {
        public let recoveryScore: Int?
        public let sleepMinutes: Int?
        /// 睡眠分期。只发分钟数，不发分段序列——模型要回答的是「今天深睡
        /// 够不够」，给它一整夜的翻身时刻表既没用又等于交出作息的逐段轨迹。
        /// 来源没返回分期的日子这几项缺席，不补 0：一分钟深睡都没有和
        /// 没测到是两回事。
        public let deepSleepMinutes: Int?
        public let remSleepMinutes: Int?
        public let coreSleepMinutes: Int?
        /// 入睡后醒着的时间。它和 timeInBed 一起才解释得了「睡了 8 小时
        /// 还是累」——躺够了但碎了。
        public let awakeMinutes: Int?
        public let timeInBedMinutes: Int?
        /// 本机算出来的睡眠分。发它是为了让模型和用户看到的是同一个数字，
        /// 而不是自己再从阶段里估一个对不上的分。
        public let sleepScore: Int?
        /// 入睡与醒来时刻，只发本地时钟的时:分，不带日期也不带时区。
        /// 「几点睡的」是建议的必要前提；哪一天几点睡的不是。
        public let bedtimeLocal: String?
        public let wakeTimeLocal: String?
        public let hrvMilliseconds: Int?
        /// HRV 的统计口径，随数值一起发给模型——模型不该把一个 SDNN
        /// 读数解释成 RMSSD 的参考范围。数值缺席时口径也缺席。
        public let hrvMethod: HRVMeasurementMethod?
        public let restingHeartRate: Int?
        public let steps: Int?
        public let respiratoryRate: Double?
        public let mealCount: Int
        public let caloriesLogged: Int
        public let mealFoodGroups: [MealFoodGroup]?
        public let weightKilograms: Double?

        public init(
            recoveryScore: Int? = nil,
            sleepMinutes: Int? = nil,
            deepSleepMinutes: Int? = nil,
            remSleepMinutes: Int? = nil,
            coreSleepMinutes: Int? = nil,
            awakeMinutes: Int? = nil,
            timeInBedMinutes: Int? = nil,
            sleepScore: Int? = nil,
            bedtimeLocal: String? = nil,
            wakeTimeLocal: String? = nil,
            hrvMilliseconds: Int? = nil,
            hrvMethod: HRVMeasurementMethod? = nil,
            restingHeartRate: Int? = nil,
            steps: Int? = nil,
            respiratoryRate: Double? = nil,
            mealCount: Int = 0,
            caloriesLogged: Int = 0,
            mealFoodGroups: [MealFoodGroup]? = nil,
            weightKilograms: Double? = nil
        ) {
            self.recoveryScore = recoveryScore
            self.sleepMinutes = sleepMinutes
            // 总时长缺席时，分期、睡眠分和作息时刻一并作废。没有「不知道
            // 睡了多久，但深睡 90 分钟」这种状态——那多半是上游算漏了，
            // 把半份数据发出去只会让模型据此编一段完整的解释。
            let hasSleep = sleepMinutes != nil
            self.deepSleepMinutes = hasSleep ? deepSleepMinutes : nil
            self.remSleepMinutes = hasSleep ? remSleepMinutes : nil
            self.coreSleepMinutes = hasSleep ? coreSleepMinutes : nil
            self.awakeMinutes = hasSleep ? awakeMinutes : nil
            self.timeInBedMinutes = hasSleep ? timeInBedMinutes : nil
            self.sleepScore = hasSleep ? sleepScore : nil
            self.bedtimeLocal = hasSleep ? bedtimeLocal : nil
            self.wakeTimeLocal = hasSleep ? wakeTimeLocal : nil
            self.hrvMilliseconds = hrvMilliseconds
            self.hrvMethod = hrvMilliseconds == nil ? nil : hrvMethod
            self.restingHeartRate = restingHeartRate
            self.steps = steps
            self.respiratoryRate = respiratoryRate
            self.mealCount = mealCount
            self.caloriesLogged = caloriesLogged
            self.mealFoodGroups = mealFoodGroups
            self.weightKilograms = weightKilograms
        }
    }

    /// 近 7 天（不含当天）的平均值，模型据此判断「相对自己」的变化。
    public struct Baseline: Codable, Equatable, Sendable {
        public let days: Int
        public let sleepMinutes: Int?
        /// 深睡和 REM 的近期平均。绝对参考区间对分期几乎没用——每个人的
        /// 深睡占比差得很远，而且不同手表的分期算法各算各的。有了这两条，
        /// 「今天深睡少」才有得比。
        public let deepSleepMinutes: Int?
        public let remSleepMinutes: Int?
        public let hrvMilliseconds: Int?
        public let restingHeartRate: Int?
        public let steps: Int?
        public let respiratoryRate: Double?

        public init(
            days: Int,
            sleepMinutes: Int? = nil,
            deepSleepMinutes: Int? = nil,
            remSleepMinutes: Int? = nil,
            hrvMilliseconds: Int? = nil,
            restingHeartRate: Int? = nil,
            steps: Int? = nil,
            respiratoryRate: Double? = nil
        ) {
            self.days = days
            self.deepSleepMinutes = deepSleepMinutes
            self.remSleepMinutes = remSleepMinutes
            self.sleepMinutes = sleepMinutes
            self.hrvMilliseconds = hrvMilliseconds
            self.restingHeartRate = restingHeartRate
            self.steps = steps
            self.respiratoryRate = respiratoryRate
        }
    }

    /// 只发天气结论，不发坐标——模型不需要知道用户在哪。
    public struct WeatherContext: Codable, Equatable, Sendable {
        public let summary: String
        public let discouragesOutdoor: Bool
        public let isHot: Bool
        public let isCold: Bool

        public init(_ snapshot: WeatherSnapshot) {
            summary = snapshot.summaryLine
            discouragesOutdoor = snapshot.condition.discouragesOutdoorActivity
            isHot = snapshot.isHot
            isCold = snapshot.isCold
        }
    }

    /// 晚间习惯的最小派生上下文。只有用户明确选了入睡时刻才存在；
    /// 只发派生判断——不发餐名、不发原始事件、不发时间戳数组。
    public struct EveningHabitContext: Codable, Equatable, Sendable {
        public let plannedBedtimeMinute: Int
        public let minutesUntilBedtime: Int
        public let lateMealWithinThreeHours: Bool
        public let caffeineWithinEightHours: Bool

        public init(
            plannedBedtimeMinute: Int,
            minutesUntilBedtime: Int,
            lateMealWithinThreeHours: Bool,
            caffeineWithinEightHours: Bool
        ) {
            self.plannedBedtimeMinute = plannedBedtimeMinute
            self.minutesUntilBedtime = minutesUntilBedtime
            self.lateMealWithinThreeHours = lateMealWithinThreeHours
            self.caffeineWithinEightHours = caffeineWithinEightHours
        }
    }

    public let schemaVersion: Int
    public let generatedAt: Date
    public let localHour: Int
    public let dataOrigin: String
    public let today: Today
    public let baseline: Baseline?
    /// 今天的天气。它的作用不是让模型播报天气，而是让它知道哪条建议
    /// 今天根本执行不了——外面下雷阵雨时「去跑 30 分钟」是废话。
    public let weather: WeatherContext?
    /// 这次分析是被哪个节点触发的。有值时模型该围绕它说话——用户刚收到
    /// 的推送讲的就是这件事，点进来看到一段无关的泛泛之谈会很奇怪。
    /// 定时跑的那次没有节点，字段缺席，模型照常写当天概况。
    public let milestone: HealthMilestone?
    /// 晚间习惯判断。没开睡前提醒（没有用户自选入睡时刻）时缺席。
    public let evening: EveningHabitContext?

    public init(
        schemaVersion: Int = 1,
        generatedAt: Date,
        localHour: Int,
        dataOrigin: String,
        today: Today,
        baseline: Baseline?,
        weather: WeatherContext? = nil,
        milestone: HealthMilestone? = nil,
        evening: EveningHabitContext? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.localHour = localHour
        self.dataOrigin = dataOrigin
        self.today = today
        self.baseline = baseline
        self.weather = weather
        self.milestone = milestone
        self.evening = evening
    }

    public static func make(
        from state: AsterState,
        weather: WeatherSnapshot? = nil,
        at date: Date = Date(),
        calendar: Calendar = .current,
        milestone: HealthMilestone? = nil,
        preferredBedtimeMinutes: Int? = nil
    ) -> AgentInsightInput {
        let history = state.healthHistory.sorted { $0.date < $1.date }
        let todayRecord = history.last.flatMap {
            calendar.isDate($0.date, inSameDayAs: date) ? $0 : nil
        }
        let previous = Array(
            history
                .filter { !calendar.isDate($0.date, inSameDayAs: date) }
                .suffix(7)
        )
        let todayMeals = state.mealRecords.filter {
            calendar.isDate($0.timestamp, inSameDayAs: date)
        }
        let sleep = state.healthDetails.sleep
        // 没有分期的夜晚，清醒时长和卧床时长一并缺席。`timeInBedMinutes`
        // 在那种日子会退化成等于睡眠时长，发出去等于宣称「零次醒来」，
        // 而事实只是没测到。
        let stageMinutes: (SleepStageKind) -> Int? = { kind in
            sleep.hasStageBreakdown ? nonZero(sleep.stageMinutes[kind] ?? 0) : nil
        }
        let clockLabel: (Date?) -> String? = { moment in
            moment.map {
                let parts = calendar.dateComponents([.hour, .minute], from: $0)
                return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
            }
        }
        let today = Today(
            recoveryScore: state.hasRecoveryScore ? state.recovery.score : nil,
            sleepMinutes: todayRecord?.sleepMinutes
                ?? (sleep.isPartial ? nil : nonZero(sleep.asleepMinutes)),
            // 当天记录里的分期优先，没有再退回快照——和上面那行睡眠总时长
            // 用的是同一个优先级，免得总时长来自一处、分期来自另一处。
            deepSleepMinutes: todayRecord?.deepSleepMinutes ?? stageMinutes(.deep),
            remSleepMinutes: todayRecord?.remSleepMinutes ?? stageMinutes(.rem),
            coreSleepMinutes: todayRecord?.coreSleepMinutes ?? stageMinutes(.core),
            awakeMinutes: stageMinutes(.awake),
            timeInBedMinutes: sleep.hasStageBreakdown && !sleep.isPartial
                ? nonZero(sleep.timeInBedMinutes)
                : nil,
            sleepScore: nonZero(sleep.qualityScore),
            bedtimeLocal: sleep.isPartial ? nil : clockLabel(sleep.bedtime),
            wakeTimeLocal: sleep.isPartial ? nil : clockLabel(sleep.wakeTime),
            hrvMilliseconds: todayRecord?.hrvMilliseconds,
            hrvMethod: todayRecord?.hrvMethod,
            restingHeartRate: todayRecord?.restingHeartRate,
            steps: todayRecord?.steps,
            respiratoryRate: todayRecord?.respiratoryRate,
            mealCount: todayMeals.count,
            caloriesLogged: todayMeals.map(\.calories).reduce(0, +),
            mealFoodGroups: MealFoodGroup.allCases.filter { group in
                group != .unknown &&
                todayMeals.contains { $0.visibleGroups?.contains(group) == true }
            }.nilIfEmpty,
            weightKilograms: state.bodyMeasurements.last?.weightKilograms
        )
        return AgentInsightInput(
            schemaVersion: 1,
            generatedAt: date,
            localHour: calendar.component(.hour, from: date),
            dataOrigin: state.healthDetails.origin.rawValue,
            today: today,
            baseline: makeBaseline(
                from: previous,
                matchingHRVMethod: today.hrvMethod
            ),
            // 过期的天气比没有天气更糟：早上抓的雷阵雨到晚上还拿来写建议，
            // 用户看窗外是晴天，整条建议的可信度就没了。
            weather: weather
                .flatMap { $0.isFresh(at: date) ? WeatherContext($0) : nil },
            milestone: milestone,
            evening: makeEveningContext(
                from: state,
                preferredBedtimeMinutes: preferredBedtimeMinutes,
                at: date,
                calendar: calendar
            )
        )
    }

    private static func makeEveningContext(
        from state: AsterState,
        preferredBedtimeMinutes: Int?,
        at now: Date,
        calendar: Calendar
    ) -> EveningHabitContext? {
        guard let preferredBedtimeMinutes else { return nil }
        let clamped = min(max(preferredBedtimeMinutes, 0), 24 * 60 - 1)
        guard
            var bedtime = calendar.date(
                bySettingHour: clamped / 60,
                minute: clamped % 60,
                second: 0,
                of: now
            )
        else {
            return nil
        }
        if bedtime <= now {
            bedtime = calendar.date(byAdding: .day, value: 1, to: bedtime) ?? bedtime
        }
        let mealCutoff = bedtime.addingTimeInterval(-MealTimingInsight.lateWindow)
        let caffeineCutoff = bedtime.addingTimeInterval(-8 * 3_600)
        return EveningHabitContext(
            plannedBedtimeMinute: clamped,
            minutesUntilBedtime: max(0, Int(bedtime.timeIntervalSince(now) / 60)),
            lateMealWithinThreeHours: state.mealRecords.contains {
                $0.timestamp >= mealCutoff && $0.timestamp < bedtime
            },
            caffeineWithinEightHours: state.timeline.contains {
                $0.kind == .caffeine
                    && $0.timestamp >= caffeineCutoff
                    && $0.timestamp < bedtime
            }
        )
    }

    /// 设置页和洞察页都用这份清单向用户交代「这次发了什么」。
    /// 有值的字段才列出来——列一个没发出去的字段同样是误导。
    public var sharedFieldNames: [String] {
        sharedFieldNames(language: LocalizationStore.shared.current)
    }

    public func sharedFieldNames(language: AppLanguage) -> [String] {
        var fields: [String] = []
        if today.recoveryScore != nil { fields.append(L("ai.insight.field.recovery", language: language)) }
        if today.sleepMinutes != nil { fields.append(L("ai.insight.field.sleep", language: language)) }
        // 分期、睡眠分和作息时刻比一个总时长具体得多，单列一项交代，
        // 不混在「睡眠」两个字里蒙混过去。
        if today.deepSleepMinutes != nil || today.remSleepMinutes != nil {
            fields.append(L("ai.insight.field.sleepStages", language: language))
        }
        if today.bedtimeLocal != nil || today.wakeTimeLocal != nil {
            fields.append(L("ai.insight.field.sleepSchedule", language: language))
        }
        if today.hrvMilliseconds != nil { fields.append(L("ai.insight.field.hrv", language: language)) }
        if today.restingHeartRate != nil { fields.append(L("ai.insight.field.restingHeartRate", language: language)) }
        if today.steps != nil { fields.append(L("ai.insight.field.steps", language: language)) }
        if today.respiratoryRate != nil { fields.append(L("ai.insight.field.respiratoryRate", language: language)) }
        if today.mealCount > 0 {
            fields.append(L("ai.insight.field.meals", language: language))
        }
        if today.weightKilograms != nil { fields.append(L("ai.insight.field.weight", language: language)) }
        if baseline != nil { fields.append(L("ai.insight.field.baseline", language: language)) }
        if weather != nil { fields.append(L("ai.insight.field.weather", language: language)) }
        if evening != nil { fields.append(L("ai.insight.field.eveningHabits", language: language)) }
        return fields
    }

    /// 数据没变就没必要重新花钱调一次模型。摘要只由会影响结论的读数
    /// 组成，日期本身不参与——跨天由 `AutoInsightPolicy` 单独判断。
    public var dataDigest: String {
        [
            today.recoveryScore.map { "r\($0)" },
            today.sleepMinutes.map { "s\($0)" },
            // 分期单独进摘要：同样睡了 7 小时，深睡 40 分钟和 100 分钟
            // 值得说的话完全不同，只看总时长会把后来补上的分期当成没变化。
            today.deepSleepMinutes.map { "d\($0 / 5)" },
            today.remSleepMinutes.map { "x\($0 / 5)" },
            today.sleepScore.map { "q\($0)" },
            today.hrvMilliseconds.map { "v\($0)" },
            today.restingHeartRate.map { "h\($0)" },
            today.steps.map { "p\($0 / 250)" },
            today.respiratoryRate.map { "b\(Int(($0 * 10).rounded()))" },
            "m\(today.mealCount)-\(today.caloriesLogged / 50)",
            today.mealFoodGroups.map { "g\($0.map(\.rawValue).joined(separator: ","))" },
            weather.map { "w\($0.summary)" },
            // 节点必须进摘要。同一份读数，「例行分析」和「因为你今天走得
            // 比平时多」是两段不同的话——不进摘要的话，节点那次刷新会被
            // 「数据没变」当场挡掉，那条洞察永远生成不出来。
            milestone.map { "k\($0.rawValue)" },
            evening.map {
                "e\($0.minutesUntilBedtime / 30)-\($0.lateMealWithinThreeHours ? 1 : 0)-\($0.caffeineWithinEightHours ? 1 : 0)"
            },
        ]
        .compactMap { $0 }
        .joined(separator: "|")
    }

    public var hasEnoughSignal: Bool {
        let present = [
            today.recoveryScore != nil,
            today.sleepMinutes != nil,
            today.hrvMilliseconds != nil,
            today.restingHeartRate != nil,
            today.steps != nil,
        ]
        .filter { $0 }
        .count
        return present >= 2
    }

    private static func makeBaseline(
        from records: [DailyHealthRecord],
        matchingHRVMethod: HRVMeasurementMethod?
    ) -> Baseline? {
        guard records.count >= 3 else { return nil }
        return Baseline(
            days: records.count,
            sleepMinutes: averageInt(records.compactMap(\.sleepMinutes)),
            // 只把真的测到分期的那些天算进平均。没分期的日子当 0 会把基线
            // 压低，然后每个有分期的夜晚都显得「深睡超常」。
            deepSleepMinutes: averageInt(records.compactMap(\.deepSleepMinutes)),
            remSleepMinutes: averageInt(records.compactMap(\.remSleepMinutes)),
            // 7 日平均只取与当天同口径的 HRV；当天口径未知时这一项缺席，
            // 模型看不到一个由混合口径拼出来的「平均 HRV」。
            hrvMilliseconds: averageInt(
                DailyHealthRecord.comparableHRVValues(
                    in: records,
                    matching: matchingHRVMethod
                )
            ),
            restingHeartRate: averageInt(records.compactMap(\.restingHeartRate)),
            steps: averageInt(records.compactMap(\.steps)),
            respiratoryRate: averageDouble(records.compactMap(\.respiratoryRate))
        )
    }

    private static func averageInt(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        return Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
    }

    private static func averageDouble(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        return (mean * 10).rounded() / 10
    }

    private static func nonZero(_ value: Int) -> Int? {
        value > 0 ? value : nil
    }
}

private extension Array {
    var nilIfEmpty: Self? { isEmpty ? nil : self }
}

public enum AgentInsightPrompt {
    /// 约束写在系统提示里而不是靠事后过滤：模型只能用传进去的数值，
    /// 不能补一个「你大概睡了 7 小时」这种编造读数——首页把这些卡片
    /// 当作真实数据展示，编造的一句话在这里的代价比聊天里高得多。
    public static var systemMessage: String {
        systemMessage(language: LocalizationStore.shared.current)
    }

    public static func systemMessage(language: AppLanguage) -> String {
        L("ai.prompt.insightSystem", language: language) + " "
            + L("ai.prompt.mealGuidanceRule", language: language)
    }

    public static func userMessage(
        for input: AgentInsightInput,
        language: AppLanguage = LocalizationStore.shared.current
    ) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let json = (try? encoder.encode(input))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return L("ai.prompt.insightUser", language: language, json)
    }
}

public enum AgentInsightParser {
    /// 模型经常把 JSON 包在 ```json 里，或在前面加一句「好的，这是分析」。
    /// 这里只取第一个 { 到最后一个 } 之间的内容，比要求模型「别加解释」
    /// 更可靠。
    public static func parse(_ raw: String) -> DailyInsightResponse? {
        guard
            let start = raw.firstIndex(of: "{"),
            let end = raw.lastIndex(of: "}"),
            start < end
        else {
            return nil
        }
        let json = String(raw[start...end])
        guard
            let data = json.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(
                DailyInsightResponse.self,
                from: data
            )
        else {
            return nil
        }
        return sanitized(decoded)
    }

    /// 长度上限不是防攻击，是防版式崩坏：这些字符串直接进首页卡片，
    /// 一段 500 字的 body 会把「今日洞察」压成一堵墙。
    public static func sanitized(
        _ response: DailyInsightResponse
    ) -> DailyInsightResponse? {
        let title = clamp(response.title, 30)
        let body = clamp(response.body, 220)
        guard !title.isEmpty, !body.isEmpty else { return nil }
        let evidence = response.evidence
            .map { clamp($0, 12) }
            .filter { !$0.isEmpty }
            .prefix(3)
        let findings = response.findings
            .map { InsightFinding(title: clamp($0.title, 24), detail: clamp($0.detail, 160)) }
            .filter { !$0.title.isEmpty && !$0.detail.isEmpty }
            .prefix(4)
        let actions = response.actions
            .map { action in
                InsightAction(
                    title: clamp(action.title, 30),
                    detail: action.detail.map { clamp($0, 160) }
                )
            }
            .filter { !$0.title.isEmpty }
            .prefix(4)
        // 快捷回答脱离追问没有意义；追问没通过校验时，回答也一并清空，
        // 不留一排点了也不知道在回答什么的按钮。
        let followUpQuestion = response.followUpQuestion
            .map { clamp($0, 40) }
            .flatMap { $0.isEmpty ? nil : $0 }
        let quickReplies = followUpQuestion == nil
            ? []
            : response.quickReplies
                .map { clamp($0, 10) }
                .filter { !$0.isEmpty }
                .prefix(3)
        return DailyInsightResponse(
            title: title,
            body: body,
            evidence: Array(evidence),
            findings: Array(findings),
            actions: Array(actions),
            followUpQuestion: followUpQuestion,
            quickReplies: Array(quickReplies)
        )
    }

    private static func clamp(_ value: String, _ limit: Int) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit))
    }
}

/// 用户对某天分析的一次评价。纯本机信号：不上报给后端、不进 AI 请求体、
/// 不影响下一次分析怎么生成。存在的唯一理由是让用户能对着一条 AI 生成的
/// 结论说「这条不对」，而不是被迫默认它都是对的。
public enum AgentInsightRating: String, Codable, Equatable, Sendable {
    case helpful
    case notHelpful
}

public struct AgentInsightSnapshot: Codable, Equatable, Sendable {
    public let insight: DailyInsightResponse
    public let generatedAt: Date
    /// 生成这条建议的服务商名称，界面上必须标出来——用户有权知道
    /// 这几句话是本机规则写的还是发到某个云端模型换回来的。
    public let providerLabel: String
    public let sharedFields: [String]
    public let dataDigest: String
    /// 首页行动卡的落点。Optional 保证旧存档仍可解码。
    public let destination: AgentActionDestination?
    /// 缺省为 nil；`var` 是因为它要能在不重新生成分析的情况下单独更新。
    /// 结构体没有自定义 `Codable`，Swift 会把这个 Optional 字段自动当
    /// `decodeIfPresent` 处理，所以旧存档里没有这个键也能正常解出来。
    public var rating: AgentInsightRating?

    public init(
        insight: DailyInsightResponse,
        generatedAt: Date,
        providerLabel: String,
        sharedFields: [String],
        dataDigest: String,
        destination: AgentActionDestination? = nil,
        rating: AgentInsightRating? = nil
    ) {
        self.insight = insight
        self.generatedAt = generatedAt
        self.providerLabel = providerLabel
        self.sharedFields = sharedFields
        self.dataDigest = dataDigest
        self.destination = destination
        self.rating = rating
    }
}

public enum AutoInsightPolicy {
    /// 同一天数据没变也会到点重跑一次：早上七点的「今天」和晚上九点的
    /// 「今天」该说的话不一样。
    public static let staleAfter: TimeInterval = 6 * 60 * 60

    public struct Conditions: Equatable, Sendable {
        public let isEnabled: Bool
        public let isCloudProvider: Bool
        public let isMockAccount: Bool
        public let isRefreshing: Bool
        public let hasAPIKey: Bool

        public init(
            isEnabled: Bool,
            isCloudProvider: Bool,
            isMockAccount: Bool,
            isRefreshing: Bool,
            hasAPIKey: Bool
        ) {
            self.isEnabled = isEnabled
            self.isCloudProvider = isCloudProvider
            self.isMockAccount = isMockAccount
            self.isRefreshing = isRefreshing
            self.hasAPIKey = hasAPIKey
        }
    }

    public static func shouldRefresh(
        conditions: Conditions,
        input: AgentInsightInput,
        snapshot: AgentInsightSnapshot?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        guard
            conditions.isEnabled,
            conditions.isCloudProvider,
            conditions.hasAPIKey,
            !conditions.isMockAccount,
            !conditions.isRefreshing,
            input.hasEnoughSignal
        else {
            return false
        }
        guard let snapshot else { return true }
        if snapshot.dataDigest != input.dataDigest { return true }
        if !calendar.isDate(snapshot.generatedAt, inSameDayAs: now) { return true }
        return now.timeIntervalSince(snapshot.generatedAt) >= staleAfter
    }
}

/// 一个「跨过去了」的节点，判定口径一律是相对用户自己近 7 天的基线。
///
/// 这里刻意不做「一万步达成」那种绝对目标：用户从没在这个 App 里设过
/// 步数目标，拿一个写死的数字宣布他「达成了」，是替他定义什么算好。
/// 基线是他自己走出来的，跨过去才是他自己的节点。
///
/// HRV 不在其列。它敏感但不特异：一次升高可能是昨晚少喝了一杯，也可能
/// 只是腕表贴合得更好，把它说成用户「做到了」什么是在替一次波动编故事。
/// 静息心率留着——它日内波动小得多，连着几天降下来才推得动这条阈值。
public enum HealthMilestone: String, Codable, Equatable, Sendable, CaseIterable {
    case steps
    case sleep
    case restingHeartRate
    // 只为旧记录解码保留；MilestonePolicy 不再生成新的 HRV 里程碑。
    case heartRateVariability
}

/// 什么时候值得为一次新同步单独推一条洞察。
public enum MilestonePolicy {
    /// 一天最多几条事件洞察。每条都是一次云端调用，也都是一次打扰。
    public static let dailyLimit = 4

    /// 基线不足这么多天就不判定。两三天的平均值自身波动比要检出的变化
    /// 还大，拿它当基线只会天天报节点。
    public static let minimumBaselineDays = 3

    // 阈值集中放在这里。生理数据没有放之四海皆准的界，真机上跑几天
    // 觉得太吵或太钝，改的是这几行，不是判定逻辑。
    public static let stepsRatio = 1.3
    /// 比例之外还要求一个绝对增量：基线 300 步的人走到 400 步也满足
    /// 1.3 倍，但那不是节点，那是基线本身没意义。
    public static let stepsMinimumGain = 2000
    public static let sleepGainMinutes = 45
    public static let restingHeartRateDrop = 4

    /// 命中的节点，按推送优先级排序。
    ///
    /// 顺序是刻意的：步数和睡眠是用户自己做出来的事，静息心率是身体的
    /// 反馈。一天只发得出几条时，先说他做到的那件。
    public static func detect(input: AgentInsightInput) -> [HealthMilestone] {
        guard
            let baseline = input.baseline,
            baseline.days >= minimumBaselineDays
        else {
            return []
        }

        var hits: [HealthMilestone] = []
        if let today = input.today.steps,
           let base = baseline.steps,
           base > 0,
           Double(today) >= Double(base) * stepsRatio,
           today - base >= stepsMinimumGain
        {
            hits.append(.steps)
        }
        if let today = input.today.sleepMinutes,
           let base = baseline.sleepMinutes,
           base > 0,
           today - base >= sleepGainMinutes
        {
            hits.append(.sleep)
        }
        if let today = input.today.restingHeartRate,
           let base = baseline.restingHeartRate,
           base > 0,
           base - today >= restingHeartRateDrop
        {
            hits.append(.restingHeartRate)
        }
        return hits
    }

    /// 这次同步该推哪一条。今天已经推过的那一类不再推，总量到顶就停。
    public static func nextToDeliver(
        candidates: [HealthMilestone],
        deliveredToday: [HealthMilestone]
    ) -> HealthMilestone? {
        guard deliveredToday.count < dailyLimit else { return nil }
        return candidates.first { !deliveredToday.contains($0) }
    }
}

public extension HealthMilestone {
    func title(language: AppLanguage = LocalizationStore.shared.current) -> String {
        L("milestone.\(rawValue).title", language: language)
    }

    /// 正文里今天和基线两个数都要出现。只说「比平时高」用户没法核对，
    /// 而这条推送的全部可信度就在于他能对着数字点头。
    func body(
        input: AgentInsightInput,
        language: AppLanguage = LocalizationStore.shared.current
    ) -> String? {
        guard let baseline = input.baseline else { return nil }
        let key = "milestone.\(rawValue).body"
        return switch self {
        case .steps:
            zip(input.today.steps, baseline.steps).map {
                L(key, language: language, "\($0)", "\($1)")
            }
        case .sleep:
            zip(input.today.sleepMinutes, baseline.sleepMinutes).map {
                L(
                    key,
                    language: language,
                    HealthMilestone.hoursAndMinutes($0, language: language),
                    HealthMilestone.hoursAndMinutes($1, language: language)
                )
            }
        case .restingHeartRate:
            zip(input.today.restingHeartRate, baseline.restingHeartRate).map {
                L(key, language: language, "\($0)", "\($1)")
            }
        case .heartRateVariability:
            zip(input.today.hrvMilliseconds, baseline.hrvMilliseconds).map {
                L(key, language: language, "\($0)", "\($1)")
            }
        }
    }

    private static func hoursAndMinutes(
        _ minutes: Int,
        language: AppLanguage
    ) -> String {
        L(
            "milestone.duration",
            language: language,
            "\(minutes / 60)",
            "\(minutes % 60)"
        )
    }
}

/// 两个可选值都在才算数。`if let` 嵌套四遍读起来比判定本身还长。
private func zip<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}

/// 照片估热量走的是和「每日洞察」同一套路子：一次性提示 + 严格 JSON +
/// 事后清洗。区别只在输入是图片，而且允许多张——一顿饭常常分几个盘子拍。
public enum MealVisionPrompt {
    public static func systemMessage(
        language: AppLanguage = LocalizationStore.shared.current
    ) -> String {
        L("ai.prompt.mealVisionSystem", language: language) + " "
            + L("ai.prompt.mealVisionGroups", language: language)
    }

    public static func userMessage(
        imageCount: Int,
        language: AppLanguage = LocalizationStore.shared.current
    ) -> String {
        L("ai.prompt.mealVisionUser", language: language, "\(max(1, imageCount))")
    }
}

public enum MealVisionParser {
    /// 一餐最多留 8 项。再多不是识别得细，是模型把一盘炒饭拆成了
    /// 米、蛋、葱、油——用户改不动，也没人愿意逐条确认。
    public static let maximumItemCount = 8

    /// 一次识别的三种结局。分开是因为界面该说的话完全不同：
    /// 「照片里没有食物」是让人换张照片，「模型没按格式答」是让人重试或换模型。
    /// 以前两者都退化成 `nil`，界面只能说一句「无法识别的响应」。
    public enum Outcome: Equatable, Sendable {
        case meal(MealAnalysisResponse)
        /// 模型看懂了，并且说这不是食物。
        case notFood
        /// 模型答了，但答的东西没法当结果用。
        case unparseable
    }

    /// 明确表示「这不是食物」的键。模型各家用词不同，都认。
    private static let notFoodFlags = ["isfood", "hasfood", "containsfood", "food"]
    private static let negatedNotFoodFlags = ["notfood", "nofood", "isnotfood"]

    /// 条目数组可能叫什么。
    private static let itemKeys = ["items", "foods", "dishes", "list", "results", "data"]

    public static func parse(_ raw: String) -> MealAnalysisResponse? {
        if case let .meal(response) = outcome(raw) { return response }
        return nil
    }

    /// 容错解析。
    ///
    /// 视觉模型的回答格式各家各样，也随版本漂：套 ```json 围栏、前后带一段
    /// 解释、顶层直接给数组、数字写成字符串、键名叫 `calories` 而不是
    /// `caloriesPerUnit`。这些都不是「无法识别的响应」，只是没长成我们
    /// 最初假设的那一种。严格解析把它们一律判死，用户看到的是一句无从下手
    /// 的报错——而照片是好的、模型也答对了。
    ///
    /// 所以这里先把 JSON 从文本里抠出来，再按同义键取值；真正拿不到东西时
    /// 才回 `.unparseable`。
    public static func outcome(_ raw: String) -> Outcome {
        guard let object = firstJSONObject(in: raw) else {
            return raw.isEmpty ? .unparseable : .unparseable
        }
        if isNotFood(object) { return .notFood }

        // 找没找到「条目容器」和「容器里有没有东西」是两件事：给了空数组
        // 是模型在说「没看到食物」，压根没有这个键才是没法当结果用。
        var rawItems: [[String: Any]] = []
        var foundContainer = false
        if let list = object["__topLevelArray"] as? [[String: Any]] {
            rawItems = list
            foundContainer = true
        } else if let key = itemKeys.compactMap({ normalizedKey($0, in: object) })
            .first(where: { object[$0] is [Any] }) {
            rawItems = (object[key] as? [[String: Any]]) ?? []
            foundContainer = true
        } else if object.keys.contains(where: { normalize($0) == "name" || normalize($0) == "food" }) {
            // 只给了一道菜、没有外层数组。
            rawItems = [object]
            foundContainer = true
        }

        let items = rawItems.compactMap(item(from:))
        guard !items.isEmpty else {
            // 有容器但一条都读不出来：模型说的是「这里没有食物」。
            return foundContainer ? .notFood : .unparseable
        }

        let response = MealAnalysisResponse(
            title: string(object, "title", "name", "meal", "dish") ?? "",
            items: items,
            visibleGroups: groups(object),
            balanceConfidence: number(object, "balanceconfidence", "balance", "confidence")
        )
        guard let cleaned = sanitized(response) else { return .unparseable }
        return .meal(cleaned)
    }

    private static func item(from raw: [String: Any]) -> MealAnalysisItem? {
        guard let name = string(raw, "name", "food", "item", "label", "title") else {
            return nil
        }
        // 热量可能是「每份多少」也可能是「这一项一共多少」。给了总量和份量
        // 时换算回单位热量，否则一份三个鸡蛋会被记成三倍。
        let quantity = number(raw, "quantity", "count", "amount", "servings", "portions") ?? 1
        let perUnit = number(raw, "caloriesperunit", "kcalperunit", "percalories")
        let total = number(raw, "calories", "kcal", "energy", "totalcalories", "caloriestotal")
        let calories: Double?
        if let perUnit {
            calories = perUnit
        } else if let total, quantity > 0 {
            calories = total / quantity
        } else {
            calories = total
        }
        guard let calories else { return nil }
        return MealAnalysisItem(
            name: name,
            quantity: quantity,
            unit: string(raw, "unit", "units", "portion", "measure") ?? "",
            caloriesPerUnit: Int(calories.rounded()),
            confidence: number(raw, "confidence", "certainty", "score") ?? 0.5
        )
    }

    private static func groups(_ object: [String: Any]) -> [MealFoodGroup]? {
        let key = ["visiblegroups", "groups", "foodgroups"].first {
            object[normalizedKey($0, in: object) ?? ""] is [Any]
        }
        guard
            let key,
            let actual = normalizedKey(key, in: object),
            let list = object[actual] as? [Any]
        else {
            return nil
        }
        let groups = list
            .compactMap { $0 as? String }
            .compactMap(MealFoodGroup.init(rawValue:))
            .filter { $0 != .unknown }
        return groups.isEmpty ? nil : groups
    }

    /// 模型说「这不是食物」的几种写法：`isFood: false`、`notFood: true`、
    /// 或者 `food: "none"`。
    private static func isNotFood(_ object: [String: Any]) -> Bool {
        for flag in notFoodFlags {
            guard let key = normalizedKey(flag, in: object) else { continue }
            if let value = object[key] as? Bool { return !value }
            if let text = object[key] as? String {
                let lowered = text.lowercased()
                if ["false", "no", "none", "null", "否", "无"].contains(lowered) { return true }
            }
        }
        for flag in negatedNotFoodFlags {
            guard let key = normalizedKey(flag, in: object) else { continue }
            if let value = object[key] as? Bool, value { return true }
        }
        return false
    }

    /// 从一段可能夹着散文和 ``` 围栏的文本里抠出第一个 JSON。顶层是数组时
    /// 包一层，后面按同一个字典路径处理。
    private static func firstJSONObject(in raw: String) -> [String: Any]? {
        let candidates = [
            substring(of: raw, open: "{", close: "}"),
            substring(of: raw, open: "[", close: "]"),
        ].compactMap { $0 }
        for candidate in candidates {
            guard let data = candidate.data(using: .utf8) else { continue }
            let parsed = try? JSONSerialization.jsonObject(with: data)
            if let object = parsed as? [String: Any] { return object }
            if let array = parsed as? [[String: Any]] {
                return ["__topLevelArray": array]
            }
        }
        return nil
    }

    private static func substring(of raw: String, open: Character, close: Character) -> String? {
        guard
            let start = raw.firstIndex(of: open),
            let end = raw.lastIndex(of: close),
            start < end
        else {
            return nil
        }
        return String(raw[start...end])
    }

    /// 键名比对一律去掉下划线、连字符和大小写差异：`calories_per_unit`、
    /// `caloriesPerUnit`、`CaloriesPerUnit` 是同一个键。
    private static func normalize(_ key: String) -> String {
        key.lowercased()
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    private static func normalizedKey(_ wanted: String, in object: [String: Any]) -> String? {
        let target = normalize(wanted)
        return object.keys.first { normalize($0) == target }
    }

    private static func string(_ object: [String: Any], _ keys: String...) -> String? {
        for key in keys {
            guard let actual = normalizedKey(key, in: object) else { continue }
            if let value = object[actual] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    /// 数字可能是数字，也可能是 `"500"`、`"500 kcal"`、`"约 500"`。
    private static func number(_ object: [String: Any], _ keys: String...) -> Double? {
        for key in keys {
            guard let actual = normalizedKey(key, in: object) else { continue }
            if let value = object[actual] as? Double { return value }
            if let value = object[actual] as? Int { return Double(value) }
            if let text = object[actual] as? String {
                let digits = text.replacingOccurrences(
                    of: "[^0-9.\\-]",
                    with: "",
                    options: .regularExpression
                )
                if let value = Double(digits) { return value }
            }
        }
        return nil
    }

    /// 模型给出的数字直接进"今天吃了多少卡"，所以每个字段都得落回
    /// 人能核对的范围：份量必须为正，单项热量卡在 1…3000 kcal，
    /// 一个负数或者 99999 会把当天的营养汇总整条带偏。
    public static func sanitized(
        _ response: MealAnalysisResponse
    ) -> MealAnalysisResponse? {
        let items = response.items
            .compactMap { item -> MealAnalysisItem? in
                let name = clamp(item.name, 20)
                guard !name.isEmpty, item.quantity > 0, item.caloriesPerUnit > 0 else {
                    return nil
                }
                let unit = clamp(item.unit, 8)
                return MealAnalysisItem(
                    name: name,
                    quantity: min(item.quantity, 20),
                    unit: unit.isEmpty ? L("meal.unit.serving") : unit,
                    caloriesPerUnit: min(item.caloriesPerUnit, 3_000),
                    confidence: min(max(item.confidence, 0), 1)
                )
            }
            .prefix(maximumItemCount)
        guard !items.isEmpty else { return nil }
        let title = clamp(response.title, 20)
        return MealAnalysisResponse(
            title: title.isEmpty ? L("meal.title") : title,
            items: Array(items),
            visibleGroups: response.visibleGroups?.filter { $0 != .unknown },
            balanceConfidence: response.balanceConfidence.map { min(max($0, 0), 1) }
        )
    }

    private static func clamp(_ value: String, _ limit: Int) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit))
    }
}

/// 「较晚用餐可能影响今晚入睡」这句话过去是无条件挂在记录页上的：中午十二点
/// 记一盘饭，它照说不误。有了用户自己选的用餐时间之后，它可以只在真的晚时出现。
public enum MealTimingInsight {
    /// 距离入睡不足这么久的一餐，才值得提一句。
    public static let lateWindow: TimeInterval = 3 * 3_600

    /// 判据优先用本人的入睡时刻——有人十点睡，有人两点睡，同一顿十点的饭
    /// 对这两个人不是一回事。没有睡眠记录时退回 21 点这个保守阈值：
    /// 宁可少说一句，也不要对着午饭说"较晚用餐"。
    public static func isLateMeal(
        mealTime: Date,
        usualBedtime: Date?,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Bool {
        guard let usualBedtime else {
            return calendar.component(.hour, from: mealTime) >= 21
        }
        let bedtime = calendar.dateComponents([.hour, .minute], from: usualBedtime)
        guard
            let hour = bedtime.hour,
            let minute = bedtime.minute,
            var tonight = calendar.date(
                bySettingHour: hour,
                minute: minute,
                second: 0,
                of: calendar.startOfDay(for: mealTime)
            )
        else {
            return false
        }
        // 凌晨入睡的人，那个时刻属于第二天——否则"今天 01:00"永远早于
        // 这顿饭，每一餐都会被算成睡前一小时吃的。
        if hour < 12, tonight < mealTime {
            tonight = calendar.date(byAdding: .day, value: 1, to: tonight) ?? tonight
        }
        return tonight.timeIntervalSince(mealTime) < lateWindow
    }
}

/// 晚餐时机对本人夜间心率的实际影响。「较晚用餐可能影响入睡」是人群常识；
/// 用餐时间和夜间最低心率都在手上之后，这句话可以换成本人的数字——
/// 这也是 n-of-1 自我实验的最小闭环：改一改晚餐时间，看自己的夜里怎么变。
public enum MealTimingEvidence {
    public struct Comparison: Equatable, Sendable {
        public let lateNights: Int
        public let earlierNights: Int
        public let lateMedianNightlyLow: Int
        public let earlierMedianNightlyLow: Int
    }

    /// 差距小于这个数不下结论——夜间最低心率本身就有几拍的日常波动，
    /// 拿噪声当证据比没有证据更糟。
    public static let minimumMeaningfulDelta = 2

    /// 桶里至少几晚才开口。
    public static let minimumNightsPerBucket = 3

    /// 历史里还没有逐日入睡时刻（睡眠时刻落盘是排期中的 L1-2a），所以
    /// 晚/早的分界暂用 21 点钟点判据，与 `MealTimingInsight` 无睡眠数据时
    /// 的兜底一致；时刻落盘后应换成"距本人入睡 3 小时"。
    public static func compare(
        meals: [MealRecord],
        history: [DailyHealthRecord],
        lateHour: Int = 21,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Comparison? {
        // 一晚的记录挂在醒来那天（夜间窗口是 startOfDay 前后拉出来的），
        // 所以它对应的晚餐在前一个自然日。
        var lastMealHourByDay: [Date: Int] = [:]
        for meal in meals {
            let day = calendar.startOfDay(for: meal.timestamp)
            let hour = calendar.component(.hour, from: meal.timestamp)
            lastMealHourByDay[day] = max(lastMealHourByDay[day] ?? 0, hour)
        }

        var late: [Int] = []
        var earlier: [Int] = []
        for record in history {
            guard
                let nightlyLow = record.nightlyLowHeartRate,
                let previousDay = calendar.date(
                    byAdding: .day,
                    value: -1,
                    to: calendar.startOfDay(for: record.date)
                ),
                // 没记录晚餐的夜晚不算"早吃"：没打卡不等于没吃。
                let lastMealHour = lastMealHourByDay[previousDay]
            else {
                continue
            }
            if lastMealHour >= lateHour {
                late.append(nightlyLow)
            } else {
                earlier.append(nightlyLow)
            }
        }

        guard
            late.count >= minimumNightsPerBucket,
            earlier.count >= minimumNightsPerBucket
        else {
            return nil
        }
        let lateMedian = median(late)
        let earlierMedian = median(earlier)
        // 只在"晚吃更糟"成立时开口。反向差距（晚吃反而更低）更可能是
        // 混杂因素，不值得当成"晚吃有益"讲出去。
        guard lateMedian - earlierMedian >= minimumMeaningfulDelta else {
            return nil
        }
        return Comparison(
            lateNights: late.count,
            earlierNights: earlier.count,
            lateMedianNightlyLow: lateMedian,
            earlierMedianNightlyLow: earlierMedian
        )
    }

    private static func median(_ values: [Int]) -> Int {
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2)
            ? (sorted[mid - 1] + sorted[mid]) / 2
            : sorted[mid]
    }
}

/// AHDS 导出：把当前状态渲染成 aster-health-mcp 标准的 JSON 对象。
/// App 由此成为该标准的第一个 conformant producer——导出文件可直接喂给
/// 参考 MCP server（ASTER_HEALTH_EXPORT），在 Claude Desktop 里对话。
///
/// 规则与 schema 一致：缺失就是缺失（凑不齐 drivers 就不导出语义对象，
/// 绝不补 0）；每个派生值带算法版本；口径进概念名。
/// 恢复分算法的唯一身份。三处引用它：AHDS 导出的 `algorithm`、
/// PrivateAgent 证据链的 provenance 标签、AppStore 的重算迁移闸门。
///
/// 改 `updateRecoveryScore`/`DailyHealthRecord.recoveryScore` 的任何语义时
/// `version` 必须 +1——消费方靠它决定历史是否需要重算。曾经这个版本号有
/// 三份各说各话的定义（`"2"` / `"aster-recovery-v1"` / 迁移整数），
/// 契约的全部价值在于可信，所以只留一份。
public enum RecoveryAlgorithm {
    public static let id = "aster-recovery"
    /// v3：HRV 改在对数尺度上比基线（lnRMSSD），三项从等权平均改为
    /// 0.50/0.30/0.20 加权并按缺项重新归一化。
    /// v4：基线窗口 14 天拉到 28 天。窗口变了，同一天的偏离就换了参照，
    /// 分数跟着变。
    ///
    /// 每一条都改变了历史分数的含义，所以必须让 `recomputeRecoveryScores`
    /// 重放整段历史。`.hrvDecliningMultiDay` 那面旗不在此列——它只提示，
    /// 不进分数，加它的时候版本号没有动。
    public static let version = 4
    /// 人读的标签，如 `aster-recovery-v2`。
    public static var label: String { "\(id)-v\(version)" }
}

public enum AHDSExport {
    public static let schemaVersion = 1

    public struct Signal: Codable, Equatable, Sendable {
        public let concept: String
        public let statement: String
        public let magnitudeSD: Double?

        enum CodingKeys: String, CodingKey {
            case concept, statement
            case magnitudeSD = "magnitude_sd"
        }
    }

    public struct Algorithm: Codable, Equatable, Sendable {
        public let id: String
        public let version: String
    }

    public struct Semantic: Codable, Equatable, Sendable {
        public let schemaVersion: Int
        public let concept: String
        public let state: String
        public let score: Double?
        public let confidence: String
        public let drivers: [Signal]
        public let counterSignals: [Signal]
        public let validFrom: Date
        public let algorithm: Algorithm

        enum CodingKeys: String, CodingKey {
            case schemaVersion = "schema_version"
            case concept, state, score, confidence, drivers
            case counterSignals = "counter_signals"
            case validFrom = "valid_from"
            case algorithm
        }
    }

    // MARK: - Layer 1/2 值类型（逐字段对齐 ahds/schemas）

    /// `time` / `period`。`timezone` 是 IANA 区名，取自导出时用的日历——
    /// 本地时分桶是消费方的事，生产者不预先分桶。
    public struct TimeRange: Codable, Equatable, Sendable {
        public let start: Date
        /// 瞬时观测没有终点。`period` 那边是必填。
        public let end: Date?
        public let timezone: String
    }

    /// 值从哪来是值的一部分含义。`method` 是 AHDS 的六值之一；
    /// `aster_derived` 必须带算法版本，否则派生值无法跨时间信任。
    public struct Provenance: Codable, Equatable, Sendable {
        public let source: String
        public let device: String?
        public let method: String
        public let algorithm: Algorithm?
        public let sourceRecordID: String?

        enum CodingKeys: String, CodingKey {
            case source, device, method, algorithm
            case sourceRecordID = "source_record_id"
        }
    }

    /// 覆盖率与置信度都是 0–1 的数——注意这里和 `Semantic.confidence`
    /// 的字符串档位不是同一个东西。缺就是缺，不填 0 充数。
    public struct Quality: Codable, Equatable, Sendable {
        public let coverage: Double?
        public let confidence: Double?
    }

    public struct HealthObservation: Codable, Equatable, Sendable {
        public let schemaVersion: Int
        public let id: String
        public let concept: String
        public let value: Double
        public let unit: String
        public let time: TimeRange
        public let provenance: Provenance
        public let quality: Quality?

        enum CodingKeys: String, CodingKey {
            case schemaVersion = "schema_version"
            case id, concept, value, unit, time, provenance, quality
        }
    }

    /// 派生值的基线。`method_matched` 与 `source_matched` 各回答一半：
    /// 混了 RMSSD 和 SDNN 的基线是范畴错误，混了两块表的基线是未验证的等价。
    public struct Baseline: Codable, Equatable, Sendable {
        public let days: Int
        public let value: Double
        public let methodMatched: Bool
        public let sourceMatched: Bool

        enum CodingKeys: String, CodingKey {
            case days, value
            case methodMatched = "method_matched"
            case sourceMatched = "source_matched"
        }
    }

    public struct DerivedMetric: Codable, Equatable, Sendable {
        public let schemaVersion: Int
        public let concept: String
        public let value: Double
        public let unit: String
        public let period: TimeRange
        public let baseline: Baseline?
        public let deviation: Double?
        public let evidence: [String]
        public let algorithm: Algorithm
        public let quality: Quality?

        enum CodingKeys: String, CodingKey {
            case schemaVersion = "schema_version"
            case concept, value, unit, period, baseline, deviation, evidence
            case algorithm, quality
        }
    }

    public struct Export: Codable, Equatable, Sendable {
        public let semantics: [Semantic]
        public let derived: [DerivedMetric]
        public let observations: [HealthObservation]
    }

    /// 恢复状态的语义对象。今天的读数或基线不足以解释这个分数时返回 nil——
    /// schema 规定无 driver 的判决不合规，宁可不导出。
    public static func recoverySemantic(
        from state: AsterState,
        at now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> Semantic? {
        guard state.hasRecoveryScore else { return nil }
        let history = state.healthHistory
        guard
            let today = history.last(where: {
                calendar.isDate($0.date, inSameDayAs: now)
            })
        else {
            return nil
        }
        let baseline = RecoveryBaseline.make(
            history: history,
            excluding: now,
            calendar: calendar,
            matchingHRVMethod: today.hrvMethod,
            matchingHRVSource: today.projectedHRVSource
        )

        var drivers: [Signal] = []
        var counters: [Signal] = []

        /// `value` 是给人看的读数（原始单位），`comparedAs` 是拿去和基线比的值。
        ///
        /// 两者通常相同，HRV 除外：它的基线活在对数尺度上（见
        /// `RecoveryBaseline.hrvBaselineValue`），statement 里仍要写毫秒。
        /// 不分开这两个角色，就会拿 30 ms 去和 ln 基线比，算出一个荒谬的 SD。
        func classify(
            concept: String,
            value: Double,
            comparedAs: Double? = nil,
            baseline: RobustBaseline?,
            unit: String,
            lowerIsWorse: Bool
        ) {
            let comparable = comparedAs ?? value
            guard let baseline, let z = baseline.robustZ(comparable) else { return }
            let direction = comparable >= baseline.center ? "above" : "below"
            let signal = Signal(
                concept: concept,
                statement: "\(concept) \(String(format: "%.0f", value)) \(unit), "
                    + "\(String(format: "%.1f", abs(z))) SD \(direction) "
                    + "\(baseline.sampleCount)-day baseline",
                magnitudeSD: (z * 10).rounded() / 10
            )
            let isWorse = lowerIsWorse
                ? comparable < baseline.center
                : comparable > baseline.center
            // 偏离超过自身日常波动才算 driver；范围内的是 counter-signal。
            if abs(z) >= 1, isWorse {
                drivers.append(signal)
            } else {
                counters.append(signal)
            }
        }

        // 非正数读数没有对数，和它进不了基线是同一条规矩——那时整条信号
        // 不出现，而不是退回拿毫秒去和 ln 基线比。
        if let hrv = today.hrvMilliseconds,
           let comparable = RecoveryBaseline.hrvBaselineValue(Double(hrv)) {
            // 概念名用 Layer 1 的口径名。原来 RMSSD 一律标成 nightly_hrv_rmssd
            // 是在冒充 provenance——注册表里那个概念的生产者是 Aster 的
            // RRIntervalAnalysis，Fitbit 给的 RMSSD 不是它算的。
            let concept = today.hrvMethod == .rmssd ? "hrv_rmssd" : "hrv_sdnn"
            classify(
                concept: concept,
                value: Double(hrv),
                comparedAs: comparable,
                baseline: baseline.hrv,
                unit: "ms",
                lowerIsWorse: true
            )
        }
        if let rhr = today.restingHeartRate {
            classify(concept: "resting_heart_rate", value: Double(rhr), baseline: baseline.restingHeartRate, unit: "bpm", lowerIsWorse: false)
        }
        if let sleep = today.sleepMinutes {
            // 概念名用注册表里的 `sleep_session`——未注册的名字过得了正则，
            // 过不了消费方的查表。
            classify(concept: "sleep_session", value: Double(sleep), baseline: baseline.sleepMinutes, unit: "min", lowerIsWorse: true)
        }

        guard !drivers.isEmpty || !counters.isEmpty else { return nil }
        // 没有任何"更糟"信号时，分数本身就是被 counter-signal 解释的：
        // 全部在基线范围内 → 状态好。把 counters 升为 drivers 语义仍然成立。
        let effectiveDrivers = drivers.isEmpty ? counters : drivers
        let effectiveCounters = drivers.isEmpty ? [] : counters

        // 档位复用 App 里那一份判定：导出说 "good"，App 上就得是"良好"。
        return Semantic(
            schemaVersion: schemaVersion,
            concept: "recovery_state",
            state: RecoveryLevel(score: state.recovery.score).rawValue,
            score: Double(state.recovery.score),
            confidence: baseline.dayCount >= 7 ? "medium" : "low",
            drivers: effectiveDrivers,
            counterSignals: effectiveCounters,
            validFrom: now,
            algorithm: Algorithm(
                id: RecoveryAlgorithm.id,
                version: String(RecoveryAlgorithm.version)
            )
        )
    }

    /// 完整导出文件（参考 server 的 ASTER_HEALTH_EXPORT 输入格式）。
    public static func exportJSON(
        from state: AsterState,
        at now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> Data? {
        let semantics = [recoverySemantic(from: state, at: now, calendar: calendar)]
            .compactMap { $0 }
        guard !semantics.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(
            Export(
                semantics: semantics,
                derived: derivedMetrics(from: state, at: now, calendar: calendar),
                observations: observations(from: state, at: now, calendar: calendar)
            )
        )
    }

    // MARK: - Layer 1：观测

    /// 写入侧的稳定 id → AHDS 的 `provenance.source`。**白名单**：认不出的
    /// 来源直接省略这条观测，不把任意显示串 slugify 成一个看起来像标识的东西。
    static func ahdsSource(_ id: String) -> String? {
        switch id {
        case HealthSourceID.appleHealth: "apple_health"
        case HealthSourceID.googleFitbit: "fitbit"
        case HealthSourceID.band: "ble_strap"
        default: nil
        }
    }

    /// 这条观测是怎么来的。臂带那条是 Aster 从逐拍 RR 自算的，
    /// 所以是 `aster_derived` 并必须带算法版本；另外两家是厂商黑盒。
    static func ahdsMethod(_ id: String) -> (method: String, algorithm: Algorithm?) {
        if id == HealthSourceID.band {
            return (
                "aster_derived",
                Algorithm(
                    id: RRIntervalAnalysis.NightlyHRVAlgorithm.id,
                    version: String(RRIntervalAnalysis.NightlyHRVAlgorithm.version)
                )
            )
        }
        return ("vendor_derived", nil)
    }

    static func conceptName(_ method: HRVMeasurementMethod) -> String {
        method == .rmssd ? "hrv_rmssd" : "hrv_sdnn"
    }

    /// 稳定 ID，供 derived 的 evidence 交叉引用。
    /// 用可读复合串而不是哈希——旁边的 provenance 本来就写着来源和时间，
    /// 哈希什么也藏不住，只是让人对不上号。
    static func observationID(_ observation: HRVObservation) -> String {
        let source = ahdsSource(observation.source) ?? "unknown"
        return "obs-\(source)-\(observation.method.rawValue)-"
            + "\(Int(observation.observedAt.timeIntervalSince1970))"
    }

    /// 当天全部 HRV 观测。多源日在这里是三条并列——这是导出侧
    /// 「不选赢家」的形态，与首页那张分轨卡说的是同一件事。
    public static func observations(
        from state: AsterState,
        at now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> [HealthObservation] {
        guard
            let today = state.healthHistory.last(where: {
                calendar.isDate($0.date, inSameDayAs: now)
            })
        else { return [] }

        return today.hrvObservations.compactMap { observation in
            guard let source = ahdsSource(observation.source) else { return nil }
            let kind = ahdsMethod(observation.source)
            return HealthObservation(
                schemaVersion: schemaVersion,
                id: observationID(observation),
                concept: conceptName(observation.method),
                value: Double(observation.value),
                unit: "ms",
                time: TimeRange(
                    start: observation.observedAt,
                    end: nil,
                    timezone: calendar.timeZone.identifier
                ),
                provenance: Provenance(
                    source: source,
                    device: nil,
                    method: kind.method,
                    algorithm: kind.algorithm,
                    sourceRecordID: observation.rawEnvelopeID
                ),
                quality: observation.coverage.map { Quality(coverage: $0, confidence: nil) }
            )
        }
    }

    // MARK: - Layer 2：派生

    /// 目前只有一条真实生产者：臂带整夜 RMSSD（`RRIntervalAnalysis`）。
    /// 注册表的门槛是「有真实生产者才进表」，导出这边同样守它——
    /// 厂商给的 RMSSD 不是 Aster 算的，不冒充 `nightly_hrv_rmssd`。
    public static func derivedMetrics(
        from state: AsterState,
        at now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> [DerivedMetric] {
        let history = state.healthHistory
        guard
            let today = history.last(where: {
                calendar.isDate($0.date, inSameDayAs: now)
            }),
            let band = today.hrvObservations.first(where: {
                $0.source == HealthSourceID.band && $0.method == .rmssd
            })
        else { return [] }

        // 基线按同口径同来源取——这正是 source_matched 为真的含义。
        let personal = RecoveryBaseline.make(
            history: history,
            excluding: now,
            calendar: calendar,
            matchingHRVMethod: band.method,
            matchingHRVSource: band.source
        )

        return [
            DerivedMetric(
                schemaVersion: schemaVersion,
                concept: "nightly_hrv_rmssd",
                value: Double(band.value),
                unit: "ms",
                period: TimeRange(
                    start: calendar.startOfDay(for: band.observedAt),
                    end: band.observedAt,
                    timezone: calendar.timeZone.identifier
                ),
                // 基线内部是 ln(ms)，这里导出的字段单位是 ms——换算回来再写。
                baseline: zip(personal.hrv, personal.hrvMilliseconds).map {
                    Baseline(
                        days: $0.sampleCount,
                        value: $1,
                        methodMatched: true,
                        // 照实写。旧档没有观测也就没有来源，它们仍进基线，
                        // 但那时这里是 false——说成 true 就是伪造 provenance。
                        sourceMatched: personal.hrvSourceMatched
                    )
                },
                deviation: personal.hrvMilliseconds.map { Double(band.value) - $0 },
                evidence: [observationID(band)],
                algorithm: Algorithm(
                    id: RRIntervalAnalysis.NightlyHRVAlgorithm.id,
                    version: String(RRIntervalAnalysis.NightlyHRVAlgorithm.version)
                ),
                quality: Quality(coverage: band.coverage, confidence: nil)
            ),
        ]
    }
}
