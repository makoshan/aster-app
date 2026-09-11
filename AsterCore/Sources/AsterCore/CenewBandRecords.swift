import Foundation

// Adapted from PulseLoop by Saksham Bhutani and contributors at commit
// b35646d0c02329a43b447c8ef708fa9e84fc7695, licensed CC BY 4.0.
// Modified for Aster: facts-only value types, conservative range validation,
// direct stage intervals, and no PulseLoop UI or persistence dependencies.
// See THIRD_PARTY_NOTICES.md.

public struct CenewSleepSegment: Codable, Equatable, Sendable {
    public let stage: SleepStageKind
    public let start: Date
    public let end: Date

    public init(stage: SleepStageKind, start: Date, end: Date) {
        self.stage = stage
        self.start = start
        self.end = max(start, end)
    }
}

public enum CenewSleepTermination: String, Codable, Equatable, Sendable {
    /// The firmware emitted its explicit type-4 wake/end marker.
    case wakeMarker

    /// Parsing reached another session or the end of the available stream.
    /// This is a data boundary, not evidence that the wearer woke up.
    case streamBoundary
}

public struct CenewSleepSession: Codable, Equatable, Sendable {
    public let startedAt: Date
    public let endedAt: Date
    public let segments: [CenewSleepSegment]
    public let termination: CenewSleepTermination?

    public init(
        startedAt: Date,
        endedAt: Date,
        segments: [CenewSleepSegment],
        termination: CenewSleepTermination? = nil
    ) {
        self.startedAt = startedAt
        self.endedAt = max(startedAt, endedAt)
        self.segments = segments
        self.termination = termination
    }
}

public enum CenewMeasurementKind: Equatable, Sendable {
    case heartRate
    case bloodOxygen
}

/// Transient facts emitted by the F618 decoder. This deliberately has no
/// blood-pressure, stress, readiness, or recovery cases: Aster only exposes
/// records whose byte layout and product meaning are in the validated scope.
public enum CenewBandEvent: Equatable, Sendable {
    case battery(percent: Int, isCharging: Bool)
    case firmware(version: String)
    case activity(startedAt: Date, steps: Int, distanceMeters: Int)
    case heartRate(beatsPerMinute: Int, observedAt: Date)
    case bloodOxygen(percent: Int, observedAt: Date)
    case sleep(CenewSleepSession)
    case measurementFinished(kind: CenewMeasurementKind, at: Date)
    case commandAcknowledged(dataType: UInt8)
    case unknown(dataType: UInt8, payload: Data)
}

public struct CenewBandRecordDecoder: Sendable {
    public init() {}

    public func decode(
        _ envelope: CenewEnvelope,
        now: Date = Date()
    ) -> [CenewBandEvent] {
        if envelope.command == .ack {
            return [.commandAcknowledged(dataType: envelope.dataType)]
        }

        switch envelope.dataType {
        case CenewDataType.deviceInfo:
            return decodeDeviceInfo(envelope.payload)
        case CenewDataType.battery:
            return decodeBattery(envelope.payload)
        case CenewDataType.liveActivity, CenewDataType.historicalActivity:
            return decodeActivity(envelope.payload)
        case CenewDataType.sleep:
            return decodeSleep(envelope.payload)
        case CenewDataType.liveHeartRate:
            return decodeScalarRecords(
                envelope.payload,
                validRange: 30...240,
                empty: [.measurementFinished(kind: .heartRate, at: now)]
            ) { .heartRate(beatsPerMinute: $0, observedAt: $1) }
        case CenewDataType.historicalHeartRate:
            return decodeScalarRecords(
                envelope.payload,
                validRange: 30...240,
                empty: []
            ) { .heartRate(beatsPerMinute: $0, observedAt: $1) }
        case CenewDataType.liveBloodOxygen:
            return decodeScalarRecords(
                envelope.payload,
                validRange: 1...100,
                empty: [.measurementFinished(kind: .bloodOxygen, at: now)]
            ) { .bloodOxygen(percent: $0, observedAt: $1) }
        case CenewDataType.historicalBloodOxygen:
            return decodeScalarRecords(
                envelope.payload,
                validRange: 1...100,
                empty: []
            ) { .bloodOxygen(percent: $0, observedAt: $1) }
        case CenewDataType.deviceSync,
             CenewDataType.findDevice,
             CenewDataType.pairFinished,
             CenewDataType.unbind:
            return [.commandAcknowledged(dataType: envelope.dataType)]
        default:
            return [
                .unknown(
                    dataType: envelope.dataType,
                    payload: Data(envelope.payload)
                ),
            ]
        }
    }

    private func decodeDeviceInfo(_ payload: [UInt8]) -> [CenewBandEvent] {
        guard payload.count >= 6 else { return [] }
        let version = payload[1...5]
            .map { String(Int($0)) }
            .joined(separator: ".")
        return [.firmware(version: version)]
    }

