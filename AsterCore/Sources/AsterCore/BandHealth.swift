import Foundation

/// Local, source-labelled records. Public protocol interpretation; no device validation yet.
/// Raw distance/calorie integers are deliberately never presented as metres/kcal.
public struct BandHealthSnapshot: Codable, Equatable, Sendable {
    public let deviceID: UUID
    public let syncedAt: Date
    public let records: [CenewHealthRecord]
    public let rejectedRecordCount: Int
    public let isComplete: Bool
    public var source: String { HealthSourceID.band }

    public init(deviceID: UUID, syncedAt: Date, records: [CenewHealthRecord], isComplete: Bool = true, rejectedRecordCount: Int = 0) {
        self.isComplete = isComplete
        self.deviceID = deviceID
        self.syncedAt = syncedAt
        let valid = records.filter { record in
            let time = record.sampleTime
            guard time.timeIntervalSince1970 >= 946684800,
                  time <= syncedAt.addingTimeInterval(300) else { return false }
            switch record {
            case let .heartRate(_, bpm): return (30...240).contains(bpm)
            case let .bloodOxygen(_, percent): return (70...100).contains(percent)
            case let .activity(_, steps, distance, calories):
                return (0...200_000).contains(steps) && (0...0xFFFFFF).contains(distance) && (0...0xFFFFFF).contains(calories)
            case let .sleep(start, end, stage):
                return end > start && end <= syncedAt.addingTimeInterval(300)
                    && end.timeIntervalSince(start) <= 86400 && (1...5).contains(stage)
            }
        }
        self.rejectedRecordCount = max(0, rejectedRecordCount) + records.count - valid.count
        var unique: [String: CenewHealthRecord] = [:]
        for record in valid { unique[record.sampleKey] = record }
        self.records = unique.values.sorted { $0.sampleKey < $1.sampleKey }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(deviceID: try c.decode(UUID.self, forKey: .deviceID),
                  syncedAt: try c.decode(Date.self, forKey: .syncedAt),
                  records: try c.decode([CenewHealthRecord].self, forKey: .records),
                  isComplete: try c.decodeIfPresent(Bool.self, forKey: .isComplete) ?? false,
                  rejectedRecordCount: try c.decodeIfPresent(Int.self, forKey: .rejectedRecordCount) ?? 0)
    }

    public var latestHeartRate: HeartRateSample? {
        records.compactMap { record -> HeartRateSample? in
            guard case let .heartRate(time, bpm) = record else { return nil }
            return HeartRateSample(beatsPerMinute: Double(bpm), observedAt: time)
        }.max { $0.observedAt < $1.observedAt }
    }

    public var latestOxygen: Int? {
        records.sorted { $0.sampleTime > $1.sampleTime }.compactMap { record -> Int? in
            guard case let .bloodOxygen(_, percent) = record else { return nil }
            return percent
        }.first
    }

    public func steps(on day: Date, calendar: Calendar = .autoupdatingCurrent) -> Int? {
        let buckets = records.compactMap { record -> Int? in
            guard case let .activity(start, steps, _, _) = record,
                  calendar.isDate(start, inSameDayAs: day) else { return nil }
            return steps
        }
        return buckets.isEmpty ? nil : buckets.reduce(0, +)
    }
}

extension CenewHealthRecord {
    var sampleTime: Date {
        switch self {
        case let .activity(time, _, _, _), let .heartRate(time, _),
             let .bloodOxygen(time, _), let .sleep(time, _, _): return time
        }
    }
    var sampleKey: String {
        let kind: String
        switch self {
        case .activity: kind = "activity"
        case .heartRate: kind = "heart"
        case .bloodOxygen: kind = "oxygen"
        case .sleep: kind = "sleep"
        }
        return "\(kind):\(sampleTime.timeIntervalSince1970)"
    }
}

public extension AsterState {
    @discardableResult
    mutating func apply(luckRing incoming: BandHealthSnapshot, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        let before = self
        // Revalidate at the boundary, including decoded archives; upsert by device/kind/time.
        let priorSnapshot = bandHealth
        let previous = bandHealth?.deviceID == incoming.deviceID ? bandHealth?.records ?? [] : []
        let snapshot = BandHealthSnapshot(deviceID: incoming.deviceID, syncedAt: incoming.syncedAt,
                                          records: previous + incoming.records, isComplete: incoming.isComplete,
                                          rejectedRecordCount: incoming.rejectedRecordCount)
        bandHealth = snapshot
        var hearts = Dictionary(heartRateSeries.filter { calendar.isDate($0.observedAt, inSameDayAs: incoming.syncedAt) }
            .map { ($0.observedAt, $0) }, uniquingKeysWith: { first, _ in first })
        for record in snapshot.records {
            if case let .heartRate(time, bpm) = record,
               calendar.isDate(time, inSameDayAs: incoming.syncedAt), hearts[time] == nil {
                hearts[time] = HeartRateSample(beatsPerMinute: Double(bpm), observedAt: time)
            }
        }
        heartRateSeries = hearts.values.sorted { $0.observedAt < $1.observedAt }
        let days = Set(snapshot.records.compactMap { record -> Date? in
            guard case let .activity(start, _, _, _) = record else { return nil }
            return calendar.startOfDay(for: start)
        })
        for day in days {
            guard let steps = snapshot.steps(on: day, calendar: calendar), steps > 0, steps <= 200_000 else { continue }
            let existing = healthHistory.first { calendar.isDate($0.date, inSameDayAs: day) }
            // Daily records have no per-field provenance. Preserve any competing source's value.
            let previousSteps = priorSnapshot?.steps(on: day, calendar: calendar)
            guard existing?.steps == nil || existing?.sources == [HealthSourceID.band]
                    || (previousSteps != nil && existing?.steps == previousSteps) else { continue }
            mergeHealthHistory([DailyHealthRecord(date: day, steps: steps, sources: [HealthSourceID.band])], calendar: calendar, asOf: incoming.syncedAt)
        }
        applyBandSleep(snapshot, calendar: calendar)
        return self != before
    }
}
