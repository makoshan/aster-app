import Foundation
import Testing
@testable import AsterCore

@Suite("Reminder inbox")
struct ReminderInboxTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func reminder(
        identifier: String = "pulse.reminder.stress.adaptive",
        kind: WellnessReminderKind = .stress,
        at date: Date,
        origin: DeliveredReminder.CopyOrigin = .localRule,
        providerLabel: String? = nil
    ) -> DeliveredReminder {
        DeliveredReminder(
            requestIdentifier: identifier,
            kind: kind,
            title: "身体负荷正在升高",
            body: "HRV 较个人基线低 18%、静息时心率高 9%。",
            deliveredAt: date,
            origin: origin,
            providerLabel: providerLabel
        )
    }

    @Test("排程时记的那一笔和送达后镜像回来的同一条只算一次打扰")
    func mirroredDeliveryDoesNotDuplicate() {
        var inbox = ReminderInbox()

        let didRecord = inbox.record(reminder(at: now), now: now)
        #expect(didRecord)
        // 1 秒触发的通知，镜像回来的送达时间会晚一点点。
        let didRecordMirror = inbox.record(
            reminder(at: now.addingTimeInterval(3)),
            now: now
        )
        #expect(!didRecordMirror)
        #expect(inbox.entries.count == 1)
    }

    @Test("同一个喝水提醒在不同时段送达算两条")
    func repeatingReminderKeepsEachDelivery() {
        var inbox = ReminderInbox()
        let identifier = "pulse.reminder.hydration.daily.9.30"

        inbox.record(
            reminder(identifier: identifier, kind: .hydration, at: now),
            now: now
        )
        inbox.record(
            reminder(
                identifier: identifier,
                kind: .hydration,
                at: now.addingTimeInterval(2 * 60 * 60)
            ),
            now: now.addingTimeInterval(2 * 60 * 60)
        )

        #expect(inbox.entries.count == 2)
        // 新的在前，列表打开就是最近一条。
        #expect(inbox.latestDeliveredAt == now.addingTimeInterval(2 * 60 * 60))
    }

    @Test("超过保留期的记录不再留在列表里")
    func staleEntriesArePruned() {
        var inbox = ReminderInbox()
        let old = now.addingTimeInterval(-Double(ReminderInbox.retentionDays + 1) * 86_400)

        inbox.record(reminder(identifier: "old", at: old), now: old)
        inbox.record(reminder(identifier: "fresh", at: now), now: now)

        #expect(inbox.entries.count == 1)
        #expect(inbox.entries.first?.requestIdentifier == "fresh")
    }

    @Test("最多保留 40 条，多出来的从最旧的开始丢")
    func entryLimitKeepsNewest() {
        var inbox = ReminderInbox()
        for index in 0..<(ReminderInbox.entryLimit + 5) {
            inbox.record(
                reminder(
                    identifier: "slot-\(index)",
                    at: now.addingTimeInterval(Double(index) * 600)
                ),
                now: now.addingTimeInterval(Double(index) * 600)
            )
        }

        #expect(inbox.entries.count == ReminderInbox.entryLimit)
        #expect(inbox.entries.first?.requestIdentifier == "slot-44")
        #expect(inbox.entries.last?.requestIdentifier == "slot-5")
    }

    @Test("从通知点进来只标记那一类的最近一条，别吞掉别的未读")
    func markingLatestLeavesOtherKindsUnread() {
        var inbox = ReminderInbox()
        inbox.record(
            reminder(identifier: "water", kind: .hydration, at: now),
            now: now
        )
        inbox.record(
            reminder(at: now.addingTimeInterval(600)),
            now: now.addingTimeInterval(600)
        )

        #expect(inbox.unreadCount == 2)
        let didMarkLatest = inbox.markLatestRead(
            kind: .stress,
            at: now.addingTimeInterval(700)
        )
        #expect(didMarkLatest)
        #expect(inbox.unreadCount == 1)
        #expect(inbox.entries.first(where: { $0.kind == .hydration })?.isRead == false)

        let didMarkAll = inbox.markAllRead(at: now.addingTimeInterval(800))
        #expect(didMarkAll)
        #expect(inbox.unreadCount == 0)
        // 没有未读时不该再报告一次「有变化」，否则每次开列表都要落盘。
        let didMarkAllAgain = inbox.markAllRead(at: now.addingTimeInterval(900))
        #expect(!didMarkAllAgain)
    }

    @Test("本机规则的记录不会挂上服务商名字")
    func localCopyNeverClaimsAProvider() {
        let local = reminder(at: now, origin: .localRule, providerLabel: "OpenAI")

        #expect(local.providerLabel == nil)
        #expect(local.originLabel == "本机规则")

        let assisted = reminder(at: now, origin: .agentAssisted, providerLabel: "OpenAI")
        #expect(assisted.originLabel == "本机规则 + OpenAI")
    }

    @Test("提醒进入教练时标题正文和健康数值都留在本机")
    func coachContextKeepsReminderDetailsLocal() {
        let source = reminder(at: now)
        let context = CoachLaunchContext.reminder(source)

        #expect(context.title == source.title)
        #expect(context.detail == source.body)
        #expect(!context.suggestedPrompt.contains(source.title))
        #expect(context.suggestedPrompt.contains(source.kind.displayName))
        #expect(!context.suggestedPrompt.contains("18"))
        #expect(!context.suggestedPrompt.contains("HRV"))
    }

    @Test("每日简报标题里的睡眠数字不绕过授权进入提问")
    func briefingTitleDoesNotLeakHealthValues() {
        let source = DeliveredReminder(
            requestIdentifier: "pulse.reminder.daily-briefing",
            kind: .dailyBriefing,
            title: "昨晚睡了 7 小时 20 分",
            body: "今天先保持轻松节奏。",
            deliveredAt: now
        )
        let context = CoachLaunchContext.reminder(source)

        #expect(!context.suggestedPrompt.contains("7"))
        #expect(!context.suggestedPrompt.contains("20"))
        #expect(!context.suggestedPrompt.contains(source.title))
    }

    @Test("运动建议进入教练时带上可见结论，不偷带底层证据")
    func exerciseContextDoesNotSendEvidenceBeforeAuthorization() {
        let assessment = ExerciseReadinessAssessment(
            level: .recover,
            guidance: "今天优先恢复。",
            evidence: ["HRV 比个人基线低 18%。"]
        )
        let context = CoachLaunchContext.exerciseReadiness(assessment)

        #expect(context.detail.contains(assessment.guidance))
        #expect(context.suggestedPrompt.contains(assessment.level.title))
        #expect(context.suggestedPrompt.contains(assessment.guidance))
        #expect(!context.suggestedPrompt.contains("18"))
        #expect(!context.suggestedPrompt.contains("HRV"))
    }

    @Test("压力与恢复卡只把定性状态预填给教练")
    func dailyLoadContextKeepsMeasurementsLocal() {
        let assessment = DailyLoadAssessment(
            level: .elevated,
            detail: "HRV 比个人基线低 18%。",
            baselineDayCount: 14
        )
        let context = assessment.coachLaunchContext

        #expect(context.detail.contains(assessment.detail))
        #expect(context.suggestedPrompt.contains(assessment.level.title))
        #expect(!context.suggestedPrompt.contains("18"))
        #expect(!context.suggestedPrompt.contains("HRV"))
    }

    @Test("心情卡的备注留在本机")
    func moodContextKeepsNoteLocal() {
        let note = "董事会之后很烦，19:00 再复盘"
        let digest = MoodCheckInDigest.make(
            from: [
                MoodCheckIn(
                    recordedAt: now,
                    valence: .unpleasant,
                    note: note
                ),
            ],
            day: now
        )
        let context = digest.coachLaunchContext

        #expect(context.detail.contains(note))
        #expect(!context.suggestedPrompt.contains(note))
        #expect(!context.suggestedPrompt.contains("19:00"))
    }

    @Test("心情与身体负荷对照不把统计数字直接发给教练")
    func moodLoadContextKeepsCountsLocal() {
        let overlap = MoodLoadOverlap(
            pairedDayCount: 8,
            unpleasantDayCount: 5,
            unpleasantDaysWithElevatedLoad: 4,
            otherDayCount: 3,
            otherDaysWithElevatedLoad: 1
        )
        let context = overlap.coachLaunchContext

        #expect(context.detail.contains(overlap.detail))
        #expect(context.suggestedPrompt.contains(overlap.title))
        #expect(!context.suggestedPrompt.contains("8"))
        #expect(!context.suggestedPrompt.contains("5"))
    }

    @Test("今日静止时段的分钟数先留在本机")
    func sedentaryContextKeepsDurationsLocal() {
        let summary = SedentaryDaySummary(
            periods: [
                SedentaryPeriod(
                    id: "desk",
                    startedAt: now.addingTimeInterval(-45 * 60),
                    endedAt: now,
                    durationMinutes: 45,
                    source: "Fitbit"
                ),
            ]
        )
        let context = summary.coachLaunchContext

        #expect(context.detail.contains("45"))
        #expect(!context.suggestedPrompt.contains("45"))
        #expect(!context.suggestedPrompt.contains("Fitbit"))
    }

    @Test("今日洞察追问原文只在本机展示")
    func insightFollowUpDoesNotForwardModelQuestion() {
        let question = "你的 HRV 42ms，昨晚睡了 6 小时，原因是什么？"
        let reply = "HRV 55ms，但只是太困了"
        let context = CoachLaunchContext.insightFollowUp(
            question: question,
            reply: reply
        )

        #expect(context.detail.contains(question))
        #expect(context.detail.contains(reply))
        #expect(!context.suggestedPrompt.contains(reply))
        #expect(!context.suggestedPrompt.contains(question))
        #expect(!context.suggestedPrompt.contains("42"))
        #expect(!context.suggestedPrompt.contains("55"))
        #expect(!context.suggestedPrompt.contains("6"))
        #expect(!context.suggestedPrompt.contains("HRV"))
    }
}

