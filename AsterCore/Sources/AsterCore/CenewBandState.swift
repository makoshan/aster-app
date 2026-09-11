import Foundation

public struct CenewBloodOxygenSample: Codable, Equatable, Sendable {
    public let percent: Int
    public let observedAt: Date

    public init(percent: Int, observedAt: Date) {
        self.percent = percent
        self.observedAt = observedAt
    }
}

public struct CenewActivityBucket: Codable, Equatable, Sendable {
    public let startedAt: Date
    public let steps: Int
    public let distanceMeters: Int

    public init(startedAt: Date, steps: Int, distanceMeters: Int) {
        self.startedAt = startedAt
        self.steps = steps
        self.distanceMeters = distanceMeters
    }
}

/// A local, normalized copy of facts received from a Cenew F618 device.
/// Raw BLE packets are intentionally absent from this persisted model.
public struct CenewBandSnapshot: Codable, Equatable, Sendable {
    public static let sourceName = "LuckRing"

    public var batteryPercent: Int?
    public var isCharging: Bool?
    public var firmwareVersion: String?
    public var lastSyncedAt: Date?
    public var heartRateSamples: [HeartRateSample]
    public var bloodOxygenSamples: [CenewBloodOxygenSample]
    public var activityBuckets: [CenewActivityBucket]
    public var sleepSessions: [CenewSleepSession]

    public var latestHeartRate: HeartRateSample? {
        heartRateSamples.last
    }

    public var latestBloodOxygen: CenewBloodOxygenSample? {
        bloodOxygenSamples.last
    }

    public static let empty = CenewBandSnapshot()

    public init(
        batteryPercent: Int? = nil,
        isCharging: Bool? = nil,
        firmwareVersion: String? = nil,
        lastSyncedAt: Date? = nil,
        heartRateSamples: [HeartRateSample] = [],
        bloodOxygenSamples: [CenewBloodOxygenSample] = [],
        activityBuckets: [CenewActivityBucket] = [],
        sleepSessions: [CenewSleepSession] = []
    ) {
        self.batteryPercent = batteryPercent
        self.isCharging = isCharging
        self.firmwareVersion = firmwareVersion
        self.lastSyncedAt = lastSyncedAt
        self.heartRateSamples = heartRateSamples.sorted { $0.observedAt < $1.observedAt }
        self.bloodOxygenSamples = bloodOxygenSamples.sorted { $0.observedAt < $1.observedAt }
        self.activityBuckets = activityBuckets.sorted { $0.startedAt < $1.startedAt }
        self.sleepSessions = sleepSessions.sorted { $0.startedAt < $1.startedAt }
    }

    mutating func merge(_ events: [CenewBandEvent], syncedAt: Date) {
        for event in events {
            switch event {
            case let .battery(percent, isCharging):
                batteryPercent = percent
                self.isCharging = isCharging
            case let .firmware(version):
                firmwareVersion = version
            case let .heartRate(beatsPerMinute, observedAt):
                heartRateSamples = Self.upsert(
                    heartRateSamples,
                    key: \HeartRateSample.observedAt,
                    value: HeartRateSample(
                        beatsPerMinute: Double(beatsPerMinute),
                        observedAt: observedAt
                    )
                )
            case let .bloodOxygen(percent, observedAt):
                bloodOxygenSamples = Self.upsert(
                    bloodOxygenSamples,
                    key: \CenewBloodOxygenSample.observedAt,
                    value: CenewBloodOxygenSample(
                        percent: percent,
                        observedAt: observedAt
                    )
                )
            case let .activity(startedAt, steps, distanceMeters):
                activityBuckets = Self.upsert(
                    activityBuckets,
                    key: \CenewActivityBucket.startedAt,
                    value: CenewActivityBucket(
                        startedAt: startedAt,
                        steps: steps,
                        distanceMeters: distanceMeters
                    )
                )
            case let .sleep(session):
                sleepSessions = Self.upsert(
                    sleepSessions,
                    key: \CenewSleepSession.startedAt,
                    value: session
                )
            case .measurementFinished, .commandAcknowledged, .unknown:
                break
            }
        }
        if !events.isEmpty {
            lastSyncedAt = max(lastSyncedAt ?? .distantPast, syncedAt)
        }

        // Bound encrypted-state growth while retaining enough history for
        // trends and re-import. Old daily summaries already live in healthHistory.
        heartRateSamples = Array(heartRateSamples.suffix(10_000))
        bloodOxygenSamples = Array(bloodOxygenSamples.suffix(10_000))
        activityBuckets = Array(activityBuckets.suffix(4_000))
        sleepSessions = Array(sleepSessions.suffix(730))
    }

