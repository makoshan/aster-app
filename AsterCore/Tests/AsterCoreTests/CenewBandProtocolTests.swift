import Foundation
import Testing
@testable import AsterCore

struct CenewBandProtocolTests {
    @Test func framingRoundTripAndBounds() throws {
        for length in [0, 1, 10, 11, 29, 30, 79, 4855] {
            let expected = CenewEnvelope(sequence: 7, command: 1, dataType: 8, payload: Data(repeating: 42, count: length))
            var decoder = CenewFrameDecoder()
            var result: CenewEnvelope?
            for packet in try expected.packets() { result = try decoder.consume(packet) }
            #expect(result == expected)
        }
        #expect(throws: CenewProtocolError.invalidPayloadLength) { try CenewEnvelope(command: 1, dataType: 8, payload: Data(count: 4856)).packets() }
    }
    @Test func rejectsBrokenFramesAndRecovers() throws {
        var decoder = CenewFrameDecoder()
        #expect(throws: CenewProtocolError.invalidFrameLength) { try decoder.consume(Data(count: 19)) }
        let frames = try CenewEnvelope(command: 1, dataType: 8, payload: Data(count: 40)).packets()
        #expect(throws: CenewProtocolError.unexpectedPage) { try decoder.consume(frames[1]) }
        _ = try decoder.consume(frames[0])
        #expect(throws: CenewProtocolError.unexpectedPage) { try decoder.consume(frames[2]) }
        _ = try decoder.consume(frames[0]); _ = try decoder.consume(frames[1])
        #expect(throws: CenewProtocolError.unexpectedPage) { try decoder.consume(frames[1]) }
        var bad = frames[0]; bad[8] = 10
        #expect(throws: CenewProtocolError.invalidPayloadLength) { try decoder.consume(bad) }
        let whole = try CenewEnvelope(command: 1, dataType: 2).packets()[0]
        #expect(try decoder.consume(whole)?.dataType == 2)
    }
    @Test func syntheticFixtures() throws {
        struct Fixture: Decodable { let synthetic: Bool; let frames: [[UInt8]] }
        let time = Date(timeIntervalSince1970: 1767323045)
        for name in ["heart-history", "oxygen-history", "activity", "sleep"] {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Cenew/\(name).json")
            let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
            #expect(fixture.synthetic)
            var decoder = CenewFrameDecoder(); var envelope: CenewEnvelope?
            for frame in fixture.frames { envelope = try decoder.consume(Data(frame)) }
            let records = try CenewRecordDecoder.decode(#require(envelope))
            switch name {
            case "heart-history": #expect(records == [.heartRate(time: time, bpm: 60), .heartRate(time: time.addingTimeInterval(60), bpm: 72)])
            case "oxygen-history": #expect(records == [.bloodOxygen(time: time, percent: 96), .bloodOxygen(time: time.addingTimeInterval(60), percent: 98)])
            case "activity": #expect(records == [.activity(start: time, steps: 1234, distanceRaw: 567, caloriesRaw: 89)])
            default: #expect(records == [.sleep(start: time, end: time.addingTimeInterval(600), stageRaw: 1), .sleep(start: time.addingTimeInterval(600), end: time.addingTimeInterval(1200), stageRaw: 2)])
            }
        }
    }
    @Test func rejectsInvalidSleepAndKeepsUnknownStageRaw() throws {
        var payload = [UInt8]([1, 0, 1, 16]) + Array(repeating: UInt8(0), count: 75)
        #expect(throws: CenewProtocolError.invalidRecord) { try CenewRecordDecoder.decode(.init(command: 1, dataType: 6, payload: Data(payload))) }
        payload[3] = 2; payload[4] = 99; payload[5] = 1; payload[9] = 4; payload[10] = 61
        #expect(try CenewRecordDecoder.decode(.init(command: 1, dataType: 6, payload: Data(payload))) == [.sleep(start: Date(timeIntervalSince1970: 1), end: Date(timeIntervalSince1970: 61), stageRaw: 99)])
        payload[10] = 0
        #expect(throws: CenewProtocolError.invalidRecord) { try CenewRecordDecoder.decode(.init(command: 1, dataType: 6, payload: Data(payload))) }
    }
    @Test func rejectsTruncatedRecordsAndIgnoresUnsupportedScores() throws {
        #expect(throws: CenewProtocolError.invalidRecord) { try CenewRecordDecoder.decode(CenewEnvelope(command: 1, dataType: 8, payload: Data([1, 0, 1, 0]))) }
        #expect(try CenewRecordDecoder.decode(CenewEnvelope(command: 1, dataType: 42, payload: Data([1, 0, 1, 0]))) == [])
        #expect(try CenewRecordDecoder.decode(CenewEnvelope(command: 4, dataType: 8, payload: Data([1]))) == [])
    }
}
