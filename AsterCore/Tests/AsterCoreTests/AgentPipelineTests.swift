import Foundation
import Testing
@testable import AsterCore

@Suite("Mini-Pi insight pipeline")
struct AgentPipelineTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }()

    private func date(_ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        calendar.date(
            from: DateComponents(
                year: 2026, month: 8, day: day, hour: hour, minute: minute
            )
        ) ?? Date()
    }

    private func context(
        events: AgentEventLog = AgentEventLog(),
        moodCheckIns: [MoodCheckIn] = [],
        reminderInbox: ReminderInbox = ReminderInbox(),
        recentWorkoutCount: Int = 0,
        now: Date
    ) -> AgentRuleContext {
        AgentRuleContext(
            events: events,
            moodCheckIns: moodCheckIns,
            reminderInbox: reminderInbox,
            recentWorkoutCount: recentWorkoutCount,
            now: now,
            calendar: calendar
        )
    }

    private func unreadReminders(count: Int, now: Date) -> ReminderInbox {
        var inbox = ReminderInbox()
        for offset in 0..<count {
            _ = inbox.record(
                DeliveredReminder(
                    requestIdentifier: "hydration-\(offset)",
                    kind: .hydration,
                    title: "喝水",
                    body: "该喝水了",
                    deliveredAt: now.addingTimeInterval(TimeInterval(-offset - 1) * 3600)
                ), now: now, calendar: calendar
            )
        }
        return inbox
    }

    // MARK: - 事件日志

    @Test("event log drops entries past retention and over the cap")
    func eventLogRetention() {
        var log = AgentEventLog()
        let now = date(8)
        let ancient = now.addingTimeInterval(
            -TimeInterval(AgentEventLog.retentionDays + 1) * 24 * 3600
        )
        log.record(DomainEvent(kind: .appSessionStarted, occurredAt: ancient), now: now)
        log.record(DomainEvent(kind: .appSessionStarted, occurredAt: now), now: now)
        #expect(log.entries.count == 1)

        for offset in 0..<(AgentEventLog.entryLimit + 10) {
            log.record(
                DomainEvent(
                    kind: .mealLogged,
                    occurredAt: now.addingTimeInterval(TimeInterval(offset))
                ),
                now: now
            )
        }
        #expect(log.entries.count == AgentEventLog.entryLimit)
    }

    @Test("distinct days counts days, not raw event volume")
    func distinctDays() {
        var log = AgentEventLog()
        let now = date(8)
        // 同一天狂开十次，只能算一天。
        for hour in 8..<18 {
            log.record(
                DomainEvent(kind: .appSessionStarted, occurredAt: date(7, hour: hour)),
                now: now
            )
        }
        log.record(DomainEvent(kind: .appSessionStarted, occurredAt: date(6)), now: now)
        let since = now.addingTimeInterval(-7 * 24 * 3600)
        #expect(
            log.distinctDays(ofKind: .appSessionStarted, since: since, calendar: calendar) == 2
        )
    }

    // MARK: - 规则

    @Test("reminder fatigue fires only when every recent reminder went unread")
    func reminderFatigue() {
        let now = date(8)
        let fatigued = context(reminderInbox: unreadReminders(count: 3, now: now), now: now)
        let candidate = AgentRuleEngine.evaluateReminderFatigue(fatigued)
        #expect(candidate?.ruleID == AgentRuleEngine.ruleFatigueID)
        #expect(candidate?.facts["deliveredCount"] == "3")
        #expect(candidate?.evidenceRefs.count == 3)

        // 只发了两条：还没到疲劳的证据线。
        let sparse = context(reminderInbox: unreadReminders(count: 2, now: now), now: now)
        #expect(AgentRuleEngine.evaluateReminderFatigue(sparse) == nil)

        // 读过一条：用户还在看，不算疲劳。
        var inbox = unreadReminders(count: 3, now: now)
        _ = inbox.markAllRead(at: now)
        let engaged = context(reminderInbox: inbox, now: now)
        #expect(AgentRuleEngine.evaluateReminderFatigue(engaged) == nil)
    }

    @Test("mood streak needs three consecutive days ending near now")
    func moodStreak() {
        let now = date(8, hour: 20)
        let streak = [
            MoodCheckIn(recordedAt: date(6, hour: 9), valence: .unpleasant),
            MoodCheckIn(recordedAt: date(7, hour: 21), valence: .veryUnpleasant),
            MoodCheckIn(recordedAt: date(8, hour: 8), valence: .unpleasant),
        ]
        let candidate = AgentRuleEngine.evaluateMoodStreak(
            context(moodCheckIns: streak, now: now)
        )
        #expect(candidate?.facts["streakDays"] == "3")
        #expect(candidate?.kind == .insight)
        #expect(candidate?.evidenceRefs.count == 3)

        // 中间断了一天：不连续，不触发。
        let broken = [
            MoodCheckIn(recordedAt: date(5, hour: 9), valence: .unpleasant),
            MoodCheckIn(recordedAt: date(7, hour: 21), valence: .unpleasant),
            MoodCheckIn(recordedAt: date(8, hour: 8), valence: .unpleasant),
        ]
        #expect(
            AgentRuleEngine.evaluateMoodStreak(context(moodCheckIns: broken, now: now)) == nil
        )

        // 上周的一段低谷，今天才提就是马后炮。
        let stale = [
            MoodCheckIn(recordedAt: date(1, hour: 9), valence: .unpleasant),
            MoodCheckIn(recordedAt: date(2, hour: 9), valence: .unpleasant),
            MoodCheckIn(recordedAt: date(3, hour: 9), valence: .unpleasant),
        ]
        #expect(
            AgentRuleEngine.evaluateMoodStreak(context(moodCheckIns: stale, now: now)) == nil
        )

        // 中性不算不愉快：低落判定不该把「一般」也拖下水。
        let neutral = [
            MoodCheckIn(recordedAt: date(6, hour: 9), valence: .neutral),
            MoodCheckIn(recordedAt: date(7, hour: 9), valence: .neutral),
            MoodCheckIn(recordedAt: date(8, hour: 9), valence: .neutral),
        ]
        #expect(
            AgentRuleEngine.evaluateMoodStreak(context(moodCheckIns: neutral, now: now)) == nil
        )
    }

    @Test("activity gap needs an active user with zero movement anywhere")
    func activityGap() {
        let now = date(8)
        var log = AgentEventLog()
        for day in 5...7 {
            log.record(
                DomainEvent(kind: .appSessionStarted, occurredAt: date(day)),
                now: now
            )
        }
        let idle = context(events: log, now: now)
        let candidate = AgentRuleEngine.evaluateActivityGap(idle)
        #expect(candidate?.facts["activeDays"] == "3")
        // 落点必须与卡片文案一致——action 写的是"开始呼吸练习"。
        #expect(candidate?.destination == .breathingSession)
        let draft = candidate.flatMap { AgentTemplateComposer.compose($0) }
        #expect(draft?.body.contains("不代表你做错了什么") == true)
        #expect(draft?.body.contains("还没有运动或呼吸练习") == true)
        let english = candidate.flatMap {
            AgentTemplateComposer.compose(
                ruleID: $0.ruleID,
                facts: $0.facts,
                language: .english
            )
        }
        #expect(english?.body.contains("not a verdict") == true)

        // 有一次呼吸练习就不该催。
        var breathed = log
        breathed.record(
            DomainEvent(kind: .breathingSessionCompleted, occurredAt: date(6, hour: 22)),
            now: now
        )
        #expect(AgentRuleEngine.evaluateActivityGap(context(events: breathed, now: now)) == nil)

        // 同步进来的锻炼不产事件，但也必须挡住误报。
        let synced = context(events: log, recentWorkoutCount: 2, now: now)
        #expect(AgentRuleEngine.evaluateActivityGap(synced) == nil)
    }

    // MARK: - 文案与校验

    @Test("every number in the composed body traces back to rule facts")
    func composedBodiesAreGrounded() {
        let now = date(8)
        var log = AgentEventLog()
        for day in 5...7 {
            log.record(DomainEvent(kind: .appSessionStarted, occurredAt: date(day)), now: now)
        }
        let candidates = AgentRuleEngine.evaluate(
            context(
                events: log,
                moodCheckIns: [
                    MoodCheckIn(recordedAt: date(6), valence: .unpleasant),
                    MoodCheckIn(recordedAt: date(7), valence: .unpleasant),
                    MoodCheckIn(recordedAt: date(8), valence: .unpleasant),
                ],
                reminderInbox: unreadReminders(count: 3, now: now),
                now: now
            )
        )
        #expect(candidates.count == 3)
        for candidate in candidates {
            let draft = AgentTemplateComposer.compose(candidate)
            #expect(draft != nil, "\(candidate.ruleID) 缺模板")
            if let draft {
                #expect(
                    AgentInsightValidator.validate(draft, candidate: candidate),
                    "\(candidate.ruleID) 校验未过：\(draft.body)"
                )
            }
        }
    }

    @Test("validator rejects hallucinated numbers and judgmental copy")
    func validatorRejects() {
        let candidate = AgentInsightCandidate(
            ruleID: AgentRuleEngine.ruleFatigueID,
            kind: .question,
            confidence: 0.8,
            facts: ["deliveredCount": "3", "windowDays": "7"],
            evidenceRefs: [],
            dedupKey: "k"
        )
        // 数字 5 不在 facts 里 → 编造。
        let hallucinated = AgentInsightDraft(
            title: "提醒", body: "过去 5 天发了 3 条提醒。", actionLabel: nil
        )
        #expect(!AgentInsightValidator.validate(hallucinated, candidate: candidate))

        let judgmental = AgentInsightDraft(
            title: "提醒", body: "7 天没读 3 条提醒，你太偷懒了。", actionLabel: nil
        )
        #expect(!AgentInsightValidator.validate(judgmental, candidate: candidate))

        let sound = AgentInsightDraft(
            title: "提醒", body: "过去 7 天发了 3 条提醒。", actionLabel: nil
        )
        #expect(AgentInsightValidator.validate(sound, candidate: candidate))
    }

    // MARK: - 投递

    @Test("pipeline delivers the single highest-confidence card per day")
    func dailyLimit() {
        let now = date(8)
        var log = AgentEventLog()
        for day in 5...7 {
            log.record(DomainEvent(kind: .appSessionStarted, occurredAt: date(day)), now: now)
        }
        // 三条规则同时命中,也只允许一张卡出门。
        let fullContext = context(
            events: log,
            moodCheckIns: [
                MoodCheckIn(recordedAt: date(6), valence: .unpleasant),
                MoodCheckIn(recordedAt: date(7), valence: .unpleasant),
                MoodCheckIn(recordedAt: date(8), valence: .unpleasant),
            ],
            reminderInbox: unreadReminders(count: 3, now: now),
            now: now
        )
        let outcome = AgentInsightPipeline.run(
            context: fullContext, ledger: AgentDeliveryLedger()
        )
        #expect(outcome.cards.count == 1)
        // 置信度最高的先走:提醒疲劳 0.85。
        #expect(outcome.cards.first?.ruleID == AgentRuleEngine.ruleFatigueID)
        #expect(outcome.cards.first?.skillID == "mini-pi.reminder-fatigue.v1")
        #expect(outcome.cards.first?.actionToolCall?.toolID == .openProfile)
        #expect(outcome.auditEntries.count == 3)

        // 当天再跑:台账里已有今天的投递,一张都不再发。
        let secondRun = AgentInsightPipeline.run(
            context: fullContext, ledger: outcome.ledger
        )
        #expect(secondRun.cards.isEmpty)
    }

    @Test("cooldown keeps the same rule quiet across days")
    func cooldown() {
        let now = date(8)
        let fatigued = context(reminderInbox: unreadReminders(count: 3, now: now), now: now)
        let first = AgentInsightPipeline.run(
            context: fatigued, ledger: AgentDeliveryLedger()
        )
        #expect(first.cards.count == 1)

        // 三天后同一规则仍在 7 天冷却期内。
        let threeDaysLater = date(11)
        let stillCooling = context(
            reminderInbox: unreadReminders(count: 3, now: threeDaysLater),
            now: threeDaysLater
        )
        let second = AgentInsightPipeline.run(context: stillCooling, ledger: first.ledger)
        #expect(second.cards.isEmpty)

        // 八天后冷却结束,证据还在就再问一次。
        let eightDaysLater = date(16)
        let recovered = context(
            reminderInbox: unreadReminders(count: 3, now: eightDaysLater),
            now: eightDaysLater
        )
        let third = AgentInsightPipeline.run(context: recovered, ledger: first.ledger)
        #expect(third.cards.count == 1)
    }

    // MARK: - 语言

    @Test("cards re-render in the viewer's language, not the author's")
    func languageRerender() {
        let facts = ["deliveredCount": "3", "windowDays": "7"]
        let zh = AgentTemplateComposer.compose(
            ruleID: AgentRuleEngine.ruleFatigueID,
            facts: facts,
            language: .chineseSimplified
        )
        let en = AgentTemplateComposer.compose(
            ruleID: AgentRuleEngine.ruleFatigueID,
            facts: facts,
            language: .english
        )
        #expect(zh?.body.contains("过去 7 天发了 3 条提醒") == true)
        #expect(en?.body.contains("3 reminders in the past 7 days") == true)

        // 带 facts 的卡：显示时重拼，两种语言各得其所。
        let card = DeliveredAgentCard(
            ruleID: AgentRuleEngine.ruleFatigueID,
            kind: .question,
            title: zh?.title ?? "",
            body: zh?.body ?? "",
            actionLabel: zh?.actionLabel,
            facts: facts,
            confidence: 0.85,
            evidenceRefs: [],
            createdAt: date(8)
        )
        #expect(card.displayDraft(language: .english).body == en?.body)
        #expect(card.displayDraft(language: .chineseSimplified).body == zh?.body)
    }

    @Test("legacy cards without facts fall back to their stored snapshot")
    func legacyCardFallback() throws {
        let legacyJSON = """
        {
            "id": "00000000-0000-0000-0000-000000000001",
            "ruleID": "R-FAT-01",
            "kind": "question",
            "title": "旧标题",
            "body": "旧正文",
            "confidence": 0.8,
            "evidenceRefs": [],
            "createdAt": 0
        }
        """
        let card = try JSONDecoder().decode(
            DeliveredAgentCard.self,
            from: Data(legacyJSON.utf8)
        )
        // facts 缺失时模板拼不出来，必须退回快照而不是显示空白。
        #expect(card.displayDraft(language: .english).body == "旧正文")
    }

    // MARK: - State 集成

    @Test("state records events, runs the pipeline, and survives old payloads")
    func stateIntegration() throws {
        var state = AsterState.production
        // 连续三天打开 App,没有任何运动 → R-ACT-GAP-01 应产卡。
        for day in 5...8 {
            state.recordAgentEvent(
                .appSessionStarted, at: date(day), calendar: calendar
            )
        }
        #expect(state.agentCards.count == 1)
        #expect(state.agentCards.first?.ruleID == AgentRuleEngine.ruleActivityGapID)

        // 卡可以手动划掉。
        if let id = state.agentCards.first?.id {
            let dismissed = state.dismissAgentCard(id: id)
            #expect(dismissed)
        }
        #expect(state.agentCards.isEmpty)

        // 旧版本快照没有这三个字段,解码必须给默认值而不是抛错。
        let encoder = JSONEncoder()
        var payload = try JSONSerialization.jsonObject(
            with: encoder.encode(AsterState.production)
        ) as? [String: Any] ?? [:]
        payload.removeValue(forKey: "agentEventLog")
        payload.removeValue(forKey: "agentDeliveryLedger")
        payload.removeValue(forKey: "agentCards")
        let legacyData = try JSONSerialization.data(withJSONObject: payload)
        let decoded = try JSONDecoder().decode(AsterState.self, from: legacyData)
        #expect(decoded.agentEventLog.entries.isEmpty)
        #expect(decoded.agentCards.isEmpty)
    }

    @Test("clearing agent data wipes events, cards, and the cooldown ledger")
    func clearAgentData() {
        var state = AsterState.production
        for day in 5...8 {
            state.recordAgentEvent(.appSessionStarted, at: date(day), calendar: calendar)
        }
        #expect(!state.agentEventLog.entries.isEmpty)
        #expect(!state.agentCards.isEmpty)
        #expect(!state.agentToolAuditLog.entries.isEmpty)

        state.clearAgentInsightData()
        #expect(state.agentEventLog.entries.isEmpty)
        #expect(state.agentCards.isEmpty)
        #expect(state.agentToolAuditLog.entries.isEmpty)
        // 台账也清了:清空后同一规则能立刻再触发,删除不等于关功能。
        for day in 5...8 {
            state.recordAgentEvent(.appSessionStarted, at: date(day), calendar: calendar)
        }
        #expect(state.agentCards.count == 1)
    }
}
