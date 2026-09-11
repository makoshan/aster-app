import Foundation
import Testing

@testable import AsterCore

// Adapted from PulseLoop by Saksham Bhutani and contributors at commit
// b35646d0c02329a43b447c8ef708fa9e84fc7695, licensed CC BY 4.0.
// Modified for Aster: Swift Testing, synthetic fixture metadata, public AsterCore
// names, value-semantic decoding, and explicit malformed-packet errors.

@Suite("Cenew F618 framing")
struct CenewBandProtocolTests {
    private let packetizer = CenewFramePacketizer()

    @Test("the BLE topology stays pinned to the F618 service")
    func uuids() {
        #expect(CenewBandUUIDs.service == "0000F618-0000-1000-8000-00805F9B34FB")
        #expect(CenewBandUUIDs.notify == "0000B001-0000-1000-8000-00805F9B34FB")
        #expect(CenewBandUUIDs.write == "0000B002-0000-1000-8000-00805F9B34FB")
    }

    @Test("synthetic fixture declares that it is not captured user data")
    func fixtureProvenance() throws {
        struct Fixture: Decodable {
            let source: String
            let capturedUserData: Bool
            let frames: [String: String]
        }

        // Keep fixtures outside the test target's SwiftPM resources. Creating a
        // second Bundle.module accessor here shadows AsterCore's localized
        // resource bundle and makes the existing localization contract tests
        // inspect the wrong bundle.
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Cenew/protocol-fixtures.json")
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        #expect(fixture.source == "synthetic")
        #expect(fixture.capturedUserData == false)
        #expect(fixture.frames["requestDeviceInfo"] == "0001000003020000000000000000000000000000")
    }

    @Test("device info request matches the golden head packet")
    func headGoldenBytes() throws {
        let frame = CenewEnvelope(
            command: .request,
            dataType: CenewDataType.deviceInfo,
            payload: [],
            sequence: 0,
            deviceType: 1
        )
        let packets = try packetizer.packets(for: frame)
        #expect(packets.count == 1)
        #expect(packets[0].count == 20)
        #expect(packets[0].hexString == "0001000003020000000000000000000000000000")
    }

    @Test("a 25 byte payload splits into one head and one continuation")
    func splitsPayload() throws {
        let payload = (0..<25).map(UInt8.init)
        #expect(CenewFramePacketizer.continuationPages(payloadLength: payload.count) == 1)

        let packets = try packetizer.packets(
            for: CenewEnvelope(
                command: .send,
                dataType: CenewDataType.mixInfo,
                payload: payload,
                sequence: 3,
                deviceType: 1
            )
        )
        #expect(packets.count == 2)
        #expect([UInt8](packets[0])[2] == 1)
        #expect([UInt8](packets[1])[0] == 1)
        #expect(Array([UInt8](packets[1])[1...15]) == Array(payload[10...24]))
    }

    @Test("ACK echoes the identifiers and accepted status")
    func ackGoldenBytes() {
        let ack = packetizer.ack(dataType: 8, sequence: 5, deviceType: 1)
        #expect(ack.hexString == "0001000504080000010001000000000000000000")
    }

    @Test("single and multi-packet frames round trip without padding")
    func roundTrip() throws {
        let frames = [
            CenewEnvelope(
                command: .send,
                dataType: CenewDataType.battery,
                payload: [88, 1],
                sequence: 9,
                deviceType: 1
            ),
            CenewEnvelope(
                command: .send,
                dataType: CenewDataType.mixInfo,
                payload: (0..<67).map { UInt8($0 & 0xff) },
                sequence: 4,
                deviceType: 1
            ),
        ]

        for frame in frames {
            var decoder = CenewFrameDecoder()
            var completed: CenewEnvelope?
            for packet in try packetizer.packets(for: frame) {
                completed = try decoder.consume(packet) ?? completed
            }
            #expect(completed == frame)
            #expect(completed?.payload.count == frame.payload.count)
        }
    }

    @Test("a new head abandons an incomplete frame")
    func freshHeadRecovers() throws {
        var decoder = CenewFrameDecoder()
        let abandoned = CenewEnvelope(
            command: .send,
            dataType: CenewDataType.historicalActivity,
            payload: (0..<30).map(UInt8.init),
            sequence: 1,
            deviceType: 1
        )
        _ = try decoder.consume(try packetizer.packets(for: abandoned)[0])

        let fresh = CenewEnvelope(
            command: .send,
            dataType: CenewDataType.battery,
            payload: [77, 0],
            sequence: 2,
            deviceType: 1
        )
        let completed = try decoder.consume(try packetizer.packets(for: fresh)[0])
        #expect(completed == fresh)
    }

    @Test("out-of-order pages fail closed and reset the partial frame")
    func rejectsOutOfOrderPage() throws {
        var decoder = CenewFrameDecoder()
        let frame = CenewEnvelope(
            command: .send,
            dataType: CenewDataType.mixInfo,
            payload: (0..<50).map(UInt8.init),
            sequence: 2,
            deviceType: 1
        )
        let packets = try packetizer.packets(for: frame)
        _ = try decoder.consume(packets[0])

        #expect(throws: CenewProtocolError.unexpectedPage(expected: 1, actual: 2)) {
            _ = try decoder.consume(packets[2])
        }
        #expect(try decoder.consume(packets[1]) == nil)
    }

    @Test("short packets and impossible declared lengths are rejected")
    func rejectsMalformedPackets() {
        var decoder = CenewFrameDecoder()
        #expect(throws: CenewProtocolError.invalidPacketLength(actual: 19)) {
            _ = try decoder.consume(Data(repeating: 0, count: 19))
        }

        var impossible = [UInt8](repeating: 0, count: 20)
        impossible[1] = 1
        impossible[4] = CenewCommandType.send.rawValue
        impossible[5] = CenewDataType.battery
        impossible[8] = 11
        #expect(throws: CenewProtocolError.invalidDeclaredLength(length: 11, pages: 0)) {
            _ = try decoder.consume(Data(impossible))
        }
    }

    @Test("a device ACK is a complete frame")
    func parsesDeviceAck() throws {
        var packet = [UInt8](repeating: 0, count: 20)
        packet[1] = 1
        packet[3] = 6
        packet[4] = CenewCommandType.ack.rawValue
        packet[5] = CenewDataType.goals
        packet[8] = 1
        packet[10] = 1

        var decoder = CenewFrameDecoder()
        let frame = try decoder.consume(Data(packet))
        #expect(frame?.command == .ack)
        #expect(frame?.dataType == CenewDataType.goals)
        #expect(frame?.payload == [1])
    }
}

private extension Data {
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
