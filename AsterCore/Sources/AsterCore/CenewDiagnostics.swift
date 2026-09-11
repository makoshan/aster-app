import Foundation

public enum CenewDiagnosticCategory: String, Codable, Equatable, Sendable {
    case connection
    case subscription
    case protocolFlow = "protocol_flow"
    case history
    case measurement
    case error
    case export
}

public enum CenewDiagnosticEvent: String, Codable, Equatable, Sendable {
    case scanStarted = "scan_started"
    case connecting
    case connected
    case notificationSubscribed = "notification_subscribed"
    case historyStarted = "history_started"
    case historyCompleted = "history_completed"
    case measurementStarted = "measurement_started"
    case measurementFinished = "measurement_finished"
    case measurementTimedOut = "measurement_timed_out"
    case disconnected
    case decodedEnvelope = "decoded_envelope"
    case operationFailed = "operation_failed"
    case exportPrepared = "export_prepared"
}

public enum CenewDiagnosticErrorCategory: String, Codable, Equatable, Sendable {
    case bluetoothUnavailable = "bluetooth_unavailable"
    case connectionFailed = "connection_failed"
    case serviceUnavailable = "service_unavailable"
    case channelUnavailable = "channel_unavailable"
    case subscriptionFailed = "subscription_failed"
    case invalidCommand = "invalid_command"
    case invalidFrame = "invalid_frame"
    case exportFailed = "export_failed"
}

public enum CenewDiagnosticConnectionPhase: String, Codable, Equatable, Sendable {
    case idle
    case bluetoothUnavailable = "bluetooth_unavailable"
    case scanning
    case connecting
    case connected
    case syncing
    case failed
}

public struct CenewDiagnosticEntry: Codable, Equatable, Sendable {
    public let sequence: Int
    public let occurredAt: Date
    public let category: CenewDiagnosticCategory
    public let event: CenewDiagnosticEvent
    public let durationMilliseconds: Int?
    public let errorCategory: CenewDiagnosticErrorCategory?
}

public struct CenewDiagnosticsReport: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let generatedAt: Date
    public let appVersion: String
    public let systemVersion: String
    public let firmwareVersion: String?
    public let connectionPhase: CenewDiagnosticConnectionPhase
    public let notificationsSubscribed: Bool
    public let syncItemNumber: Int?
    public let syncItemCount: Int?
    public let eventCounts: [String: Int]
    public let recentEvents: [CenewDiagnosticEntry]

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

/// A transient allowlisted log. It is intentionally not part of AsterState,
/// cannot accept arbitrary metadata, and never stores decoded health values or
/// transport bytes.
public struct CenewDiagnosticLog: Sendable {
    public private(set) var entries: [CenewDiagnosticEntry] = []

    private let maximumEntries: Int
    private var nextSequence = 1

    public init(maximumEntries: Int = 200) {
        self.maximumEntries = max(1, maximumEntries)
    }

    public mutating func record(
        _ event: CenewDiagnosticEvent,
        category: CenewDiagnosticCategory,
        at date: Date = Date(),
        durationMilliseconds: Int? = nil,
        errorCategory: CenewDiagnosticErrorCategory? = nil
    ) {
        entries.append(
            CenewDiagnosticEntry(
                sequence: nextSequence,
                occurredAt: date,
                category: category,
                event: event,
                durationMilliseconds: durationMilliseconds.map { max(0, $0) },
                errorCategory: errorCategory
            )
        )
        nextSequence += 1
        entries = Array(entries.suffix(maximumEntries))
    }

    public func report(
        generatedAt: Date = Date(),
        appVersion: String,
        systemVersion: String,
        firmwareVersion: String?,
        connectionPhase: CenewDiagnosticConnectionPhase,
        notificationsSubscribed: Bool,
        syncItemNumber: Int?,
        syncItemCount: Int?
    ) -> CenewDiagnosticsReport {
        let counts = Dictionary(grouping: entries, by: \CenewDiagnosticEntry.event)
            .reduce(into: [String: Int]()) { result, pair in
                result[pair.key.rawValue] = pair.value.count
            }
        return CenewDiagnosticsReport(
            schemaVersion: 1,
            generatedAt: generatedAt,
            appVersion: appVersion,
            systemVersion: systemVersion,
            firmwareVersion: firmwareVersion,
            connectionPhase: connectionPhase,
            notificationsSubscribed: notificationsSubscribed,
            syncItemNumber: syncItemNumber,
            syncItemCount: syncItemCount,
            eventCounts: counts,
            recentEvents: entries
        )
    }
}