@Suite("Reminder copy composition")
struct ReminderCopyComposerTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// 时区钉死：「是不是当天的分析」要过日历，不钉就跟着运行机器的时区跑。
    /// `now` 在 UTC-8 下正好是当地零点，三小时前就跨到前一天，
    /// 于是当天的分析会被判成不是当天的，退回本机文案。
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()
    private let title = "身体负荷正在升高"
    private let body = "HRV 较个人基线低 18%、静息时心率高 9%。"

    private func snapshot(
        generatedAt: Date,
        actionTitle: String = "下午安排 15 分钟散步",
        providerLabel: String = "OpenAI"
    ) -> AgentInsightSnapshot {
        AgentInsightSnapshot(
            insight: DailyInsightResponse(
                title: "今天先减量",
                body: "睡眠比基线短，HRV 偏低。",
                evidence: ["HRV", "睡眠"],
                findings: [],
                actions: [InsightAction(title: actionTitle, detail: nil)]
            ),
            generatedAt: generatedAt,
            providerLabel: providerLabel,
            sharedFields: ["HRV"],
            dataDigest: "v58"
        )
    }

    @Test("当天的分析才追加一句建议，本机测出来的那句永远在前面")
    func todayInsightIsAppendedAfterTheLocalFinding() {
        let copy = ReminderCopyComposer.compose(
            title: title,
            body: body,
            insight: snapshot(generatedAt: now.addingTimeInterval(-3 * 60 * 60)),
            isAutoInsightEnabled: true,
            now: now,
            calendar: calendar
        )

        #expect(copy.origin == .agentAssisted)
        #expect(copy.providerLabel == "OpenAI")
        #expect(copy.body.hasPrefix(body))
        #expect(copy.body.contains("下午安排 15 分钟散步"))
        // 标题是本机结论，模型不参与。
        #expect(copy.title == title)
    }

    @Test("昨天的分析不能配今天的异常读数")
    func staleInsightFallsBackToLocalCopy() {
        let copy = ReminderCopyComposer.compose(
            title: title,
            body: body,
            insight: snapshot(generatedAt: now.addingTimeInterval(-30 * 60 * 60)),
            isAutoInsightEnabled: true,
            now: now,
            calendar: calendar
        )

        #expect(copy.origin == .localRule)
        #expect(copy.body == body)
        #expect(copy.providerLabel == nil)
    }

    @Test("自动分析关掉后，残留的快照不再进入通知")
    func disabledAutoInsightKeepsRemindersLocal() {
        let copy = ReminderCopyComposer.compose(
            title: title,
            body: body,
            insight: snapshot(generatedAt: now),
            isAutoInsightEnabled: false,
            now: now,
            calendar: calendar
        )

        #expect(copy.origin == .localRule)
        #expect(copy.body == body)
    }

    @Test("没有分析、或者分析里没有可执行的行动时，照常发本机文案")
    func missingInsightStillSendsALocalReminder() {
        let noInsight = ReminderCopyComposer.compose(
            title: title,
            body: body,
            insight: nil,
            isAutoInsightEnabled: true,
            now: now,
            calendar: calendar
        )
        #expect(noInsight.origin == .localRule)
        #expect(noInsight.body == body)

        let blankAction = ReminderCopyComposer.compose(
            title: title,
            body: body,
            insight: snapshot(generatedAt: now, actionTitle: "   "),
            isAutoInsightEnabled: true,
            now: now,
            calendar: calendar
        )
        #expect(blankAction.origin == .localRule)
        #expect(blankAction.body == body)
    }

    @Test("拼出来太长就不拼——通知展开也只显示这么多")
    func overlongCopyKeepsTheLocalFindingIntact() {
        let longBody = String(repeating: "长", count: ReminderCopyComposer.bodyLimit - 10)
        let copy = ReminderCopyComposer.compose(
            title: title,
            body: longBody,
            insight: snapshot(generatedAt: now),
            isAutoInsightEnabled: true,
            now: now,
            calendar: calendar
        )

        #expect(copy.origin == .localRule)
        #expect(copy.body == longBody)
    }
}

