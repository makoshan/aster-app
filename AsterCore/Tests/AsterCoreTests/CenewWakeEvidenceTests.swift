import Foundation
import Testing

@testable import AsterCore

@Suite("Conservative LuckRing wake evidence")
struct CenewWakeEvidenceTests {
    private let wake = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("an explicit firmware wake marker produces sleep-ended evidence")
    func explicitWakeMarker() throws {
        let evidence = try #require(
            CenewWakeEvidenceResolver.latest(
                sessions: [session(termination: .wakeMarker)],
                activity: [],
                now: wake
            )
        )

        #expect(evidence.level == .sleepEnded)
        #expect(evidence.occurredAt == wake)
        #expect(evidence.corroboratedAt == nil)
        #expect(evidence.source == CenewBandSnapshot.sourceName)
        #expect(evidence.isFresh(at: wake.addingTimeInterval(2 * 60 * 60)))
        #expect(!evidence.isFresh(at: wake.addingTimeInterval(2 * 60 * 60 + 1)))
    }

    @Test("stream boundaries and legacy sessions do not imply wake")
    func ambiguousTermination() {
        #expect(
            CenewWakeEvidenceResolver.latest(
                sessions: [session(termination: .streamBoundary)],
                activity: [],
                now: wake
            ) == nil
        )
        #expect(
            CenewWakeEvidenceResolver.latest(
                sessions: [session(termination: nil)],
                activity: [],
                now: wake
            ) == nil
        )
    }

    @Test("non-zero activity within 90 minutes corroborates sleep end")
    func postSleepActivity() throws {
        let activityAt = wake.addingTimeInterval(45 * 60)
        let evidence = try #require(
            CenewWakeEvidenceResolver.latest(
                sessions: [session(termination: .wakeMarker)],
                activity: [
                    .init(startedAt: activityAt, steps: 12, distanceMeters: 8),
                ],
                now: activityAt
            )
        )

        #expect(evidence.level == .activityAfterSleep)
        #expect(evidence.occurredAt == wake)
        #expect(evidence.corroboratedAt == activityAt)
    }

    @Test("activity before, empty, late, or in the future does not corroborate")
    func invalidActivityAndFutureSession() throws {
        let evidence = try #require(
            CenewWakeEvidenceResolver.latest(
                sessions: [session(termination: .wakeMarker)],
                activity: [
                    .init(startedAt: wake.addingTimeInterval(-1), steps: 20, distanceMeters: 10),
                    .init(startedAt: wake.addingTimeInterval(30), steps: 0, distanceMeters: 0),
                    .init(startedAt: wake.addingTimeInterval(90 * 60 + 1), steps: 20, distanceMeters: 10),
                ],
                now: wake.addingTimeInterval(3 * 60 * 60)
            )
        )
        #expect(evidence.level == .sleepEnded)
        #expect(evidence.corroboratedAt == nil)

        #expect(
            CenewWakeEvidenceResolver.latest(
                sessions: [session(termination: .wakeMarker)],
                activity: [],
                now: wake.addingTimeInterval(-1)
            ) == nil
        )
    }

    private func session(
        termination: CenewSleepTermination?
    ) -> CenewSleepSession {
        CenewSleepSession(
            startedAt: wake.addingTimeInterval(-8 * 60 * 60),
            endedAt: wake,
            segments: [
                .init(
                    stage: .core,
                    start: wake.addingTimeInterval(-8 * 60 * 60),
                    end: wake
                ),
            ],
            termination: termination
        )
    }
}
