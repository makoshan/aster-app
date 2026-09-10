import Foundation
import Testing
@testable import AsterCore

struct BandHealthTests {
    let date = Date(timeIntervalSince1970: 1767323045)
    let device = UUID(uuidString: "00000000-0000-0000-0000-000000000018")!
    var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0)!; return c }

    @Test func missingZeroAndUnconfirmedUnits() {
        let snapshot = BandHealthSnapshot(deviceID: device, syncedAt: date, records: [
            .activity(start: date, steps: 0, distanceRaw: 123, caloriesRaw: 45),
            .heartRate(time: date, bpm: 0), .bloodOxygen(time: date, percent: 101)
        ])
        #expect(snapshot.records.count == 1)
        #expect(snapshot.rejectedRecordCount == 2)
        #expect(snapshot.latestHeartRate == nil)
        #expect(snapshot.latestOxygen == nil)
        #expect(snapshot.steps(on: date, calendar: calendar) == 0)
        var state = AsterState.production
        state.apply(luckRing: snapshot, calendar: calendar)
        #expect(state.healthHistory.allSatisfy { $0.steps == nil && $0.activeEnergyKilocalories == nil })
    }

    @Test func repeatSyncPreservesMedicalFieldsAndSourcePriority() {
        var state = AsterState.production
        state.healthHistory = [DailyHealthRecord(date: date, hrvMilliseconds: 45, restingHeartRate: 55, steps: 9000, sources: ["Apple Health"])]
        let snapshot = BandHealthSnapshot(deviceID: device, syncedAt: date, records: [
            .heartRate(time: date, bpm: 72), .activity(start: date, steps: 1234, distanceRaw: 400, caloriesRaw: 50)
        ])
        let changed = state.apply(luckRing: snapshot, calendar: calendar)
        #expect(changed)
        let repeated = state.apply(luckRing: snapshot, calendar: calendar)
        #expect(!repeated)
        #expect(state.heartRateSeries.count == 1)
        #expect(state.healthHistory[0].hrvMilliseconds == 45)
        #expect(state.healthHistory[0].restingHeartRate == 55)
        #expect(state.healthHistory[0].steps == 9000)
    }

    @Test func incrementalBucketsAndArchiveCompatibility() throws {
        var state = AsterState.production
        let first = BandHealthSnapshot(deviceID: device, syncedAt: date, records: [.activity(start: date, steps: 1234, distanceRaw: 0, caloriesRaw: 0)])
        state.apply(luckRing: first, calendar: calendar)
        let later = date.addingTimeInterval(60)
        state.apply(luckRing: BandHealthSnapshot(deviceID: device, syncedAt: later, records: [.activity(start: later, steps: 100, distanceRaw: 0, caloriesRaw: 0)]), calendar: calendar)
        #expect(state.healthHistory.first?.steps == 1334)
        #expect(try JSONDecoder().decode(AsterState.self, from: JSONEncoder().encode(state)).bandHealth == state.bandHealth)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        object.removeValue(forKey: "bandHealth")
        #expect(try JSONDecoder().decode(AsterState.self, from: JSONSerialization.data(withJSONObject: object)).bandHealth == nil)
    }
    @Test func mixedSourceIncrementalStepsAndDiagnostics() {
        var state = AsterState.production
        state.healthHistory = [DailyHealthRecord(date: date, hrvMilliseconds: 45, sources: ["Apple Health"])]
        state.apply(luckRing: BandHealthSnapshot(deviceID: device, syncedAt: date,
            records: [.activity(start: date, steps: 100, distanceRaw: 0, caloriesRaw: 0)]), calendar: calendar)
        let later = date.addingTimeInterval(60)
        state.apply(luckRing: BandHealthSnapshot(deviceID: device, syncedAt: later,
            records: [.activity(start: later, steps: 100, distanceRaw: 0, caloriesRaw: 0), .heartRate(time: later, bpm: 0)], isComplete: false), calendar: calendar)
        #expect(state.healthHistory[0].steps == 200)
        #expect(state.healthHistory[0].hrvMilliseconds == 45)
        #expect(state.bandHealth?.rejectedRecordCount == 1)
        #expect(state.bandHealth?.isComplete == false)
    }

    @Test func decodedSnapshotValidatesRanges() throws {
        let clean = BandHealthSnapshot(deviceID: device, syncedAt: date, records: [])
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(clean)) as? [String: Any])
        object["records"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode([CenewHealthRecord.heartRate(time: date, bpm: 255)]))
        let decoded = try JSONDecoder().decode(BandHealthSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.latestHeartRate == nil)
        #expect(decoded.rejectedRecordCount == 1)
    }

    @Test func sleepNightSelectionReplayAndCompetingSource() {
        var state = AsterState.production
        let start = date.addingTimeInterval(-3600)
        let old = start.addingTimeInterval(-86400)
        let snapshot = BandHealthSnapshot(deviceID: device, syncedAt: date, records: [
            .sleep(start: old, end: old.addingTimeInterval(600), stageRaw: 2),
            .sleep(start: start, end: start.addingTimeInterval(600), stageRaw: 1),
            .sleep(start: start.addingTimeInterval(600), end: start.addingTimeInterval(1200), stageRaw: 2),
            .sleep(start: start.addingTimeInterval(1200), end: start.addingTimeInterval(1800), stageRaw: 3),
            .sleep(start: start.addingTimeInterval(1800), end: start.addingTimeInterval(2400), stageRaw: 5)
        ])
        state.apply(luckRing: snapshot, calendar: calendar)
        #expect(state.healthDetails.sleep.asleepMinutes == 20)
        #expect(state.healthDetails.sleep.stageMinutes[.rem] == nil)
        #expect(state.healthDetails.sleep.segments.count == 2)
        #expect(state.healthDetails.sleep.scoreBreakdown.isEmpty)
        let insight = AgentInsightInput.make(from: state, at: date, calendar: calendar)
        #expect(insight.today.sleepMinutes == nil)
        #expect(insight.today.timeInBedMinutes == nil)
        #expect(insight.today.bedtimeLocal == nil)
        #expect(insight.today.wakeTimeLocal == nil)
        #expect(HealthEvidencePacket.make(from: state, at: date, calendar: calendar).sleepMinutes == nil)
        #expect(state.todayMainSleepMinutes(now: date, calendar: calendar) == 0)
        #expect(state.healthHistory.allSatisfy { $0.sleepMinutes == nil })
        let repeated = state.apply(luckRing: snapshot, calendar: calendar)
        #expect(!repeated)
        state.healthDetails.sleep = .summary(asleepMinutes: 480, source: "Apple Health", isLive: true, wakeTime: date)
        state.apply(luckRing: snapshot, calendar: calendar)
        #expect(state.healthDetails.sleep.asleepMinutes == 480)
        #expect(state.healthDetails.sleep.source == "Apple Health")
    }

    @Test func overlappingSleepCannotInflateTotals() {
        var state = AsterState.production
        state.apply(luckRing: BandHealthSnapshot(deviceID: device, syncedAt: date, records: [
            .sleep(start: date.addingTimeInterval(-1200), end: date, stageRaw: 2),
            .sleep(start: date.addingTimeInterval(-600), end: date, stageRaw: 3)
        ]), calendar: calendar)
        #expect(state.healthDetails.sleep.asleepMinutes == 0)
    }

}
