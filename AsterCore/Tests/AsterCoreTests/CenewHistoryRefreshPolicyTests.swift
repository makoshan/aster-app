import Foundation
import Testing

@testable import AsterCore

@Suite("LuckRing connected refresh policy")
struct CenewHistoryRefreshPolicyTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("a first refresh is due only while connected and idle")
    func firstRefresh() {
        #expect(CenewHistoryRefreshPolicy.shouldRefresh(
            interaction: .init(phase: .connected),
            lastCompletedAt: nil,
            now: now
        ))
        #expect(!CenewHistoryRefreshPolicy.shouldRefresh(
            interaction: .init(phase: .idle),
            lastCompletedAt: nil,
            now: now
        ))
        #expect(!CenewHistoryRefreshPolicy.shouldRefresh(
            interaction: .init(phase: .syncing),
            lastCompletedAt: nil,
            now: now
        ))
    }

    @Test("measurement and active history work remain mutually exclusive")
    func busyStates() {
        #expect(!CenewHistoryRefreshPolicy.shouldRefresh(
            interaction: .init(
                phase: .connected,
                measurement: .measuring(.heartRate)
            ),
            lastCompletedAt: nil,
            now: now
        ))
        let historyIsDue = CenewHistoryRefreshPolicy.shouldRefresh(
            interaction: .init(
                phase: .connected,
                historyProgress: .init(
                    completedCount: 1,
                    totalCount: 4,
                    currentDataType: CenewDataType.sleep
                )
            ),
            lastCompletedAt: nil,
            now: now
        )
        #expect(historyIsDue == false)
    }

    @Test("refresh becomes due at exactly 30 minutes")
    func intervalBoundary() {
        #expect(!CenewHistoryRefreshPolicy.shouldRefresh(
            interaction: .init(phase: .connected),
            lastCompletedAt: now.addingTimeInterval(-(30 * 60 - 1)),
            now: now
        ))
        #expect(CenewHistoryRefreshPolicy.shouldRefresh(
            interaction: .init(phase: .connected),
            lastCompletedAt: now.addingTimeInterval(-30 * 60),
            now: now
        ))
    }

    @Test("a future completion timestamp cannot trigger refresh")
    func futureTimestamp() {
        #expect(!CenewHistoryRefreshPolicy.shouldRefresh(
            interaction: .init(phase: .connected),
            lastCompletedAt: now.addingTimeInterval(1),
            now: now
        ))
    }
}
