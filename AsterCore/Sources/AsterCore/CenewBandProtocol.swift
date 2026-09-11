import Foundation

// Adapted from PulseLoop by Saksham Bhutani and contributors at commit
// b35646d0c02329a43b447c8ef708fa9e84fc7695, licensed CC BY 4.0.
// Modified for Aster: public value types, no CoreBluetooth dependency, and
// explicit fail-closed errors for malformed packets. See THIRD_PARTY_NOTICES.md.

/// Fixed GATT identifiers used by Cenew K6 Protocol B devices in the F618 family.
public enum CenewBandUUIDs {
    public static let service = "0000F618-0000-1000-8000-00805F9B34FB"
    public static let notify = "0000B001-0000-1000-8000-00805F9B34FB"
    public static let write = "0000B002-0000-1000-8000-00805F9B34FB"
    public static let deviceType: UInt8 = 1
}

public enum CenewCommandType: UInt8, Codable, Equatable, Sendable {
    case send = 1
    case sendNoAck = 2
    case request = 3
    case ack = 4
}

/// Data types that Aster currently sends or decodes. Unknown values are still
/// preserved on `CenewEnvelope.dataType` for forward-compatible diagnostics.
public enum CenewDataType {
    public static let deviceInfo: UInt8 = 2
    public static let battery: UInt8 = 3
    public static let liveActivity: UInt8 = 4
    public static let historicalActivity: UInt8 = 5
    public static let sleep: UInt8 = 6
    public static let liveHeartRate: UInt8 = 7
    public static let historicalHeartRate: UInt8 = 8
    public static let deviceSync: UInt8 = 9
    public static let findDevice: UInt8 = 11
    public static let liveBloodOxygen: UInt8 = 20
    public static let heartRateControl: UInt8 = 24
    public static let historicalBloodOxygen: UInt8 = 40
    public static let userInfo: UInt8 = 102
    public static let language: UInt8 = 103
    public static let time: UInt8 = 104
    public static let dataSwitch: UInt8 = 109
    public static let mixInfo: UInt8 = 110
    public static let goals: UInt8 = 111
    public static let pairFinished: UInt8 = 120
    public static let callAlarm: UInt8 = 124
    public static let automaticHeartRate: UInt8 = 128
    public static let unbind: UInt8 = 159
}

public struct CenewEnvelope: Codable, Equatable, Sendable {
    public var command: CenewCommandType
    public var dataType: UInt8
    public var payload: [UInt8]
    public var sequence: UInt8
    public var deviceType: UInt8

    public init(
        command: CenewCommandType,
        dataType: UInt8,
        payload: [UInt8],
        sequence: UInt8 = 0,
        deviceType: UInt8 = CenewBandUUIDs.deviceType
    ) {
        self.command = command
        self.dataType = dataType
        self.payload = payload
        self.sequence = sequence
        self.deviceType = deviceType
    }
}

public enum CenewProtocolError: Error, Equatable, Sendable {
    case invalidPacketLength(actual: Int)
    case invalidCommand(UInt8)
    case invalidDeclaredLength(length: Int, pages: Int)
    case unexpectedPage(expected: Int, actual: Int)
    case payloadTooLarge(length: Int)
}

/// Splits one logical command into the fixed 20-byte packets accepted by F618.
public struct CenewFramePacketizer: Sendable {
    public static let packetSize = 20
    private static let headPayloadSize = 10
    private static let continuationPayloadSize = 19

    public init() {}

    public static func continuationPages(payloadLength: Int) -> Int {
        guard payloadLength > headPayloadSize else { return 0 }
        return (payloadLength - headPayloadSize + continuationPayloadSize - 1)
            / continuationPayloadSize
    }

    public func packets(for envelope: CenewEnvelope) throws -> [Data] {
        let payload = envelope.payload
        let pages = Self.continuationPages(payloadLength: payload.count)
        guard payload.count <= Int(UInt16.max), pages <= Int(UInt8.max) else {
            throw CenewProtocolError.payloadTooLarge(length: payload.count)
        }

        var head = [UInt8](repeating: 0, count: Self.packetSize)
        head[1] = envelope.deviceType
        head[2] = UInt8(pages)
        head[3] = envelope.sequence
        head[4] = envelope.command.rawValue
        head[5] = envelope.dataType
        // Bytes 6...7 are the vendor CRC field. K6 Protocol B leaves it zero.
        head[8] = UInt8(payload.count & 0xff)
        head[9] = UInt8((payload.count >> 8) & 0xff)
        for index in 0..<min(Self.headPayloadSize, payload.count) {
            head[Self.headPayloadSize + index] = payload[index]
        }

        var result = [Data(head)]
        if pages > 0 {
            for page in 1...pages {
                var packet = [UInt8](repeating: 0, count: Self.packetSize)
                packet[0] = UInt8(page)
                let payloadStart = Self.headPayloadSize
                    + (page - 1) * Self.continuationPayloadSize
                for index in 0..<Self.continuationPayloadSize
                where payloadStart + index < payload.count {
                    packet[1 + index] = payload[payloadStart + index]
                }
                result.append(Data(packet))
            }
        }
        return result
    }

