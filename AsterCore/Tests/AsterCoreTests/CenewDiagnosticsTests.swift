import Foundation
import Testing

@testable import AsterCore

@Suite("Privacy-safe LuckRing diagnostics")
struct CenewDiagnosticsTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("the transient log keeps only its latest 200 whitelisted entries")
    func boundedLog() {
        var log = CenewDiagnosticLog()
        for offset in 0..<250 {
            log.record(
                .decodedEnvelope,
                category: .protocolFlow,
                at: now.addingTimeInterval(Double(offset))
            )
        }

        #expect(log.entries.count == 200)
        #expect(log.entries.first?.sequence == 51)
        #expect(log.entries.last?.sequence == 250)
    }

    @Test("export contains operational metadata but no identity or health fields")
    func exportAllowlist() throws {
        var log = CenewDiagnosticLog()
        log.record(.scanStarted, category: .connection, at: now)
        log.record(
            .operationFailed,
            category: .error,
            at: now.addingTimeInterval(1),
            errorCategory: .bluetoothUnavailable
        )

        let report = log.report(
            generatedAt: now,
            appVersion: "1.0-test",
            systemVersion: "iOS-test",
            firmwareVersion: "1.2.3",
            connectionPhase: .connected,
            notificationsSubscribed: true,
            syncItemNumber: 2,
            syncItemCount: 4
        )
        let json = try #require(String(data: try report.jsonData(), encoding: .utf8))
        let normalized = json.lowercased()

        #expect(normalized.contains("1.0-test"))
        #expect(normalized.contains("ios-test"))
        #expect(normalized.contains("1.2.3"))
        #expect(normalized.contains("connected"))

        for forbidden in [
            "deviceuuid", "device_uuid", "bluetoothaddress", "rawhex",
            "rawpacket", "heartrate", "spo2", "bloodoxygen", "steps",
            "sleeptime", "age", "height", "weight", "apikey",
            "clientsecret", "bearer", "token",
        ] {
            #expect(!normalized.contains(forbidden), "found forbidden field: \(forbidden)")
        }
    }
}
