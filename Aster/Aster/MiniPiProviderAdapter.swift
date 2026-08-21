import Foundation

/// OpenAI-compatible transport for the bounded Mini-Pi loop.
/// It deliberately does not reuse the one-shot Coach fallback: silently
/// removing tools would make a failed Pi run look successful.
struct MiniPiProviderAdapter: MiniPiModelClient {
    private struct Request: Encodable {
        struct Tool: Encodable {
            struct Function: Encodable {
                let name: String
                let description: String
                let parameters: MiniPiJSONValue
            }

            let type = "function"
            let function: Function
        }

        let model: String
        let messages: [Message]
        let tools: [Tool]
        let temperature: Double
        let reasoningEffort: String?

        enum CodingKeys: String, CodingKey {
            case model, messages, tools, temperature
            case reasoningEffort = "reasoning_effort"
        }
    }

    private struct Message: Encodable {
        struct ToolCall: Encodable {
            struct Function: Encodable {
                let name: String
                let arguments: String
            }

            let id: String
            let type = "function"
            let function: Function
        }

        let role: String
        let content: String?
        let toolCalls: [ToolCall]?
        let toolCallID: String?

        enum CodingKeys: String, CodingKey {
            case role, content
            case toolCalls = "tool_calls"
            case toolCallID = "tool_call_id"
        }
    }

    private struct Response: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable {
                struct ToolCall: Decodable {
                    struct Function: Decodable {
                        let name: String
                        let arguments: String
                    }

                    let id: String
                    let function: Function
                }

                let content: String?
                let toolCalls: [ToolCall]?

                enum CodingKeys: String, CodingKey {
                    case content
                    case toolCalls = "tool_calls"
                }
            }

            let message: Message
        }

        let choices: [Choice]
    }

    private struct ErrorResponse: Decodable {
        struct Detail: Decodable { let message: String? }
        let error: Detail?
    }

    private let configuration: AIProviderConfiguration
    private let apiKey: String
    private let session: URLSession

    init(configuration: AIProviderConfiguration, apiKey: String) {
        self.configuration = configuration
        self.apiKey = apiKey
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.timeoutIntervalForRequest = 30
        sessionConfiguration.timeoutIntervalForResource = 45
        sessionConfiguration.httpCookieStorage = nil
        sessionConfiguration.urlCache = nil
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: sessionConfiguration)
    }

    func complete(
        messages: [MiniPiMessage],
        tools: [MiniPiToolDefinition],
        signal: MiniPiCancellationSignal
    ) async throws -> MiniPiAssistantResponse {
        guard !Task.isCancelled, !signal.isCancelled() else {
            throw CancellationError()
        }
        let encoder = JSONEncoder()
        let payload = Request(
            model: configuration.model,
            messages: try messages.map(Self.encodeMessage),
            tools: tools.map {
                Request.Tool(
                    function: .init(
                        name: $0.name,
                        description: $0.description,
                        parameters: $0.parameters
                    )
                )
            },
            temperature: configuration.samplingTemperature,
            reasoningEffort: configuration.reasoningEffort
        )
        let body = try encoder.encode(payload)
        guard body.count <= 5 * 1_024 * 1_024 else {
            throw MiniPiModelError.responseTooLarge
        }

        var request = URLRequest(url: configuration.chatCompletionsURL)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")

        let (data, response) = try await session.data(for: request)
        guard data.count <= 1_024 * 1_024 else {
            throw MiniPiModelError.responseTooLarge
        }
        guard let http = response as? HTTPURLResponse else {
            throw MiniPiModelError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            if [400, 404, 422].contains(http.statusCode) {
                throw MiniPiModelError.providerUnsupported
            }
            _ = try? JSONDecoder().decode(ErrorResponse.self, from: data)
            throw MiniPiModelError.invalidResponse
        }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        guard let message = decoded.choices.first?.message else {
            throw MiniPiModelError.invalidResponse
        }
        let calls = try (message.toolCalls ?? []).map { call in
            guard let data = call.function.arguments.data(using: .utf8) else {
                throw MiniPiModelError.invalidResponse
            }
            let arguments = try JSONDecoder().decode(
                [String: MiniPiJSONValue].self,
                from: data
            )
            return MiniPiToolCall(id: call.id, name: call.function.name, arguments: arguments)
        }
        return MiniPiAssistantResponse(
            text: message.content,
            toolCalls: calls
        )
    }

    private static func encodeMessage(_ message: MiniPiMessage) throws -> Message {
        switch message {
        case let .system(text):
            return Message(role: "system", content: text, toolCalls: nil, toolCallID: nil)
        case let .user(text):
            return Message(role: "user", content: text, toolCalls: nil, toolCallID: nil)
        case let .assistant(text, calls):
            return Message(
                role: "assistant",
                content: text,
                toolCalls: try calls.map { call in
                    let data = try JSONEncoder().encode(call.arguments)
                    return Message.ToolCall(
                        id: call.id,
                        function: .init(
                            name: call.name,
                            arguments: String(decoding: data, as: UTF8.self)
                        )
                    )
                },
                toolCallID: nil
            )
        case let .toolResult(result):
            let content = MiniPiJSONValue.object([
                "content": result.content,
                "evidenceRefs": .array(result.evidenceRefs.map(MiniPiJSONValue.string)),
            ])
            let data = try JSONEncoder().encode(content)
            return Message(
                role: "tool",
                content: String(decoding: data, as: UTF8.self),
                toolCalls: nil,
                toolCallID: result.callID
            )
        }
    }
}
