import Foundation
import Testing
@testable import AsterCore

struct CenewBandStateMachineTests {
    @Test func serialQueueAcknowledgementsAndCompletion() {
        var machine = CenewBandStateMachine()
        #expect(machine.handle(.connected).contains(.armTimeout(12)))
        #expect(machine.currentDataType == 2)
        #expect(machine.handle(.connected).isEmpty)
        #expect(machine.handle(.frame(.init(command: 4, dataType: 2, payload: Data([1])))).isEmpty)
        #expect(machine.currentDataType == 2)
        _ = machine.handle(.frame(.init(command: 1, dataType: 2, payload: Data([1, 1, 2, 3, 4, 5]))))
        for type: UInt8 in [5, 8, 40, 6] {
            #expect(machine.currentDataType == type)
            let actions = machine.handle(.frame(.init(command: 1, dataType: type, payload: Data([0, 0, 0]))))
            #expect(actions.contains(.armSettle(1.5)))
            #expect(machine.currentDataType == type)
            let settled = machine.handle(.settled)
            if type == 6 { #expect(settled.contains(.completed)) }
        }
        #expect(machine.currentDataType == nil)
    }
    @Test func duplicateFramesAckWithoutReconsumingOrDelaying() {
        var machine = CenewBandStateMachine()
        _ = machine.handle(.connected)
        _ = machine.handle(.frame(.init(command: 1, dataType: 2, payload: Data(repeating: 1, count: 6))))
        _ = machine.handle(.frame(.init(command: 1, dataType: 5, payload: Data([0, 0, 0]))))
        _ = machine.handle(.settled)
        let heart = CenewEnvelope(sequence: 7, command: 1, dataType: 8, payload: Data([1, 0, 1, 1, 2, 3, 4, 72]))
        #expect(machine.handle(.frame(heart)).contains { if case .records = $0 { true } else { false } })
        #expect(machine.handle(.frame(heart)).count == 1) // ACK only
        let replay = CenewEnvelope(sequence: 8, command: 1, dataType: 8, payload: heart.payload)
        #expect(!machine.handle(.frame(replay)).contains { if case .records = $0 { true } else { false } })
    }
    @Test func timeoutDisconnectAndMalformedAreFailures() {
        for event in [CenewBandEvent.timedOut, .disconnected] {
            var machine = CenewBandStateMachine(); _ = machine.handle(.connected)
            #expect(machine.handle(event).contains(.failed(event == .timedOut ? .timedOut : .disconnected)))
            #expect(machine.currentDataType == nil)
            #expect(machine.handle(.settled).isEmpty)
        }
        var machine = CenewBandStateMachine(); _ = machine.handle(.connected)
        #expect(machine.handle(.frame(.init(command: 1, dataType: 2))).contains(.failed(.malformedResponse)))
    }
}
