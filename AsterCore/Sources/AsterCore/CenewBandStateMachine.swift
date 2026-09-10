// Adapted from saksham2001/PulseLoopiOS LuckRingHistorySync and protocol.
// Upstream b35646d0c02329a43b447c8ef708fa9e84fc7695, CC BY 4.0.
// Changes: synchronous event/action API, strict validation, 12s hard timeout and deduplication.
// Attribution and license links: THIRD_PARTY_NOTICES.md.
import Foundation

public enum CenewBandEvent: Equatable, Sendable {
    case connected, frame(CenewEnvelope), settled, timedOut, disconnected
}
public enum CenewBandFailure: String, Error, Equatable, Sendable {
    case timedOut, disconnected, malformedResponse, rejected
}
public enum CenewBandAction: Equatable, Sendable {
    case write(Data), records([CenewHealthRecord]), deviceInfo(String)
    case armTimeout(TimeInterval), armSettle(TimeInterval), cancelTimers
    case completed, failed(CenewBandFailure)
}
public struct CenewBandStateMachine: Sendable {
    public private(set) var currentDataType: UInt8?
    public static let timeoutSeconds: TimeInterval = 12
    public static let settleSeconds: TimeInterval = 1.5
    private let types: [UInt8] = [2, 5, 8, 40, 6]
    private var index = 0
    private var sequence: UInt8 = 0
    private var seen: Set<CenewEnvelope> = []
    private var recordsSeen: Set<CenewHealthRecord> = []
    private var receivedData = false
    public init() {}
    public mutating func handle(_ event: CenewBandEvent) -> [CenewBandAction] {
        switch event {
        case .connected:
            guard currentDataType == nil else { return [] }
            index = 0; seen = []; recordsSeen = []
            return advance()
        case .disconnected:
            guard currentDataType != nil else { return [.cancelTimers] }
            return fail(.disconnected)
        case .timedOut:
            guard currentDataType != nil else { return [] }
            return fail(.timedOut)
        case .settled:
            guard currentDataType != nil, receivedData else { return [] }
            return advance()
        case .frame(let frame):
            var actions: [CenewBandAction] = []
            // Retransmissions still need ACK, but never duplicate records or reset settle time.
            if frame.command == 1 {
                let ack = CenewEnvelope(pid: frame.pid, sequence: frame.sequence, command: 4, dataType: frame.dataType, payload: Data([1]))
                if let packet = try? ack.packets().first { actions.append(.write(packet)) }
            }
            guard let currentDataType, frame.dataType == currentDataType else { return actions }
            if frame.command == 4 {
                if frame.sequence == sequence &- 1, frame.payload.first != 1 { actions += fail(.rejected) }
                return actions // ACK is command receipt, never history completion.
            }
            guard frame.command == 1 || frame.command == 2, seen.insert(frame).inserted else { return actions }
            do {
                if currentDataType == 2 {
                    guard frame.payload.count >= 6 else { return actions + fail(.malformedResponse) }
                    actions.append(.deviceInfo(frame.payload.dropFirst().prefix(5).map(String.init).joined(separator: ".")))
                    return actions + advance()
                }
                let records = try CenewRecordDecoder.decode(frame).filter { recordsSeen.insert($0).inserted }
                if !records.isEmpty { actions.append(.records(records)) }
                receivedData = true
                // ponytail: upstream silence heuristic; replace only with device-confirmed completion semantics.
                actions.append(.armSettle(Self.settleSeconds))
                return actions
            } catch { return actions + fail(.malformedResponse) }
        }
    }
    private mutating func advance() -> [CenewBandAction] {
        receivedData = false
        guard index < types.count else { currentDataType = nil; seen = []; recordsSeen = []; return [.cancelTimers, .completed] }
        let type = types[index]; index += 1; currentDataType = type
        let request = CenewEnvelope(sequence: sequence, command: 3, dataType: type)
        sequence &+= 1
        guard let packet = try? request.packets().first else { return fail(.malformedResponse) }
        return [.cancelTimers, .write(packet), .armTimeout(Self.timeoutSeconds)]
    }
    private mutating func fail(_ reason: CenewBandFailure) -> [CenewBandAction] {
        currentDataType = nil; receivedData = false; seen = []; recordsSeen = []
        return [.cancelTimers, .failed(reason)]
    }
}
