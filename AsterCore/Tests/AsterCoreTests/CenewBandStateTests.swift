import Foundation
import Testing

@testable import AsterCore

@Suite("LuckRing local state")
struct CenewBandStateTests {
    private let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }()
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("decoded facts merge idempotently into the encrypted Aster state model")
    func mergesFacts() throws {
        var state = AsterState.production
        let sleep = CenewSleepSession(
            startedAt: start,
            endedAt: start.addingTimeInterval(900),
            segments: [
                .init(stage: .core, start: start, end: start.addingTimeInterval(300)),
                .init(
                    stage: .deep,
                    start: start.addingTimeInterval(300),
                    end: start.addingTimeInterval(900)
                ),
            ]
        )
        let events: [CenewBandEvent] = [
            .battery(percent: 85, isCharging: true),
            .firmware(version: "1.2.3.4.5"),
            .heartRate(beatsPerMinute: 72, observedAt: start),
            .bloodOxygen(percent: 97, observedAt: start),
            .activity(startedAt: start, steps: 1_234, distanceMeters: 5_000),
            .sleep(sleep),
        ]

        state.apply(cenewBand: events, syncedAt: start, calendar: calendar)
        state.apply(cenewBand: events, syncedAt: start, calendar: calendar)

        #expect(state.cenewBand.batteryPercent == 85)
        #expect(state.cenewBand.isCharging == true)
        #expect(state.cenewBand.firmwareVersion == "1.2.3.4.5")
        #expect(state.cenewBand.heartRateSamples.count == 1)
        #expect(state.cenewBand.bloodOxygenSamples.count == 1)
        #expect(state.cenewBand.activityBuckets.count == 1)
        #expect(state.cenewBand.sleepSessions.count == 1)
        #expect(state.cenewBand.latestBloodOxygen?.percent == 97)

        let day = try #require(state.healthHistory.first {
            calendar.isDate($0.date, inSameDayAs: start)
        })
        #expect(day.steps == 1_234)
        #expect(day.sleepMinutes == 15)
        #expect(day.coreSleepMinutes == 5)
        #expect(day.deepSleepMinutes == 10)
        #expect(day.remSleepMinutes == nil)
        #expect(day.sources.contains(CenewBandSnapshot.sourceName))
        #expect(state.healthDetails.sleep.segments.allSatisfy { $0.stage != .rem })
    }

    @Test("new state field survives persistence and old archives decode empty")
    func persistenceCompatibility() throws {
        var state = AsterState.production
        state.apply(
            cenewBand: [.battery(percent: 64, isCharging: false)],
            syncedAt: start,
            calendar: calendar
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try encoder.encode(state)
        #expect(try decoder.decode(AsterState.self, from: data).cenewBand.batteryPercent == 64)

        var legacy = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        legacy.removeValue(forKey: "cenewBand")
        let legacyData = try JSONSerialization.data(withJSONObject: legacy)
        #expect(try decoder.decode(AsterState.self, from: legacyData).cenewBand == .empty)
    }

    @Test("legacy sleep sessions decode without termination metadata")
    func legacySleepSessionCompatibility() throws {
        let data = try #require(
            """
            {
              "startedAt": "2023-11-14T22:13:20Z",
              "endedAt": "2023-11-14T22:28:20Z",
              "segments": []
            }
            """.data(using: .utf8)
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let session = try decoder.decode(CenewSleepSession.self, from: data)
        #expect(session.termination == nil)
    }

    @Test("forget removes local LuckRing facts and its history rows")
    func clearsBandData() {
        var state = AsterState.production
        state.apply(
            cenewBand: [
                .activity(startedAt: start, steps: 400, distanceMeters: 250),
            ],
            syncedAt: start,
            calendar: calendar
        )
        #expect(state.cenewBand != .empty)

        state.clearCenewBandData(calendar: calendar)
        #expect(state.cenewBand == .empty)
        #expect(
            state.healthHistory.allSatisfy {
                !$0.sources.contains(CenewBandSnapshot.sourceName)
            }
        )
    }
}
