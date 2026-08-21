import Foundation
import Testing
@testable import AsterCore

@Suite("AI conversation context")
struct AIConversationContextTests {
    @Test("a new turn receives prior messages without duplicating the current prompt")
    func newTurnUsesPriorMessages() {
        let messages = [
            AIConversationMessage(role: .user, content: "压力大的时候静息心率会怎么变？"),
            AIConversationMessage(role: .assistant, content: "需要我查看你的静息心率记录吗？"),
        ]

        let context = AIConversationContext.priorMessages(
            from: messages,
            currentPrompt: "可以",
            currentPromptWasPersisted: false
        )

        #expect(context.map(\.content) == messages.map(\.content))
        #expect(!context.contains { $0.content == "可以" })
    }

    @Test("an authorized retry removes the persisted question and local permission receipt")
    func authorizedRetryRemovesCurrentTurn() {
        let messages = [
            AIConversationMessage(role: .user, content: "压力大的时候静息心率会怎么变？"),
            AIConversationMessage(role: .assistant, content: "通常会升高。需要我查看记录吗？"),
            AIConversationMessage(role: .user, content: "可以"),
            AIConversationMessage(role: .assistant, content: "DeepSeek 请求读取本次授权的数据。"),
        ]

        let context = AIConversationContext.priorMessages(
            from: messages,
            currentPrompt: "可以",
            currentPromptWasPersisted: true
        )

        #expect(context.map(\.content) == Array(messages.prefix(2)).map(\.content))
    }

    @Test("conversation context is limited to the ten most recent messages")
    func contextHasTenMessageLimit() {
        let messages = (0..<14).map { index in
            AIConversationMessage(
                role: index.isMultiple(of: 2) ? .user : .assistant,
                content: "message-\(index)"
            )
        }

        let context = AIConversationContext.priorMessages(
            from: messages,
            currentPrompt: "next",
            currentPromptWasPersisted: false
        )

        #expect(context.count == 10)
        #expect(context.first?.content == "message-4")
        #expect(context.last?.content == "message-13")
    }

    @Test("request payload preserves the transcript order and sends the current prompt once")
    func payloadHasOrderedContextAndOneCurrentPrompt() throws {
        let payload = AIChatRequestPayload(
            model: "deepseek-chat",
            systemMessage: "system",
            history: [
                AIConversationMessage(role: .user, content: "压力大会怎么影响静息心率？"),
                AIConversationMessage(role: .assistant, content: "需要我查看你的记录吗？"),
            ],
            prompt: "可以",
            imageAttachments: [],
            temperature: 0.2
        )
        let object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(payload))
                as? [String: Any]
        )
        let messages = try #require(object["messages"] as? [[String: Any]])

        #expect(messages.compactMap { $0["role"] as? String } == [
            "system", "user", "assistant", "user",
        ])
        #expect(messages.compactMap { $0["content"] as? String } == [
            "system",
            "压力大会怎么影响静息心率？",
            "需要我查看你的记录吗？",
            "可以",
        ])
        #expect(messages.filter { $0["content"] as? String == "可以" }.count == 1)
    }
}