    /// Builds the mandatory response to a device-initiated `.send` frame.
    public func ack(dataType: UInt8, sequence: UInt8, deviceType: UInt8) -> Data {
        var packet = [UInt8](repeating: 0, count: Self.packetSize)
        packet[1] = deviceType
        packet[3] = sequence
        packet[4] = CenewCommandType.ack.rawValue
        packet[5] = dataType
        packet[8] = 1
        packet[10] = 1
        return Data(packet)
    }
}

/// Value-semantic reassembler for F618 notification packets.
public struct CenewFrameDecoder: Sendable {
    private struct Partial: Sendable {
        let command: CenewCommandType
        let dataType: UInt8
        let sequence: UInt8
        let deviceType: UInt8
        let pageCount: Int
        let declaredLength: Int
        var payload: [UInt8]
        var receivedPages: Int
    }

    private var partial: Partial?

    public init() {}

    public mutating func reset() {
        partial = nil
    }

    public mutating func consume(_ data: Data) throws -> CenewEnvelope? {
        let bytes = [UInt8](data)
        guard bytes.count == CenewFramePacketizer.packetSize else {
            partial = nil
            throw CenewProtocolError.invalidPacketLength(actual: bytes.count)
        }
        if bytes[0] == 0 {
            return try consumeHead(bytes)
        }
        return try consumeContinuation(bytes)
    }

    private mutating func consumeHead(_ bytes: [UInt8]) throws -> CenewEnvelope? {
        // A new head is authoritative and abandons any incomplete older frame.
        partial = nil
        let rawCommand = bytes[4] & 0x0f
        guard let command = CenewCommandType(rawValue: rawCommand) else {
            throw CenewProtocolError.invalidCommand(rawCommand)
        }

        let dataType = bytes[5]
        let sequence = bytes[3]
        let deviceType = bytes[1]
        if command == .ack {
            return CenewEnvelope(
                command: .ack,
                dataType: dataType,
                payload: [bytes[10]],
                sequence: sequence,
                deviceType: deviceType
            )
        }

        let declaredLength = Int(bytes[8]) | (Int(bytes[9]) << 8)
        let pages = Int(bytes[2])
        let capacity = 10 + pages * 19
        guard declaredLength <= capacity,
              (pages == 0 || declaredLength > 10)
        else {
            throw CenewProtocolError.invalidDeclaredLength(
                length: declaredLength,
                pages: pages
            )
        }

        let headCount = min(10, declaredLength)
        let headPayload = Array(bytes[10..<(10 + headCount)])
        guard pages > 0 else {
            return CenewEnvelope(
                command: command,
                dataType: dataType,
                payload: headPayload,
                sequence: sequence,
                deviceType: deviceType
            )
        }

        partial = Partial(
            command: command,
            dataType: dataType,
            sequence: sequence,
            deviceType: deviceType,
            pageCount: pages,
            declaredLength: declaredLength,
            payload: headPayload,
            receivedPages: 0
        )
        return nil
    }

    private mutating func consumeContinuation(_ bytes: [UInt8]) throws -> CenewEnvelope? {
        guard var current = partial else { return nil }
        let actualPage = Int(bytes[0])
        let expectedPage = current.receivedPages + 1
        guard actualPage == expectedPage else {
            partial = nil
            throw CenewProtocolError.unexpectedPage(
                expected: expectedPage,
                actual: actualPage
            )
        }

        current.payload.append(contentsOf: bytes[1..<20])
        current.receivedPages = actualPage
        guard current.receivedPages >= current.pageCount else {
            partial = current
            return nil
        }

        partial = nil
        return CenewEnvelope(
            command: current.command,
            dataType: current.dataType,
            payload: Array(current.payload.prefix(current.declaredLength)),
            sequence: current.sequence,
            deviceType: current.deviceType
        )
    }
}
