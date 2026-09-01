import Foundation

public enum CenewHistoryRefreshPolicy {
    public static let interval: TimeInterval = 30 * 60

    public static func shouldRefresh(
        interaction: CenewBandInteractionState,
        lastCompletedAt: Date?,
        now: Date = Date()
    ) -> Bool {
        guard interaction.canSync, interaction.historyProgress == nil else {
            return false
        }
        guard let lastCompletedAt else { return true }
        let age = now.timeIntervalSince(lastCompletedAt)
        return age >= interval && age >= 0
    }
}
