import Foundation

public enum CenewWakeEvidenceLevel: String, Codable, Equatable, Sendable {
    case sleepEnded
    case activityAfterSleep
}

/// Conservative evidence derived from facts already returned by the ring.
/// Neither level means that the wearer definitely stood up or left the bed.
public struct CenewWakeEvidence: Codable, Equatable, Sendable {
    public let occurredAt: Date
    public let corroboratedAt: Date?
    public let level: CenewWakeEvidenceLevel
    public let source: String

    public init(
        occurredAt: Date,
        corroboratedAt: Date?,
        level: CenewWakeEvidenceLevel,
        source: String
    ) {
        self.occurredAt = occurredAt
        self.corroboratedAt = corroboratedAt
        self.level = level
        self.source = source
    }

    public func isFresh(
        at now: Date,
        maximumAge: TimeInterval = 2 * 60 * 60
    ) -> Bool {
        let age = now.timeIntervalSince(occurredAt)
        return age >= 0 && age <= maximumAge
    }
}

public enum CenewWakeEvidenceResolver {
    public static func latest(
        sessions: [CenewSleepSession],
        activity: [CenewActivityBucket],
        now: Date,
        corroborationWindow: TimeInterval = 90 * 60
    ) -> CenewWakeEvidence? {
        guard let session = (sessions
            .filter { $0.termination == .wakeMarker && $0.endedAt <= now }
            .max(by: { $0.endedAt < $1.endedAt }))
        else { return nil }

        let corroborationDeadline = session.endedAt.addingTimeInterval(
            max(0, corroborationWindow)
        )
        let corroboratingActivity = activity
            .filter {
                $0.steps > 0
                    && $0.startedAt >= session.endedAt
                    && $0.startedAt <= corroborationDeadline
                    && $0.startedAt <= now
            }
            .min(by: { $0.startedAt < $1.startedAt })

        return CenewWakeEvidence(
            occurredAt: session.endedAt,
            corroboratedAt: corroboratingActivity?.startedAt,
            level: corroboratingActivity == nil ? .sleepEnded : .activityAfterSleep,
            source: CenewBandSnapshot.sourceName
        )
    }
}
