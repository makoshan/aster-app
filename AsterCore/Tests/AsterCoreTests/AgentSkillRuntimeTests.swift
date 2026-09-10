import Foundation
import Testing
@testable import AsterCore

@Suite("Mini-Pi skills and tools runtime")
struct AgentSkillRuntimeTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }()

    private func date(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(
            from: DateComponents(year: 2026, month: 8, day: day, hour: hour)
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
                    requestIdentifier: "runtime-reminder-\(offset)",
                    kind: .hydration,
                    title: "喝水",
                    body: "该喝水了",
                    deliveredAt: now.addingTimeInterval(TimeInterval(-offset - 1) * 3600)
                ), now: now, calendar: calendar
            )
        }
        return inbox
    }

    @Test("built-in skills declare unique identities, tools, and bounded steps")
    func builtInManifests() throws {
        let registry = try AgentSkillRegistry.builtIn()
        let manifests = registry.manifests
        #expect(manifests.count == 3)
        #expect(Set(manifests.map(\.id)).count == manifests.count)
        #expect(Set(manifests.map(\.ruleID)) == Set([
            AgentRuleEngine.ruleFatigueID,
            AgentRuleEngine.ruleMoodStreakID,
            AgentRuleEngine.ruleActivityGapID,
        ]))
        #expect(manifests.allSatisfy { (1...AgentSkillRunner.hardToolCallLimit).contains($0.maximumToolCalls) })
        #expect(manifests.allSatisfy { !$0.allowedTools.isEmpty })
    }

    @Test("skill registry rejects invalid limits and undeclared tools")
    func manifestValidation() {
        let invalid = AgentSkillDefinition(
            manifest: AgentSkillManifest(
                id: "mini-pi.invalid",
                version: 1,
                ruleID: AgentRuleEngine.ruleFatigueID,
                allowedTools: [.openProfile],
                maximumToolCalls: 4
            ),
            inspectionTool: .inspectReminderFatigue,
            actionTool: .openProfile
        )
        #expect(throws: AgentSkillRegistryError.self) {
            try AgentSkillRegistry(definitions: [invalid])
        }
    }

    @Test("runner executes only allowed registered tools and audits denials")
    func allowlistAndAvailability() throws {
        let now = date(8)
        let definition = AgentSkillDefinition(
            manifest: AgentSkillManifest(
                id: "mini-pi.test",
                version: 1,
                ruleID: AgentRuleEngine.ruleFatigueID,
                allowedTools: [.inspectReminderFatigue],
                maximumToolCalls: 1
            ),
            inspectionTool: .inspectReminderFatigue,
            actionTool: nil
        )
        let allowed = AgentSkillRunner.execute(
            calls: [AgentToolCall(toolID: .inspectReminderFatigue)],
            definition: definition,
            context: context(
                reminderInbox: unreadReminders(count: 3, now: now),
                now: now
            ),
            toolRegistry: .builtIn,
            now: now
        )
        #expect(allowed.results.first?.candidate?.ruleID == AgentRuleEngine.ruleFatigueID)
        #expect(allowed.auditEntries.map(\.status) == [.succeeded])

        let denied = AgentSkillRunner.execute(
            calls: [AgentToolCall(toolID: .openWorkout)],
            definition: definition,
            context: context(now: now),
            toolRegistry: .builtIn,
            now: now
        )
        #expect(denied.results.isEmpty)
        #expect(denied.auditEntries.map(\.status) == [.deniedNotAllowed])

        let unavailable = AgentSkillRunner.execute(
            calls: [AgentToolCall(toolID: .inspectReminderFatigue)],
            definition: definition,
            context: context(now: now),
            toolRegistry: AgentToolRegistry(),
            now: now
        )
        #expect(unavailable.results.isEmpty)
        #expect(unavailable.auditEntries.map(\.status) == [.deniedUnavailable])
    }

    @Test("runner stops at three tool calls even if a manifest or caller asks for more")
    func hardStepLimit() {
        let now = date(8)
        let definition = AgentSkillDefinition(
            manifest: AgentSkillManifest(
                id: "mini-pi.limit",
                version: 1,
                ruleID: AgentRuleEngine.ruleActivityGapID,
                allowedTools: [.inspectActivityGap],
                maximumToolCalls: 3
            ),
            inspectionTool: .inspectActivityGap,
            actionTool: nil
        )
        let calls = (0..<4).map { _ in
            AgentToolCall(toolID: .inspectActivityGap)
        }
        let outcome = AgentSkillRunner.execute(
            calls: calls,
            definition: definition,
            context: context(now: now),
            toolRegistry: .builtIn,
            now: now
        )
        #expect(outcome.auditEntries.count == 4)
        #expect(outcome.auditEntries.prefix(3).allSatisfy { $0.status == .succeeded })
        #expect(outcome.auditEntries.last?.status == .deniedStepLimit)
    }

    @Test("built-in skills preserve rule candidates and add provenance")
    func builtInSkillEvaluation() throws {
        let now = date(8)
        var events = AgentEventLog()
        for day in 5...7 {
            events.record(
                DomainEvent(kind: .appSessionStarted, occurredAt: date(day)),
                now: now
            )
        }
        let output = try AgentSkillRunner.runBuiltInSkills(
            context: context(
                events: events,
                moodCheckIns: [
                    MoodCheckIn(recordedAt: date(6), valence: .unpleasant),
                    MoodCheckIn(recordedAt: date(7), valence: .unpleasant),
                    MoodCheckIn(recordedAt: date(8), valence: .unpleasant),
                ],
                reminderInbox: unreadReminders(count: 3, now: now),
                now: now
            )
        )
        #expect(output.candidates.count == 3)
        #expect(Set(output.candidates.compactMap(\.skillID)).count == 3)
        #expect(output.candidates.allSatisfy { $0.actionToolCall != nil })
        #expect(output.auditEntries.count == 3)
        #expect(output.auditEntries.allSatisfy { $0.status == .succeeded })
    }

    @Test("audit log retains only recent bounded entries")
    func auditRetention() {
        let now = date(8)
        var log = AgentToolAuditLog()
        log.record(
            AgentToolAuditEntry(
                skillID: "old",
                toolID: .inspectMoodStreak,
                status: .succeeded,
                occurredAt: now.addingTimeInterval(-31 * 24 * 3600)
            ),
            now: now
        )
        for offset in 0..<(AgentToolAuditLog.entryLimit + 5) {
            log.record(
                AgentToolAuditEntry(
                    skillID: "current",
                    toolID: .inspectActivityGap,
                    status: .succeeded,
                    occurredAt: now.addingTimeInterval(TimeInterval(offset))
                ),
                now: now
            )
        }
        #expect(log.entries.count == AgentToolAuditLog.entryLimit)
        #expect(log.entries.allSatisfy { $0.skillID == "current" })
    }

    @Test("action tools return effects only when the card skill declared them")
    func actionResolution() throws {
        let registry = try AgentSkillRegistry.builtIn()
        let fatigue = try #require(registry.definition(forRuleID: AgentRuleEngine.ruleFatigueID))
        let allowed = AgentActionToolResolver.resolve(
            AgentToolCall(toolID: .openProfile),
            skillID: fatigue.manifest.id,
            skillRegistry: registry,
            now: date(8)
        )
        #expect(allowed.effect == .openProfile)
        #expect(allowed.auditEntry.status == .succeeded)

        let denied = AgentActionToolResolver.resolve(
            AgentToolCall(toolID: .openWorkout),
            skillID: fatigue.manifest.id,
            skillRegistry: registry,
            now: date(8)
        )
        #expect(denied.effect == nil)
        #expect(denied.auditEntry.status == .deniedNotAllowed)
    }
}
