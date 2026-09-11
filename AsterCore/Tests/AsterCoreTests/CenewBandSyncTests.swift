import Foundation
import Testing

@testable import AsterCore

@Suite("Cenew F618 commands")
struct CenewBandCommandTests {
    private let date = Date(timeIntervalSince1970: 1_700_000_000)
    private let utc = TimeZone(secondsFromGMT: 0)!

    @Test("request sequence increments and wraps")
    func rollingSequence() {
        var encoder = CenewBandCommandEncoder(initialSequence: 254)
        #expect(encoder.request(CenewDataType.deviceInfo).sequence == 254)
        #expect(encoder.request(CenewDataType.battery).sequence == 255)
        #expect(encoder.request(CenewDataType.deviceSync).sequence == 0)
    }

    @Test("startup bundle uses the vendor property order and explicit first-pair flag")
    func startupBundle() {
        var encoder = CenewBandCommandEncoder()
        let frame = encoder.startupBundle(
            profile: .init(sex: .male, age: 36, heightCentimeters: 178, weightKilograms: 70),
            stepGoal: 8_000,
            firstPair: true,
            date: date,
            timeZone: utc,
            languageCode: 0
        )

        #expect(frame.command == .send)
        #expect(frame.dataType == CenewDataType.mixInfo)
        let properties = CenewMixInfo.decode(frame.payload)
        #expect(properties.map(\.type) == [102, 104, 124, 103, 109, 111, 120])
        #expect(properties.first?.data == [0, 0, 0, 0, 0, 36, 178, 70, 0])
        #expect(properties.last?.data == [1, 0])
    }

    @Test("subsequent connect does not trigger pairing again")
    func reconnectBundle() {
        var encoder = CenewBandCommandEncoder()
        let frame = encoder.startupBundle(
            profile: .anonymous,
            stepGoal: 10_000,
            firstPair: false,
            date: date,
            timeZone: utc
        )
        #expect(CenewMixInfo.decode(frame.payload).last?.data == [0, 0])
    }

    @Test("background monitoring has the documented eight-byte layout")
    func monitoring() {
        var encoder = CenewBandCommandEncoder()
        let frame = encoder.automaticMonitoring(
            heartRate: true,
            intervalMinutes: 30,
            bloodOxygen: true
        )
        #expect(frame.dataType == CenewDataType.automaticHeartRate)
        #expect(frame.payload == [1, 0, 30, 1, 0, 0, 0, 0])
    }

    @Test("spot controls and unbind use their own documented opcodes")
    func controls() {
        var encoder = CenewBandCommandEncoder()
        #expect(encoder.liveHeartRate(on: true).payload == [1])
        #expect(encoder.liveHeartRate(on: true).dataType == CenewDataType.heartRateControl)
        #expect(encoder.liveBloodOxygen(on: true).payload == [1, 0, 0, 0, 0])
        #expect(encoder.unbind().dataType == CenewDataType.unbind)
    }
}

@Suite("Cenew F618 history synchronization")
struct CenewBandHistorySyncTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("catalog includes only the four facts Aster currently imports")
    func catalog() {
        #expect(CenewBandHistorySync.catalog == [5, 6, 8, 40])
    }

    @Test("data settle advances one type at a time")
    func advancesAfterSettle() {
        var sync = CenewBandHistorySync(settleSeconds: 1.5, stallSeconds: 6)
        #expect(sync.totalItemCount == 4)
        #expect(sync.completedItemCount == 0)
        #expect(
            sync.start(now: start) == .request(
                CenewEnvelope(
                    command: .request,
                    dataType: CenewDataType.historicalActivity,
                    payload: []
                )
            )
        )
        #expect(sync.currentType == CenewDataType.historicalActivity)
        #expect(sync.currentItemNumber == 1)
        #expect(sync.completedItemCount == 0)

        sync.noteReceived(
            dataType: CenewDataType.historicalActivity,
            now: start.addingTimeInterval(1)
        )
        #expect(sync.poll(now: start.addingTimeInterval(2)) == .none)
        guard case let .request(frame) = sync.poll(now: start.addingTimeInterval(2.6)) else {
            Issue.record("expected the sleep request after activity settled")
            return
        }
        #expect(frame.dataType == CenewDataType.sleep)
        #expect(frame.sequence == 1)
        #expect(sync.currentItemNumber == 2)
        #expect(sync.completedItemCount == 1)
    }

    @Test("a silent or unsupported stream is skipped after the stall deadline")
    func advancesAfterStall() {
        var sync = CenewBandHistorySync(
            catalog: [CenewDataType.historicalHeartRate],
            settleSeconds: 1.5,
            stallSeconds: 6
        )
        #expect(sync.start(now: start).requestedDataType == CenewDataType.historicalHeartRate)
        #expect(sync.poll(now: start.addingTimeInterval(5.9)) == .none)
        #expect(sync.poll(now: start.addingTimeInterval(6)) == .completed)
        #expect(sync.isRunning == false)
        #expect(sync.completedItemCount == 1)
        #expect(sync.currentItemNumber == nil)
    }

    @Test("reentrant start is ignored and cancel clears the pass")
    func reentrancyAndCancel() {
        var sync = CenewBandHistorySync()
        _ = sync.start(now: start)
        #expect(sync.start(now: start) == .none)
        sync.cancel()
        #expect(sync.isRunning == false)
        #expect(sync.poll(now: start.addingTimeInterval(100)) == .none)
    }
}

private extension CenewHistorySyncStep {
    var requestedDataType: UInt8? {
        guard case let .request(frame) = self else { return nil }
        return frame.dataType
    }
}
