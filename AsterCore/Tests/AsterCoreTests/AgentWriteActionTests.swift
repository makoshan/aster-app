import Foundation
import Testing
@testable import AsterCore

@Suite("Conversational data entry")
struct AgentWriteActionTests {
    private let calendar = Calendar.autoupdatingCurrent

    private func markup(_ json: String) -> String {
        "好的，我会补记这一晚。<pulse_action>\(json)</pulse_action>"
    }

    private func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = .current
        return formatter.string(from: date)
    }

    /// 「今天 07:10 醒、昨晚 23:30 睡」——忘戴手表那天用户唯一能提供的东西。
    private func lastNight(
        now: Date
    ) -> (bedtime: Date, wakeTime: Date) {
        let wake = calendar.date(
            bySettingHour: 7,
            minute: 10,
            second: 0,
            of: now
        ) ?? now
        let bed = wake.addingTimeInterval(-7.5 * 3_600)
        return (bed, wake)
    }

    private var now: Date {
        // 固定在中午，这样「昨晚睡眠」永远落在过去。
        calendar.date(
            bySettingHour: 12,
            minute: 0,
            second: 0,
            of: Date(timeIntervalSince1970: 1_800_000_000)
        ) ?? Date(timeIntervalSince1970: 1_800_000_000)
    }

    // MARK: - 解析

    @Test("提示词里给模型看的示例，必须真的能被解析器读懂")
    func promptExamplesStayParseable() throws {
        let prompt = AgentActionPrompt.systemPromptSection(now: now)
        let examples = prompt
            .components(separatedBy: "\n")
            .filter { $0.contains("<pulse_action>") }

        // 提示词和解析器一漂移，用户看到的就是「AI 说记好了，其实什么都没写」。
        #expect(examples.count == 5)
        for example in examples {
            #expect(AgentActionParser.parse(example) != nil, "无法解析：\(example)")
        }
    }

    @Test("补记睡眠解析出的时刻按本地时区还原")
    func parsesSleepMarkup() throws {
        let night = lastNight(now: now)
        let action = try #require(
            AgentActionParser.parse(
                markup(
                    """
                    {"type":"record_sleep","bedtime":"\(iso(night.bedtime))",\
                    "wakeTime":"\(iso(night.wakeTime))"}
                    """
                )
            )
        )
        guard case let .recordSleep(bedtime, wakeTime) = action else {
            Issue.record("解析出的不是补记睡眠")
            return
        }
        #expect(abs(bedtime.timeIntervalSince(night.bedtime)) < 1)
        #expect(abs(wakeTime.timeIntervalSince(night.wakeTime)) < 1)
        #expect(action.title.contains("7 小时 30 分钟"))
    }

    @Test("没带时区偏移的时间按本机时区解释，不当成 UTC")
    func parsesLocalTimeWithoutOffset() throws {
        let action = try #require(
            AgentActionParser.parse(
                markup(
                    #"{"type":"record_nap","startedAt":"2026-08-04T13:10","endedAt":"2026-08-04T13:40"}"#
                )
            )
        )
        guard case let .recordNap(startedAt, _) = action else {
            Issue.record("解析出的不是补记小睡")
            return
        }
        // 用户说的 13:10 就是他本地的 13:10；当成 UTC 会把这一觉挪走好几个小时。
        #expect(calendar.component(.hour, from: startedAt) == 13)
        #expect(calendar.component(.minute, from: startedAt) == 10)
    }

    @Test("缺时间、缺名称、热量越界的提议一律不成立")
    func rejectsIncompleteProposals() {
        #expect(
            AgentActionParser.parse(markup(#"{"type":"record_sleep","bedtime":"昨晚"}"#)) == nil
        )
        #expect(
            AgentActionParser.parse(
                markup(#"{"type":"record_meal","calories":420,"at":"2026-08-04T12:30:00+08:00"}"#)
            ) == nil
        )
        #expect(
            AgentActionParser.parse(
                markup(
                    #"{"type":"record_meal","title":"沙拉","calories":90000,"at":"2026-08-04T12:30:00+08:00"}"#
                )
            ) == nil
        )
        #expect(AgentActionParser.parse(markup(#"{"type":"delete_everything"}"#)) == nil)
    }

    @Test("餐食不能伪装成时间线活动混进来")
    func activityCannotImpersonateAMeal() {
        // record_activity 不写热量；放行 kind=meal 会得到一条 0 kcal 的假餐食。
        #expect(
            AgentActionParser.parse(
                markup(
                    #"{"type":"record_activity","kind":"meal","title":"午餐","at":"2026-08-04T12:30:00+08:00"}"#
                )
            ) == nil
        )
        #expect(
            AgentActionParser.parse(
                markup(
                    #"{"type":"record_activity","kind":"movement","title":"快走 30 分钟","at":"2026-08-04T19:00:00+08:00"}"#
                )
            ) != nil
        )
    }

    // MARK: - 写入与撤销

    @Test("补记的主睡眠进入睡眠详情、恢复分与历史，并可原样撤销")
    func manualSleepFeedsRecoveryAndUndoes() throws {
        let night = lastNight(now: now)
        var state = AsterState.production
        state.mergeHealthHistory([
            DailyHealthRecord(
                date: calendar.startOfDay(for: now),
                hrvMilliseconds: 58,
                hrvMethod: .sdnn,
                restingHeartRate: 54,
                sources: ["Apple Health"]
            ),
        ])
        let before = state

        let receipt = try state.apply(
            .recordSleep(bedtime: night.bedtime, wakeTime: night.wakeTime),
            at: now
        )

        #expect(state.healthDetails.sleep.asleepMinutes == 450)
        #expect(state.healthDetails.sleep.source == "对话补记")
        // 设备数据缺席的那天，这是恢复分唯一的睡眠输入。
        #expect(state.recovery.score > 0)
        #expect(state.hasRecoveryScore)
        let record = try #require(
            state.healthHistory.first {
                calendar.isDate($0.date, inSameDayAs: now)
            }
        )
        #expect(record.sleepMinutes == 450)
        // 补记不该把当天已有的 HRV、静息心率挤掉。
        #expect(record.hrvMilliseconds == 58)
        #expect(record.restingHeartRate == 54)

        let didUndo = state.undo(receipt)
        #expect(didUndo)
        #expect(state.healthDetails.sleep == before.healthDetails.sleep)
        #expect(state.recovery == before.recovery)
        #expect(
            state.healthHistory.first {
                calendar.isDate($0.date, inSameDayAs: now)
            }?.sleepMinutes == nil
        )
    }

    @Test("主睡眠的时长边界挡住明显不合理的口述")
    func manualSleepValidatesDuration() {
        var state = AsterState.production
        let wake = now

        #expect(throws: AgentActionError.endsInFuture) {
            try state.apply(
                .recordSleep(
                    bedtime: wake.addingTimeInterval(3_600),
                    wakeTime: wake.addingTimeInterval(4 * 3_600)
                ),
                at: now
            )
        }
        #expect(throws: AgentActionError.sleepTooShort) {
            try state.apply(
                .recordSleep(
                    bedtime: wake.addingTimeInterval(-600),
                    wakeTime: wake
                ),
                at: now
            )
        }
        #expect(throws: AgentActionError.sleepTooLong) {
            try state.apply(
                .recordSleep(
                    bedtime: wake.addingTimeInterval(-17 * 3_600),
                    wakeTime: wake
                ),
                at: now
            )
        }
        #expect(throws: AgentActionError.invalidInterval) {
            try state.apply(
                .recordSleep(
                    bedtime: wake,
                    wakeTime: wake.addingTimeInterval(-3_600)
                ),
                at: now
            )
        }
    }

    @Test("补记小睡计入今日睡眠合计，撤销后消失")
    func manualNapCountsTowardTodayTotal() throws {
        var state = AsterState.production
        let receipt = try state.apply(
            .recordNap(
                startedAt: now.addingTimeInterval(-40 * 60),
                endedAt: now.addingTimeInterval(-10 * 60)
            ),
            at: now
        )

        #expect(state.todayNapMinutes(now: now) == 30)
        let didUndo = state.undo(receipt)
        #expect(didUndo)
        #expect(state.todayNapMinutes(now: now) == 0)
    }

    @Test("补记餐食同时写时间线和营养记录，撤销时一起消失")
    func manualMealWritesBothRecords() throws {
        var state = AsterState.production
        let mealTime = now.addingTimeInterval(-3_600)
        let receipt = try state.apply(
            .recordMeal(title: "鸡胸肉沙拉", calories: 420, timestamp: mealTime),
            at: now
        )

        #expect(state.mealRecords.count == 1)
        #expect(state.mealRecords.first?.calories == 420)
        #expect(state.timeline.contains { $0.kind == .meal && $0.title == "鸡胸肉沙拉" })

        let didUndo = state.undo(receipt)
        #expect(didUndo)
        // 时间线删掉了但营养记录留着，会让今日热量对不上时间线。
        #expect(state.mealRecords.isEmpty)
        #expect(!state.timeline.contains { $0.title == "鸡胸肉沙拉" })
    }

    @Test("时间线补记不改动任何健康指标")
    func activityOnlyTouchesTheTimeline() throws {
        var state = AsterState.production
        let before = state.recovery
        let receipt = try state.apply(
            .recordActivity(
                kind: .caffeine,
                title: "一杯美式",
                subtitle: "对话补记",
                timestamp: now.addingTimeInterval(-7_200)
            ),
            at: now
        )

        #expect(state.timeline.contains { $0.kind == .caffeine })
        #expect(state.recovery == before)
        #expect(state.healthDetails.sleep == AsterState.production.healthDetails.sleep)
        let didUndo = state.undo(receipt)
        #expect(didUndo)
        #expect(state.timeline.isEmpty)
    }

    @Test("未来时间的补记一律拒绝")
    func futureEntriesAreRejected() {
        var state = AsterState.production
        #expect(throws: AgentActionError.endsInFuture) {
            try state.apply(
                .recordMeal(
                    title: "晚餐",
                    calories: 600,
                    timestamp: now.addingTimeInterval(3_600)
                ),
                at: now
            )
        }
        #expect(throws: AgentActionError.endsInFuture) {
            try state.apply(
                .recordActivity(
                    kind: .movement,
                    title: "夜跑",
                    subtitle: "对话补记",
                    timestamp: now.addingTimeInterval(3_600)
                ),
                at: now
            )
        }
    }

    @Test("确认卡说清每条补记会动到哪一页")
    func everyActionExplainsWhereItLands() {
        let actions: [PendingAgentAction] = [
            .recordBodyMeasurement(weightKilograms: 68.3, heightCentimeters: 169),
            .recordSleep(bedtime: now.addingTimeInterval(-8 * 3_600), wakeTime: now),
            .recordNap(startedAt: now.addingTimeInterval(-1_800), endedAt: now),
            .recordMeal(title: "沙拉", calories: 420, timestamp: now),
            .recordActivity(
                kind: .movement,
                title: "快走",
                subtitle: "对话补记",
                timestamp: now
            ),
        ]
        for action in actions {
            #expect(!action.title.isEmpty)
            #expect(!action.effectSummary.isEmpty)
        }
        // 只有睡眠会动恢复分，确认卡必须说出这个区别。
        #expect(actions[1].effectSummary.contains("恢复分"))
        #expect(actions[4].effectSummary.contains("不改变"))
    }

    // MARK: - 逐次授权

    @Test("除本地模式外，所有云端服务商都能主动申请健康数据")
    func everyCloudProviderCanRequestData() throws {
        // 这个开关原来只对 Gemini 打开，配了 DeepSeek 的用户永远等不到
        // 那张授权卡——模型根本没被告知可以请求。
        #expect(!AIProviderConfiguration.local.supportsToolCalling)
        for kind in AIProviderKind.allCases where kind != .local {
            let configuration = try #require(
                AIProviderConfiguration(
                    kind: kind,
                    endpoint: kind.defaultEndpoint ?? "https://example.com/v1/",
                    model: kind.defaultModel ?? "test-model"
                )
            )
            #expect(configuration.supportsToolCalling)
        }
    }

    @Test("目录只给类型名，不含任何数值")
    func capabilityCatalogCarriesNoValues() throws {
        var state = AsterState.production
        state.mergeHealthHistory([
            DailyHealthRecord(
                date: calendar.startOfDay(for: now),
                hrvMilliseconds: 58,
                hrvMethod: .sdnn,
                restingHeartRate: 54,
                sources: ["Apple Health"]
            ),
        ])
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 430,
                hrvMilliseconds: 58,
                hrvMethod: .sdnn,
                restingHeartRate: 54,
                steps: 8_426
            ),
            at: now
        )
        let capabilities = HealthEvidencePacket.make(from: state, at: now)
            .availableAICapabilities
        let section = try #require(
            AIDataCapabilityCatalog.systemPromptSection(for: capabilities)
        )

        #expect(section.contains("HRV"))
        #expect(section.contains("静息心率"))
        #expect(section.contains("request_health_data"))
        // 数值要等用户逐项确认后才发出去，目录里一个都不能有。
        #expect(!section.contains("58"))
        #expect(!section.contains("54"))
        #expect(!section.contains("8426"))
        #expect(AIDataCapabilityCatalog.systemPromptSection(for: []) == nil)
    }

    @Test("一次 AI 请求能用显式语言生成授权能力，不受全局语言变化影响")
    func explicitLanguageBuildsCapabilityLabels() throws {
        var state = AsterState.production
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 430,
                hrvMilliseconds: 58,
                hrvMethod: .sdnn,
                restingHeartRate: 54,
                steps: 8_426
            ),
            at: now
        )
        state.healthDetails.origin = .live

        let capabilities = HealthEvidencePacket.make(from: state, at: now)
            .aiCapabilities(language: .english)

        #expect(capabilities.contains { $0.title == "Today's recovery reference (Aster-defined)" })
        #expect(capabilities.contains { $0.title == "Resting heart rate" })
        #expect(capabilities.allSatisfy { !$0.source.contains("已连接") })
    }
}
