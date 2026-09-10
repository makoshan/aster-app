// Adapted from saksham2001/PulseLoopiOS LuckRing protocol/decoder/encoder.
// Upstream b35646d0c02329a43b447c8ef708fa9e84fc7695, CC BY 4.0.
// Changes: pure Swift values, strict framing/record validation, P0 only, raw unverified units.
// Attribution and license links: THIRD_PARTY_NOTICES.md.
import Foundation

public enum CenewUUIDs {
    public static let service = "0000F618-0000-1000-8000-00805F9B34FB"
    public static let notify = "0000B001-0000-1000-8000-00805F9B34FB"
    public static let write = "0000B002-0000-1000-8000-00805F9B34FB"
}

public enum CenewProtocolError: Error, Equatable, Sendable {
    case invalidFrameLength, unexpectedPage, invalidPayloadLength, invalidCommand, invalidRecord
}

public struct CenewEnvelope: Equatable, Hashable, Sendable {
    public let pid: UInt8
    public let sequence: UInt8
    public let command: UInt8
    public let dataType: UInt8
    public let payload: Data
    public init(pid: UInt8 = 1, sequence: UInt8 = 0, command: UInt8, dataType: UInt8, payload: Data = Data()) {
        self.pid = pid; self.sequence = sequence; self.command = command
        self.dataType = dataType; self.payload = payload
    }

    public func packets() throws -> [Data] {
        guard payload.count <= 10 + 255 * 19 else { throw CenewProtocolError.invalidPayloadLength }
        guard (1...4).contains(command) else { throw CenewProtocolError.invalidCommand }
        let pages = max(0, (payload.count - 10 + 18) / 19)
        var head = [UInt8](repeating: 0, count: 20)
        head[1] = pid; head[2] = UInt8(pages); head[3] = sequence
        head[4] = command; head[5] = dataType
        head[8] = UInt8(payload.count & 255); head[9] = UInt8(payload.count >> 8)
        let bytes = Array(payload)
        for i in 0..<min(10, bytes.count) { head[10 + i] = bytes[i] }
        var result = [Data(head)]
        for page in 0..<pages {
            var next = [UInt8](repeating: 0, count: 20)
            next[0] = UInt8(page + 1)
            for i in 0..<19 where 10 + page * 19 + i < bytes.count { next[i + 1] = bytes[10 + page * 19 + i] }
            result.append(Data(next))
        }
        return result
    }
}

public struct CenewFrameDecoder: Sendable {
    private var head: [UInt8] = []
    private var body = Data()
    private var nextPage = 1
    public init() {}
    public mutating func reset() { head = []; body = Data(); nextPage = 1 }
    public mutating func consume(_ frame: Data) throws -> CenewEnvelope? {
        do { return try append(frame) } catch { reset(); throw error }
    }
    private mutating func append(_ frame: Data) throws -> CenewEnvelope? {
        let b = Array(frame)
        guard b.count == 20 else { throw CenewProtocolError.invalidFrameLength }
        if b[0] == 0 {
            reset()
            guard (1...4).contains(b[4] & 15) else { throw CenewProtocolError.invalidCommand }
            let length = Int(b[8]) | Int(b[9]) << 8
            guard Int(b[2]) == max(0, (length - 10 + 18) / 19) else { throw CenewProtocolError.invalidPayloadLength }
            head = b; body = Data(b[10..<10 + min(length, 10)])
        } else {
            guard !head.isEmpty, Int(b[0]) == nextPage, nextPage <= Int(head[2]) else { throw CenewProtocolError.unexpectedPage }
            body.append(contentsOf: b[1...]); nextPage += 1
        }
        guard !head.isEmpty, nextPage > Int(head[2]) else { return nil }
        let length = Int(head[8]) | Int(head[9]) << 8
        guard body.count >= length else { throw CenewProtocolError.invalidPayloadLength }
        let result = CenewEnvelope(pid: head[1], sequence: head[3], command: head[4] & 15, dataType: head[5], payload: body.prefix(length))
        reset(); return result
    }
}

public enum CenewHealthRecord: Codable, Equatable, Hashable, Sendable {
    case activity(start: Date, steps: Int, distanceRaw: Int, caloriesRaw: Int)
    case heartRate(time: Date, bpm: Int)
    case bloodOxygen(time: Date, percent: Int)
    case sleep(start: Date, end: Date, stageRaw: UInt8)
}

public enum CenewRecordDecoder {
    public static func decode(_ envelope: CenewEnvelope) throws -> [CenewHealthRecord] {
        guard envelope.command == 1 || envelope.command == 2 else { return [] }
        let p = Array(envelope.payload)
        guard [5, 8, 40, 6].contains(envelope.dataType) else { return [] }
        guard p.count >= 3 else { throw CenewProtocolError.invalidRecord }
        let count = Int(p[2])
        let stride = envelope.dataType == 5 ? 20 : (envelope.dataType == 6 ? 76 : 5)
        guard p.count == 3 + count * stride else { throw CenewProtocolError.invalidRecord }
        if envelope.dataType == 6 {
            var entries: [(UInt8, Date)] = []
            for page in 0..<count {
                let start = 3 + page * 76
                guard p[start] <= 15 else { throw CenewProtocolError.invalidRecord }
                for i in 0..<Int(p[start]) {
                    let offset = start + 1 + i * 5
                    entries.append((p[offset], date(p, offset + 1)))
                }
            }
            var records: [CenewHealthRecord] = []
            for i in entries.indices.dropLast() {
                let current = entries[i], next = entries[i + 1]
                guard next.1 > current.1 else { throw CenewProtocolError.invalidRecord }
                // Start/movement/unknown are NOT guessed to be light sleep. Preserve raw stage.
                if current.0 != 4 && next.0 != 1 {
                    records.append(.sleep(start: current.1, end: next.1, stageRaw: current.0))
                }
            }
            return records
        }
        return (0..<count).map { i in
            let offset = 3 + i * stride, time = date(p, 3 + i * stride)
            switch envelope.dataType {
            case 5: return .activity(start: time, steps: integer(p, offset + 4, 4), distanceRaw: integer(p, offset + 8, 3), caloriesRaw: integer(p, offset + 12, 3))
            case 8: return .heartRate(time: time, bpm: Int(p[offset + 4]))
            default: return .bloodOxygen(time: time, percent: Int(p[offset + 4]))
            }
        }
    }
    private static func integer(_ b: [UInt8], _ offset: Int, _ count: Int) -> Int {
        (0..<count).reduce(0) { $0 | Int(b[offset + $1]) << ($1 * 8) }
    }
    private static func date(_ b: [UInt8], _ offset: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(integer(b, offset, 4)))
    }
}