@Suite("睡前准备提醒")
struct EveningRoutineReminderTests {
    @Test("睡前提醒按用户时间提前一小时，跨午夜仍正确")
    func eveningRoutineUsesPreferredBedtime() {
        let normal = WellnessReminderPlan.eveningRoutineSlot(
            preferredBedtimeMinutes: 23 * 60
        )
        #expect(normal.hour == 22)
        #expect(normal.minute == 0)

        // 00:30 入睡的人，提醒该落在前一天 23:30，而不是负数小时。
        let afterMidnight = WellnessReminderPlan.eveningRoutineSlot(
            preferredBedtimeMinutes: 30
        )
        #expect(afterMidnight.hour == 23)
        #expect(afterMidnight.minute == 30)
        #expect(afterMidnight.kind == .eveningRoutine)
    }

    @Test("改入睡时间仍复用同一通知 ID，旧提醒会被替换")
    func changingBedtimeKeepsOneNotificationIdentifier() {
        let earlier = WellnessReminderPlan.eveningRoutineSlot(
            preferredBedtimeMinutes: 22 * 60
        )
        let later = WellnessReminderPlan.eveningRoutineSlot(
            preferredBedtimeMinutes: 23 * 60
        )

        #expect(earlier.id == later.id)
    }

    @Test("没有用户自选时刻就没有默认槽位——不该替用户猜入睡时间")
    func noDefaultSlots() {
        #expect(WellnessReminderPlan.slots(for: .eveningRoutine).isEmpty)
    }

    @Test("睡前提醒进入提醒记录，不冒充测量结果")
    func eveningRoutineRoutesToInbox() {
        #expect(WellnessReminderKind.eveningRoutine.notificationDestination == .reminderInbox)
        #expect(!WellnessReminderKind.eveningRoutine.displayName.isEmpty)
        #expect(WellnessReminderKind.eveningRoutine.symbolName == "moon.stars.fill")
    }
}

@Suite("健康行动提醒")
struct HealthNudgeReminderTests {
    @Test("健康行动是一类独立的可关闭提醒")
    func healthNudgeHasItsOwnReminderKind() {
        #expect(WellnessReminderKind(rawValue: "healthNudge") != nil)
    }

    @Test("健康行动每周日只提醒一次")
    func healthNudgeIsWeeklyAndLowFrequency() {
        let slots = WellnessReminderPlan.slots(for: .healthNudge)

        #expect(slots.count == 1)
        #expect(slots.first?.weekday == 1)
        #expect(slots.first?.hour == 10)
        #expect(slots.first?.minute == 0)
    }
}
