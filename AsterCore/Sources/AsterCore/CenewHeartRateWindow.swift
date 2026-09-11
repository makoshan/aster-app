import Foundation

// Stability rules adapted from PulseLoop by Saksham Bhutani and contributors,
// `PulseLoop/Services/RingSyncCoordinator.swift` at commit
// 89024c8847609d7a25103804fa2361eff0f0a5d6, licensed CC BY 4.0.
// Modified for Aster into a transport-independent, deterministic value type.
// See THIRD_PARTY_NOTICES.md.

public struct CenewHeartRateWindow: Sendable {
    public static let warmupDuration: TimeInterval = 5
    public static let contactLossDuration: TimeInterval = 3

    private var beganAt: Date?
    private var lastValidSampleAt: Date?
    private var samples: [Int] = []

    public init() {}

    public mutating func begin(at date: Date) {
        beganAt = date
        lastValidSampleAt = nil
        samples = []
    }

    public mutating func collect(_ beatsPerMinute: Int, at date: Date) {
        guard let beganAt,
              date >= beganAt,
              (30...240).contains(beatsPerMinute)
        else { return }

        lastValidSampleAt = max(lastValidSampleAt ?? date, date)
        guard date.timeIntervalSince(beganAt) >= Self.warmupDuration else {
            return
        }
        samples.append(beatsPerMinute)
        samples = Array(samples.suffix(60))
    }

    public func contactLost(at date: Date) -> Bool {
        guard let lastValidSampleAt, date >= lastValidSampleAt else {
            return false
        }
        return date.timeIntervalSince(lastValidSampleAt) >= Self.contactLossDuration
    }

    public var stableValue: Int? {
        guard samples.count >= 6 else { return nil }
        let center = Self.median(samples)
        let cluster = samples.filter { abs($0 - center) <= 8 }
        guard Double(cluster.count) / Double(samples.count) >= 0.6 else {
            return nil
        }
        return Self.median(cluster)
    }

    private static func median(_ values: [Int]) -> Int {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        guard sorted.count.isMultiple(of: 2) else { return sorted[middle] }
        return (sorted[middle - 1] + sorted[middle]) / 2
    }
}
