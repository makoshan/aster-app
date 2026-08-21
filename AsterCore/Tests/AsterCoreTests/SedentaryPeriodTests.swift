import Foundation
import Testing
@testable import AsterCore

@Suite("Fitbit sedentary periods")
struct SedentaryPeriodTests {
    private func summaryJSON() -> Data {
        Data(
            """
            {
              "sleepMinutes": null,
              "hrvMilliseconds": null,
              "restingHeartRate": null,
              "steps": 3210,
              "source": "Google Health / Fitbit",
              "deviceNames": ["Charge 6"],
              "sedentaryPeriods": [
                {
                  "id": "morning",
                  "startedAt": "2026-07-30T01:02:00Z",
                  "endedAt": "2026-07-30T01:35:00Z",
                  "durationMinutes": 33,
                  "source": "FITBIT"
                },
                {
                  "id": "afternoon",
                  "startedAt": "2026-07-30T05:39:00Z",
                  "endedAt": "2026-07-30T07:14:00Z",
                  "durationMinutes": 95,
                  "source": "Charge 6"
                }
              ],
              "metrics": [],
              "coverage": {
                "catalogTotal": 39,
                "modelMapped": 39,
                "authorizedTypes": 33,
                "availableTypes": 1,
                "emptyTypes": 32,
                "failedTypes": 0,
                "permissionRequiredTypes": 6
              },
              "updatedAt": "2026-07-30T08:00:00Z"
            }
            """.utf8
        )
    }

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    @Test("Google Health summary preserves every returned sedentary interval")
    func summaryPreservesIntervals() throws {
        let summary = try decoder().decode(
            GoogleHealthSummary.self,
            from: summaryJSON()
        )
        let object = try #require(
            JSONSerialization.jsonObject(
                with: JSONEncoder().encode(summary)
            ) as? [String: Any]
        )
        let periods = try #require(
            object["sedentaryPeriods"] as? [[String: Any]]
        )

        #expect(periods.count == 2)
        #expect(periods.map { $0["durationMinutes"] as? Int } == [33, 95])
    }

    @Test("app state persists sedentary intervals after a Google Health refresh")
    func statePersistsIntervals() throws {
        let summary = try decoder().decode(
            GoogleHealthSummary.self,
            from: summaryJSON()
        )
        var state = AsterState.production
        state.apply(googleHealth: summary)

        let object = try #require(
            JSONSerialization.jsonObject(
                with: JSONEncoder().encode(state)
            ) as? [String: Any]
        )
        let periods = try #require(
            object["sedentaryPeriods"] as? [[String: Any]]
        )

        #expect(periods.count == 2)
    }

    @Test("explicit QA mock account includes a reviewable sedentary timeline")
    func mockAccountIncludesTimeline() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let date = try #require(
            calendar.date(
                from: DateComponents(year: 2026, month: 7, day: 30, hour: 18)
            )
        )
        let state = AsterState.mockAccount(for: date, calendar: calendar)
        let summary = try #require(
            state.sedentaryDaySummary(on: date, calendar: calendar)
        )

        #expect(summary.periods.count == 3)
        #expect(summary.totalMinutes == 207)
        #expect(summary.longestPeriod?.durationMinutes == 95)
    }

    @Test("the day summary only counts periods that started on the asked day")
    func daySummaryScopesToCivilDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let today = try #require(
            calendar.date(
                from: DateComponents(year: 2026, month: 7, day: 30, hour: 9)
            )
        )
        let yesterday = try #require(
            calendar.date(byAdding: .day, value: -1, to: today)
        )

        var state = AsterState.production
        let summary = try decoder().decode(
            GoogleHealthSummary.self,
            from: summaryJSON()
        )
        state.apply(googleHealth: summary)
        // summaryJSON periods start 2026-07-30 09:02/13:39 in Asia/Shanghai.

        let scoped = try #require(
            state.sedentaryDaySummary(on: today, calendar: calendar)
        )
        #expect(scoped.periods.count == 2)
        #expect(
            state.sedentaryDaySummary(on: yesterday, calendar: calendar) == nil
        )
    }

    @Test("production sanitizing drops mock sedentary periods with the rest")
    func sanitizerClearsMockSedentaryPeriods() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let date = try #require(
            calendar.date(
                from: DateComponents(year: 2026, month: 7, day: 30, hour: 18)
            )
        )
        let mock = AsterState.mockAccount(for: date, calendar: calendar)
        #expect(!mock.sedentaryPeriods.isEmpty)

        let sanitized = mock.sanitizedForProduction()

        #expect(sanitized.sedentaryPeriods.isEmpty)
    }

    @Test("civil day stays Gregorian even on a Buddhist-calendar device")
    func civilDayIgnoresDeviceCalendarEra() throws {
        let shanghai = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try #require(
            ISO8601DateFormatter().date(from: "2026-07-30T02:15:00Z")
        )

        let range = GoogleHealthCivilRange.currentDay(
            now: now,
            timeZone: shanghai
        )

        #expect(range.start.dateOnly == "2026-07-30")
        #expect(range.end.dateOnly == "2026-07-31")

        // A Buddhist-calendar device would report year 2569 for the same
        // instant; the filter must still say 2026 or Google matches nothing.
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = shanghai
        #expect(buddhist.dateComponents([.year], from: now).year == 2_569)
    }

    @Test("civil day follows the requested time zone across the date line")
    func civilDayFollowsTimeZone() throws {
        let now = try #require(
            ISO8601DateFormatter().date(from: "2026-07-30T02:15:00Z")
        )
        let shanghai = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let losAngeles = try #require(
            TimeZone(identifier: "America/Los_Angeles")
        )

        #expect(
            GoogleHealthCivilRange
                .currentDay(now: now, timeZone: shanghai)
                .start.dateOnly == "2026-07-30"
        )
        #expect(
            GoogleHealthCivilRange
                .currentDay(now: now, timeZone: losAngeles)
                .start.dateOnly == "2026-07-29"
        )
    }

    @Test("direct probe parsing keeps fractional-second sedentary intervals")
    func directProbeParsesFractionalSeconds() throws {
        let probes = [
            GoogleHealthDirectProbe(
                id: "sedentary-period",
                data: Data(
                    #"{"dataPoints":[{"name":"p1","dataSource":{"platform":"FITBIT"},"sedentaryPeriod":{"interval":{"startTime":"2026-07-30T01:02:00.123Z","endTime":"2026-07-30T01:35:00.000Z"}}}]}"#.utf8
                )
            ),
        ]
        let now = try #require(
            ISO8601DateFormatter().date(from: "2026-07-30T12:00:00Z")
        )

        let summary = GoogleHealthDirectSummaryBuilder.build(
            probes: probes,
            pairedDevicesData: nil,
            now: now
        )

        #expect(summary.sedentaryPeriods.count == 1)
        #expect(summary.sedentaryPeriods.first?.durationMinutes == 33)
    }
}
