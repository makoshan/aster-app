import Foundation
import Testing
@testable import AsterCore

@Suite("AI chat streaming")
struct AIChatStreamTests {
    @Test("chat payload opts into provider streaming")
    func payloadEncodesStreaming() throws {
        let payload = AIChatRequestPayload(
            model: "deepseek-chat",
            systemMessage: "system",
            history: [],
            prompt: "你好",
            imageAttachments: [],
            temperature: 0.2,
            stream: true
        )
        let object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(payload))
                as? [String: Any]
        )

        #expect(object["stream"] as? Bool == true)
    }

    @Test("SSE decoder emits every text delta and completion")
    func textDeltasAreDecoded() throws {
        let first = try AIChatStreamDecoder.decode(
            line: #"data: {"choices":[{"delta":{"content":"你"}}]}"#
        )
        let second = try AIChatStreamDecoder.decode(
            line: #"data: {"choices":[{"delta":{"content":"好"}}]}"#
        )
        let done = try AIChatStreamDecoder.decode(line: "data: [DONE]")

        #expect(first == [.text("你")])
        #expect(second == [.text("好")])
        #expect(done == [.done])
    }

    @Test("provider finish reason completes a stream without a final DONE line")
    func finishReasonCompletesStream() throws {
        let events = try AIChatStreamDecoder.decode(
            line: #"data: {"choices":[{"delta":{"content":"好"},"finish_reason":"stop"}]}"#
        )

        #expect(events == [.text("好"), .done])
    }

    @Test("truncated or filtered provider output is not a successful completion")
    func incompleteFinishReasonsStayIncomplete() throws {
        let length = try AIChatStreamDecoder.decode(
            line: #"data: {"choices":[{"delta":{"content":"半句话"},"finish_reason":"length"}]}"#
        )
        let filtered = try AIChatStreamDecoder.decode(
            line: #"data: {"choices":[{"delta":{},"finish_reason":"content_filter"}]}"#
        )

        #expect(length == [.text("半句话"), .incomplete("length")])
        #expect(filtered == [.incomplete("content_filter")])
    }

    @Test("streamed tool-call fragments remain joinable")
    func toolCallFragmentsAreDecoded() throws {
        let name = try AIChatStreamDecoder.decode(
            line: #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"name":"request_health_data","arguments":""}}]}}]}"#
        )
        let arguments = try AIChatStreamDecoder.decode(
            line: #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\"capability_ids\":[\"health.sleep\"]}"}}]}}]}"#
        )
        var accumulators: [Int: AIChatStreamToolCallAccumulator] = [:]
        for delta in name + arguments {
            guard case let .toolCall(index, _, _) = delta else { continue }
            var accumulator = accumulators[index] ?? AIChatStreamToolCallAccumulator()
            accumulator.append(delta)
            accumulators[index] = accumulator
        }
        let accumulator = try #require(accumulators[0])

        #expect(accumulator.name == "request_health_data")
        #expect(accumulator.arguments == #"{"capability_ids":["health.sleep"]}"#)
    }

    @Test("interleaved tool calls stay separate and one complete request remains parseable")
    func interleavedToolCallsStaySeparate() throws {
        let lines = [
            #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"name":"request_health_data","arguments":"{\"capability_ids\":[\"health.sleep\"],"}},{"index":1,"function":{"name":"ignored","arguments":"{}"}}]}}]}"#,
            #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"reason\":\"解释睡眠提醒\"}"}}]},"finish_reason":"tool_calls"}]}"#,
        ]
        var accumulators: [Int: AIChatStreamToolCallAccumulator] = [:]
        for line in lines {
            for delta in try AIChatStreamDecoder.decode(line: line) {
                guard case let .toolCall(index, _, _) = delta else { continue }
                var accumulator = accumulators[index] ?? AIChatStreamToolCallAccumulator()
                accumulator.append(delta)
                accumulators[index] = accumulator
            }
        }

        #expect(accumulators[0]?.name == "request_health_data")
        #expect(accumulators[1]?.name == "ignored")
        let request = AIHealthDataToolRequest.parse(
            arguments: try #require(accumulators[0]?.arguments),
            availableCapabilities: [
                AIDataCapability(id: .sleep, title: "睡眠", valuePreview: "", source: "")
            ],
            prompt: "解释睡眠提醒"
        )
        #expect(request?.requestedCapabilities == [.sleep])
        #expect(request?.reason == "解释睡眠提醒")
    }

    @Test("SSE comments and empty lines are ignored")
    func keepAliveLinesAreIgnored() throws {
        #expect(try AIChatStreamDecoder.decode(line: ": keep-alive").isEmpty)
        #expect(try AIChatStreamDecoder.decode(line: "").isEmpty)
    }
}
