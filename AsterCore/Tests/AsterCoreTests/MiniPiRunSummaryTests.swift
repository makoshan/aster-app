import Foundation
import Testing
@testable import AsterCore

@Suite("Native Mini-Pi run summaries")
struct MiniPiRunSummaryTests {
    private let now = Date(timeIntervalSince1970: 1_786_115_200)

    private func summary(completedAt: Date) -> MiniPiRunSummary {
        MiniPiRunSummary(
            startedAt: completedAt.addingTimeInterval(-1),
            completedAt: completedAt,
            outcome: .modelCard,
            providerLabel: "Test",
            skillID: "sleep-recovery",
            toolNames: ["load_skill"],
            sharedFields: ["sleepMinutes"],
            evidenceRefs: ["health:sleep"],
            fallbackReason: nil
        )
    }

    @Test("retains recent entries and drops expired entries")
    func retention() {
        var log = MiniPiRunSummaryLog()
        log.record(summary(completedAt: now.addingTimeInterval(-31 * 86_400)), now: now)
        log.record(summary(completedAt: now.addingTimeInterval(-1)), now: now)

        #expect(log.entries.count == 1)
        #expect(log.entries[0].toolNames == ["load_skill"])
    }

    @Test("clearAgentInsightData clears run summaries with other local traces")
    func clear() {
        var state = AsterState.production
        state.recordMiniPiRunSummary(summary(completedAt: now), now: now)
        #expect(state.miniPiRunSummaries.entries.count == 1)

        state.clearAgentInsightData()

        #expect(state.miniPiRunSummaries.entries.isEmpty)
    }
}