    private static func upsert<Value>(
        _ existing: [Value],
        key: KeyPath<Value, Date>,
        value: Value
    ) -> [Value] {
        var byDate = Dictionary(
            existing.map { ($0[keyPath: key], $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        byDate[value[keyPath: key]] = value
        return byDate.values.sorted { $0[keyPath: key] < $1[keyPath: key] }
    }
}

public extension AsterState {
    /// Merge decoded LuckRing facts into the same AsterState that the app's
    /// encrypted file store already persists. Replaying the same history is
    /// idempotent because each record is keyed by its device timestamp.
    mutating func apply(
        cenewBand events: [CenewBandEvent],
        syncedAt: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) {
        cenewBand.merge(events, syncedAt: syncedAt)

        var records: [DailyHealthRecord] = []
        let activities = Dictionary(grouping: cenewBand.activityBuckets) {
            calendar.startOfDay(for: $0.startedAt)
        }
        for (day, buckets) in activities {
            let bandSteps = buckets.reduce(0) { $0 + $1.steps }
            let existingSteps = healthHistory.first {
                calendar.isDate($0.date, inSameDayAs: day)
            }?.steps
            records.append(
                DailyHealthRecord(
                    date: day,
                    steps: max(existingSteps ?? 0, bandSteps),
                    sources: [CenewBandSnapshot.sourceName]
                )
            )
        }

        let sleeps = Dictionary(grouping: cenewBand.sleepSessions) {
            calendar.startOfDay(for: $0.endedAt)
        }
        for (day, sessions) in sleeps {
            let segments = sessions.flatMap(\.segments)
            let core = segments
                .filter { $0.stage == .core }
                .reduce(0) { $0 + Int($1.end.timeIntervalSince($1.start) / 60) }
            let deep = segments
                .filter { $0.stage == .deep }
                .reduce(0) { $0 + Int($1.end.timeIntervalSince($1.start) / 60) }
            records.append(
                DailyHealthRecord(
                    date: day,
                    sleepMinutes: core + deep,
                    coreSleepMinutes: core,
                    deepSleepMinutes: deep,
                    // The F618 timeline has no REM code. nil means absent;
                    // zero would falsely claim the device measured none.
                    remSleepMinutes: nil,
                    sources: [CenewBandSnapshot.sourceName]
                )
            )
        }
        mergeHealthHistory(records, calendar: calendar, asOf: syncedAt)

        if let latest = cenewBand.sleepSessions.last {
            healthDetails.sleep = SleepDetailSnapshot.make(
                segments: latest.segments.map {
                    SleepStageSegment(
                        stage: $0.stage,
                        start: $0.start,
                        end: $0.end
                    )
                },
                source: CenewBandSnapshot.sourceName,
                isLive: true
            )
            healthDetails.origin = .live
        }
    }

    /// Fulfil the Forget action's privacy promise: remove normalized LuckRing
    /// facts and any daily rows to which this source contributed.
    mutating func clearCenewBandData(
        calendar: Calendar = .autoupdatingCurrent
    ) {
        cenewBand = .empty
        healthHistory.removeAll {
            $0.sources.contains(CenewBandSnapshot.sourceName)
        }
        if healthDetails.sleep.source == CenewBandSnapshot.sourceName {
            healthDetails.sleep = HealthDetailsSnapshot.unavailable.sleep
            healthDetails.origin = .unavailable
        }
        // Empty merge reuses the central metric/history refresh path.
        mergeHealthHistory([], calendar: calendar)
        refreshBiologicalAge(calendar: calendar)
    }
}
