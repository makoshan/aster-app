import Foundation
import Testing
@testable import AsterCore

@Suite("Native Mini-Pi protocol")
struct MiniPiProtocolTests {
    @Test("tool result messages retain call identity and raw JSON")
    func toolResultMessageRoundTripsWithoutLosingCallIdentity() throws {
        let message = MiniPiMessage.toolResult(
            MiniPiToolResult(
                callID: "call-1",
                toolName: "read_health_summary",
                content: .object([
                    "sleepMinutes": .number(420),
                    "available": .bool(true),
                    "missing": .null,
                ]),
                evidenceRefs: ["health:2026-08-08:sleep"],
                isError: false,
                terminate: false
            )
        )
        let data = try JSONEncoder().encode(message)
        #expect(try JSONDecoder().decode(MiniPiMessage.self, from: data) == message)
    }

    @Test("JSON values encode as provider-compatible untagged JSON")
    func jsonValuesUseUntaggedWireFormat() throws {
        let value = MiniPiJSONValue.object([
            "fields": .array([.string("sleepMinutes"), .number(7)]),
        ])
        let data = try JSONEncoder().encode(value)
        let object = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let fields = try #require(object["fields"] as? [Any])
        #expect(fields[0] as? String == "sleepMinutes")
        #expect(fields[1] as? Double == 7)
    }

    @Test("mobile safety caps are not provider-configurable")
    func mobileRunPolicyHasNonConfigurableSafetyCaps() {
        #expect(MiniPiRunPolicy.maximumTurns == 3)
        #expect(MiniPiRunPolicy.maximumToolCalls == 3)
    }
}