    private func decodeBattery(_ payload: [UInt8]) -> [CenewBandEvent] {
        guard let first = payload.first else { return [] }
        let percent = Int(first)
        guard (0...100).contains(percent) else { return [] }
        return [
            .battery(
                percent: percent,
                isCharging: payload.count > 1 && payload[1] != 0
            ),
        ]
    }

    private func decodeActivity(_ payload: [UInt8]) -> [CenewBandEvent] {
        records(in: payload, stride: 20).compactMap { record in
            let seconds = CenewBytes.u32(record, at: 0)
            guard seconds > 0 else { return nil }
            return .activity(
                startedAt: Date(timeIntervalSince1970: TimeInterval(seconds)),
                steps: Int(CenewBytes.u32(record, at: 4)),
                distanceMeters: CenewBytes.u24(record, at: 8)
            )
        }
    }

    private func decodeScalarRecords(
        _ payload: [UInt8],
        validRange: ClosedRange<Int>,
        empty: [CenewBandEvent],
        make: (Int, Date) -> CenewBandEvent
    ) -> [CenewBandEvent] {
        let decoded: [CenewBandEvent] = records(in: payload, stride: 5).compactMap {
            record -> CenewBandEvent? in
            let seconds = CenewBytes.u32(record, at: 0)
            let value = Int(record[4])
            guard seconds > 0, validRange.contains(value) else { return nil }
            return make(
                value,
                Date(timeIntervalSince1970: TimeInterval(seconds))
            )
        }
        return decoded.isEmpty ? empty : decoded
    }

    /// `[total u16][items u8]` followed by fixed-size records. The total field
    /// is not a byte count in every firmware revision, so item count and the
    /// actual buffer bounds are the safe parsing contract.
    private func records(in payload: [UInt8], stride: Int) -> [[UInt8]] {
        guard payload.count >= 3, stride > 0 else { return [] }
        let count = Int(payload[2])
        guard count > 0 else { return [] }

        var result: [[UInt8]] = []
        result.reserveCapacity(count)
        var offset = 3
        for _ in 0..<count {
            guard offset + stride <= payload.count else { break }
            result.append(Array(payload[offset..<(offset + stride)]))
            offset += stride
        }
        return result
    }

    private func decodeSleep(_ payload: [UInt8]) -> [CenewBandEvent] {
        guard payload.count >= 3 else { return [] }
        let pageCount = Int(payload[2])
        var entries: [(type: UInt8, time: UInt32)] = []
        var offset = 3

        for _ in 0..<pageCount {
            guard offset + 76 <= payload.count else { return [] }
            let validCount = Int(payload[offset])
            guard validCount <= 15 else { return [] }
            offset += 1

            for slot in 0..<15 {
                let type = payload[offset]
                let time = CenewBytes.u32(payload, at: offset + 1)
                if slot < validCount {
                    guard (1...5).contains(type), time > 0 else { return [] }
                    entries.append((type, time))
                }
                offset += 5
            }
        }

        return sleepSessions(from: entries).map(CenewBandEvent.sleep)
    }

    private func sleepSessions(
        from entries: [(type: UInt8, time: UInt32)]
    ) -> [CenewSleepSession] {
        var sessions: [CenewSleepSession] = []
        var segments: [CenewSleepSegment] = []

        func flush(termination: CenewSleepTermination) {
            guard let first = segments.first, let last = segments.last else {
                segments = []
                return
            }
            sessions.append(
                CenewSleepSession(
                    startedAt: first.start,
                    endedAt: last.end,
                    segments: segments,
                    termination: termination
                )
            )
            segments = []
        }

        for index in entries.indices {
            let entry = entries[index]
            if entry.type == 1, !segments.isEmpty {
                flush(termination: .streamBoundary)
            }
            if entry.type == 4 {
                flush(termination: .wakeMarker)
                continue
            }
            guard index + 1 < entries.count else { continue }

            let next = entries[index + 1]
            guard next.time > entry.time else { continue }
            let stage: SleepStageKind = entry.type == 2 ? .deep : .core
            segments.append(
                CenewSleepSegment(
                    stage: stage,
                    start: Date(timeIntervalSince1970: TimeInterval(entry.time)),
                    end: Date(timeIntervalSince1970: TimeInterval(next.time))
                )
            )
        }
        flush(termination: .streamBoundary)
        return sessions
    }
}

private enum CenewBytes {
    static func u24(_ bytes: [UInt8], at index: Int) -> Int {
        guard bytes.count >= index + 3 else { return 0 }
        return Int(bytes[index])
            | (Int(bytes[index + 1]) << 8)
            | (Int(bytes[index + 2]) << 16)
    }

    static func u32(_ bytes: [UInt8], at index: Int) -> UInt32 {
        guard bytes.count >= index + 4 else { return 0 }
        return UInt32(bytes[index])
            | (UInt32(bytes[index + 1]) << 8)
            | (UInt32(bytes[index + 2]) << 16)
            | (UInt32(bytes[index + 3]) << 24)
    }
}
