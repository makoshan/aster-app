import Foundation

enum AIProviderServiceError: LocalizedError {
    case missingAPIKey
    case consentRequired
    case invalidResponse
    case irrelevantHealthDataRequest
    case server(Int, String?)
    case responseTooLarge
    case imageInputUnsupported
    case localProviderUnsupported
    case insightNotParseable
    /// 模型看懂了照片，并且说这不是食物。不是故障，别让人去查网络。
    case mealPhotoHasNoFood

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            L("svc.ai.missingAPIKey")
        case .consentRequired:
            L("svc.ai.consentRequired")
        case .invalidResponse:
            L("svc.ai.invalidResponse")
        case .irrelevantHealthDataRequest:
            L("svc.ai.irrelevantHealthDataRequest")
        case let .server(code, message):
            message.map { L("svc.ai.serverWithMessage", "\(code)", $0) }
                ?? L("svc.ai.server", "\(code)")
        case .responseTooLarge:
            L("svc.ai.responseTooLarge")
        case .imageInputUnsupported:
            L("svc.ai.imageInputUnsupported")
        case .localProviderUnsupported:
            L("svc.ai.localProviderUnsupported")
        case .insightNotParseable:
            L("svc.ai.insightNotParseable")
        case .mealPhotoHasNoFood:
            L("store.meal.notFood")
        }
    }
}

enum AIProviderReply {
    case message(String)
    case healthDataRequest(AIHealthDataToolRequest)
}

enum AIProviderStreamEvent: Sendable {
    case textDelta(String)
    case healthDataRequest(AIHealthDataToolRequest)
}

struct AIProviderService {
    private struct ChatResponse: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable {
                struct ToolCall: Decodable {
                    struct Function: Decodable {
                        let name: String
                        let arguments: String
                    }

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
        struct Detail: Decodable {
            let message: String?
        }
        let error: Detail?
    }

    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 60
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    func send(
        prompt: String,
        history: [AIConversationMessage],
        localPacket: HealthEvidencePacket,
        authorizedPacket: AuthorizedHealthEvidencePacket?,
        configuration: AIProviderConfiguration,
        apiKey: String?,
        imageAttachment: AIImageAttachment? = nil
    ) async throws -> AIProviderReply {
        let language = LocalizationStore.shared.current
        if configuration.kind == .local {
            return .message(
                LocalPrivateAgent.response(to: prompt, packet: localPacket, language: language)
            )
        }
        let preparation = try chatPreparation(
            localPacket: localPacket,
            authorizedPacket: authorizedPacket,
            configuration: configuration,
            language: language
        )
        return try await performRequest(
            systemMessage: preparation.systemMessage,
            prompt: prompt,
            history: history,
            configuration: configuration,
            apiKey: apiKey,
            imageAttachments: imageAttachment.map { [$0] } ?? [],
            requestableCapabilities: preparation.requestableCapabilities,
            language: language
        )
    }

    func testConnection(
        configuration: AIProviderConfiguration,
        apiKey: String?
    ) async throws {
        let language = LocalizationStore.shared.current
        let reply = try await performRequest(
            systemMessage: "You are checking whether an AI endpoint is reachable.",
            prompt: "Reply with OK.",
            history: [],
            configuration: configuration,
            apiKey: apiKey,
            imageAttachments: [],
            requestableCapabilities: [],
            language: language
        )
        guard case let .message(content) = reply,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            throw AIProviderServiceError.invalidResponse
        }
    }

    func stream(
        prompt: String,
        history: [AIConversationMessage],
        localPacket: HealthEvidencePacket,
        authorizedPacket: AuthorizedHealthEvidencePacket?,
        configuration: AIProviderConfiguration,
        apiKey: String?,
        imageAttachment: AIImageAttachment? = nil
    ) -> AsyncThrowingStream<AIProviderStreamEvent, Error> {
        let language = LocalizationStore.shared.current
        if configuration.kind == .local {
            let response = LocalPrivateAgent.response(
                to: prompt,
                packet: localPacket,
                language: language
            )
            return AsyncThrowingStream { continuation in
                continuation.yield(.textDelta(response))
                continuation.finish()
            }
        }

        let preparation: (systemMessage: String, requestableCapabilities: [AIDataCapability])
        do {
            preparation = try chatPreparation(
                localPacket: localPacket,
                authorizedPacket: authorizedPacket,
                configuration: configuration,
                language: language
            )
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await performStreamingRequest(
                        systemMessage: preparation.systemMessage,
                        prompt: prompt,
                        history: history,
                        configuration: configuration,
                        apiKey: apiKey,
                        imageAttachments: imageAttachment.map { [$0] } ?? [],
                        requestableCapabilities: preparation.requestableCapabilities,
                        language: language,
                        continuation: continuation
                    )
                    continuation.finish()
                } catch {
                    if Task.isCancelled {
                        continuation.finish(throwing: CancellationError())
                    } else {
                        continuation.finish(throwing: error)
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 云端估热量。设备端的 `VisionMealAnalyzer` 只认得出大类，份量和
    /// 热量全靠查表；配了带视觉的模型时，同一张图能读出"半碗饭 + 一份
    /// 三文鱼"这种份量差别，所以这条路优先，失败再回落设备端。
    func sendMealAnalysis(
        images: [AIImageAttachment],
        configuration: AIProviderConfiguration,
        apiKey: String?
    ) async throws -> MealAnalysisResponse {
        guard !images.isEmpty else {
            throw AIProviderServiceError.invalidResponse
        }
        guard configuration.kind != .local else {
            throw AIProviderServiceError.localProviderUnsupported
        }
        let language = LocalizationStore.shared.current
        let reply = try await performRequest(
            systemMessage: MealVisionPrompt.systemMessage(language: language),
            prompt: MealVisionPrompt.userMessage(imageCount: images.count, language: language),
            history: [],
            configuration: configuration,
            apiKey: apiKey,
            imageAttachments: images,
            requestableCapabilities: [],
            language: language
        )
        guard case let .message(content) = reply else {
            throw AIProviderServiceError.invalidResponse
        }
        // 「没有食物」和「模型没按格式答」要分开报：前者让人换张照片，
        // 后者让人重试或换模型。以前两者都是一句「无法识别的响应」。
        switch MealVisionParser.outcome(content) {
        case let .meal(analysis):
            return analysis
        case .notFood:
            throw AIProviderServiceError.mealPhotoHasNoFood
        case .unparseable:
            throw AIProviderServiceError.invalidResponse
        }
    }

    func sendWorkoutAnalysis(
        summaryJSON: String,
        localResponse: String,
        configuration: AIProviderConfiguration,
        apiKey: String?
    ) async throws -> String {
        if configuration.kind == .local {
            return localResponse
        }
        let language = LocalizationStore.shared.current
        let systemMessage = L("ai.prompt.workoutBase", language: language)
        let reply = try await performRequest(
            systemMessage: systemMessage,
            prompt: L("ai.prompt.workoutInput", language: language, summaryJSON),
            history: [],
            configuration: configuration,
            apiKey: apiKey,
            imageAttachments: [],
            requestableCapabilities: [],
            language: language
        )
        guard case let .message(content) = reply else {
            throw AIProviderServiceError.invalidResponse
        }
        return content
    }

    /// 每日 AI 分析。和聊天不同，这里没有「用户这次想问什么」，所以
    /// 请求体是一份写死字段的健康汇总（`AgentInsightInput`），发送范围
    /// 由设置页的开关一次性说明，不再逐次弹授权卡。
    func sendDailyInsight(
        input: AgentInsightInput,
        configuration: AIProviderConfiguration,
        apiKey: String?
    ) async throws -> DailyInsightResponse {
        guard configuration.kind != .local else {
            throw AIProviderServiceError.localProviderUnsupported
        }
        let language = LocalizationStore.shared.current
        let reply = try await performRequest(
            systemMessage: AgentInsightPrompt.systemMessage(language: language),
            prompt: AgentInsightPrompt.userMessage(for: input, language: language),
            history: [],
            configuration: configuration,
            apiKey: apiKey,
            imageAttachments: [],
            requestableCapabilities: [],
            language: language
        )
        guard case let .message(content) = reply else {
            throw AIProviderServiceError.invalidResponse
        }
        guard let insight = AgentInsightParser.parse(content) else {
            throw AIProviderServiceError.insightNotParseable
        }
        return insight
    }

    private func performRequest(
        systemMessage: String,
        prompt: String,
        history: [AIConversationMessage],
        configuration: AIProviderConfiguration,
        apiKey: String?,
        imageAttachments: [AIImageAttachment],
        requestableCapabilities: [AIDataCapability],
        language: AppLanguage
    ) async throws -> AIProviderReply {
        if !imageAttachments.isEmpty, !configuration.supportsImageInput {
            throw AIProviderServiceError.imageInputUnsupported
        }
        let apiKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !configuration.requiresAPIKey || apiKey?.isEmpty == false else {
            throw AIProviderServiceError.missingAPIKey
        }

        let encoder = JSONEncoder()
        let payload = AIChatRequestPayload(
            model: configuration.model,
            systemMessage: systemMessage,
            history: history,
            prompt: prompt,
            imageAttachments: imageAttachments,
            temperature: configuration.samplingTemperature,
            reasoningEffort: configuration.reasoningEffort,
            requestableCapabilities: requestableCapabilities,
            language: language
        )
        let body = try encoder.encode(payload)
        guard body.count <= 5 * 1_024 * 1_024 else {
            throw AIProviderServiceError.responseTooLarge
        }

        var request = URLRequest(url: configuration.chatCompletionsURL)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")

        let (data, response) = try await session.data(for: request)
        guard data.count <= 1_024 * 1_024 else {
            throw AIProviderServiceError.responseTooLarge
        }
        guard let http = response as? HTTPURLResponse else {
            throw AIProviderServiceError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = try? JSONDecoder().decode(ErrorResponse.self, from: data)
                .error?.message
            // 自带的兼容网关不一定实现 function calling，挂着 tools 会被
            // 整个请求拒掉。这时退回无工具的一轮，用户至少还能得到回答——
            // 只是模型这次无法主动申请健康数据。
            // 只在「参数不认」这几个码上退让；401/403/429 是鉴权和限流，
            // 重试一次只是白花一次请求。
            if !requestableCapabilities.isEmpty, [400, 404, 422].contains(http.statusCode) {
                return try await performRequest(
                    systemMessage: systemMessage,
                    prompt: prompt,
                    history: history,
                    configuration: configuration,
                    apiKey: apiKey,
                    imageAttachments: imageAttachments,
                    requestableCapabilities: [],
                    language: language
                )
            }
            throw AIProviderServiceError.server(http.statusCode, message)
        }
        return try decodeReply(
            data,
            prompt: prompt,
            requestableCapabilities: requestableCapabilities
        )
    }

    private func chatPreparation(
        localPacket: HealthEvidencePacket,
        authorizedPacket: AuthorizedHealthEvidencePacket?,
        configuration: AIProviderConfiguration,
        language: AppLanguage
    ) throws -> (systemMessage: String, requestableCapabilities: [AIDataCapability]) {
        var systemMessage = L("ai.prompt.base", language: language)
        systemMessage += AgentActionPrompt.systemPromptSection(language: language)
        if let authorizedPacket {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let packetJSON = String(
                decoding: try encoder.encode(authorizedPacket),
                as: UTF8.self
            )
            systemMessage += L("ai.prompt.authorizedData", language: language, packetJSON)
            // 带了数据就别再说「需要你授权」：这一轮该做的是照着手上的
            // JSON 回答，缺哪一项就直说记录里没有。真机上模型对着一个
            // 不在授权范围内的指标反复要授权，用户点了开关也没用——
            // 那不是授权问题，是那项根本没有记录。
            systemMessage += L("ai.prompt.authorizedDataComplete", language: language)
            if authorizedPacket.recentWorkouts != nil {
                systemMessage += L("ai.prompt.recentWorkouts", language: language)
            }
            // 化验值一旦出门就会被当成结论来读，所以边界写死在提示里而不是
            // 交给模型自觉：只准复述 JSON 里有的数，报告的标志位和模型的
            // 解读必须分开说，缺的项直说缺。
            if authorizedPacket.labReports != nil {
                systemMessage += """


                Lab reports are user-confirmed evidence, not diagnoses. Quote only \
                values present in the authorized JSON. Source flags and raw lines stay on device \
                and are absent from the authorized JSON. Never infer or mention a report flag. \
                Never invent a missing value, \
                normal range, trend, diagnosis, medication change, or recheck date. \
                Refer to a finding by rawName and sourcePage. If a PhenoAge panel is \
                incomplete, name the missing biomarker and do not estimate the result.
                """
            }
            // 索引里每一行都是某家实验室的一次实测值，读法和化验报告同一套：
            // 只复述有的，缺的直说没有，参考区间用报告自己的那一份。
            if authorizedPacket.labIndex != nil {
                systemMessage += """


                The lab index lists the latest value per metric from reports the user \
                allowed. Quote only what is there, with its own reference range and the \
                date it was collected. If a metric is absent, say Aster has no record of \
                it — never guess a value, a normal range, or a trend from a single reading.
                """
            }
            // 体能自测最容易被读成「该练什么」，所以边界同样写死：这七个数
            // 是用户自己在家测的，器材和判定标准都不受控，据此开训练处方
            // 比不回答更糟。
            // 带了逐日历史时得说清它是什么：一段按天摊开的序列，缺的那天
            // 就是没测到，不是零。不写这一句，模型会把 null 当成 0 去算平均。
            if authorizedPacket.dailyHistory != nil {
                systemMessage += """


                dailyHistory is one entry per day, oldest first, up to 90 days. A null field \
                means that day has no reading for that metric — it is not zero and must not be \
                counted as one when you average or describe a trend. Days missing from the array \
                were simply never recorded. Quote dates as they appear, and say how many days \
                actually carried a value when you summarise a period.
                """
            }
            if authorizedPacket.functionalAge != nil {
                systemMessage += """


                The functional-age block holds seven self-administered physical tests and the \
                age this app derived from them. Quote only values present in the authorized JSON, \
                and say which day they were measured. Equipment and scoring are uncontrolled, so \
                never rank the user against other people, never treat the derived age as a health \
                score or a diagnosis, and never prescribe a training plan, load, or rep target \
                from it. General movement suggestions are fine only if the user asks for them and \
                you state they are not based on a fitness assessment.
                """
            }
        }
        // 已经拿到本次授权数据时不再挂 tool——那一轮该做的是回答，
        // 不是再要一次。
        let capabilities = configuration.supportsToolCalling && authorizedPacket == nil
            ? localPacket.aiCapabilities(language: language)
            : []
        if let catalog = AIDataCapabilityCatalog.systemPromptSection(
            for: capabilities,
            language: language
        ) {
            systemMessage += catalog
        }
        return (systemMessage, capabilities)
    }

    private func performStreamingRequest(
        systemMessage: String,
        prompt: String,
        history: [AIConversationMessage],
        configuration: AIProviderConfiguration,
        apiKey: String?,
        imageAttachments: [AIImageAttachment],
        requestableCapabilities: [AIDataCapability],
        language: AppLanguage,
        continuation: AsyncThrowingStream<AIProviderStreamEvent, Error>.Continuation
    ) async throws {
        if !imageAttachments.isEmpty, !configuration.supportsImageInput {
            throw AIProviderServiceError.imageInputUnsupported
        }
        let apiKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !configuration.requiresAPIKey || apiKey?.isEmpty == false else {
            throw AIProviderServiceError.missingAPIKey
        }

        let payload = AIChatRequestPayload(
            model: configuration.model,
            systemMessage: systemMessage,
            history: history,
            prompt: prompt,
            imageAttachments: imageAttachments,
            temperature: configuration.samplingTemperature,
            stream: true,
            reasoningEffort: configuration.reasoningEffort,
            requestableCapabilities: requestableCapabilities,
            language: language
        )
        let body = try JSONEncoder().encode(payload)
        guard body.count <= 5 * 1_024 * 1_024 else {
            throw AIProviderServiceError.responseTooLarge
        }

        var request = URLRequest(url: configuration.chatCompletionsURL)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIProviderServiceError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let data = try await collect(bytes)
            let message = try? JSONDecoder().decode(ErrorResponse.self, from: data)
                .error?.message
            if !requestableCapabilities.isEmpty, [400, 404, 422].contains(http.statusCode) {
                return try await performStreamingRequest(
                    systemMessage: systemMessage,
                    prompt: prompt,
                    history: history,
                    configuration: configuration,
                    apiKey: apiKey,
                    imageAttachments: imageAttachments,
                    requestableCapabilities: [],
                    language: language,
                    continuation: continuation
                )
            }
            if [400, 404, 422].contains(http.statusCode) {
                let reply = try await performRequest(
                    systemMessage: systemMessage,
                    prompt: prompt,
                    history: history,
                    configuration: configuration,
                    apiKey: apiKey,
                    imageAttachments: imageAttachments,
                    requestableCapabilities: [],
                    language: language
                )
                switch reply {
                case let .message(content):
                    continuation.yield(.textDelta(content))
                case let .healthDataRequest(request):
                    continuation.yield(.healthDataRequest(request))
                }
                return
            }
            throw AIProviderServiceError.server(http.statusCode, message)
        }

        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        guard contentType.contains("text/event-stream") else {
            let reply = try decodeReply(
                try await collect(bytes),
                prompt: prompt,
                requestableCapabilities: requestableCapabilities
            )
            switch reply {
            case let .message(content):
                continuation.yield(.textDelta(content))
            case let .healthDataRequest(request):
                continuation.yield(.healthDataRequest(request))
            }
            return
        }

        var responseByteCount = 0
        var content = ""
        var toolCalls: [Int: AIChatStreamToolCallAccumulator] = [:]
        var completed = false
        streamLines: for try await line in bytes.lines {
            responseByteCount += line.utf8.count + 1
            guard responseByteCount <= 1_024 * 1_024 else {
                throw AIProviderServiceError.responseTooLarge
            }
            for delta in try AIChatStreamDecoder.decode(line: line) {
                switch delta {
                case let .text(fragment):
                    content += fragment
                    continuation.yield(.textDelta(fragment))
                case let .toolCall(index, _, _):
                    var toolCall = toolCalls[index] ?? AIChatStreamToolCallAccumulator()
                    toolCall.append(delta)
                    toolCalls[index] = toolCall
                case .incomplete:
                    throw AIProviderServiceError.invalidResponse
                case .done:
                    completed = true
                    break streamLines
                }
            }
        }

        try Task.checkCancellation()
        guard completed else {
            throw AIProviderServiceError.invalidResponse
        }
        if !toolCalls.isEmpty {
            guard
                toolCalls.count == 1,
                let toolCall = toolCalls.values.first,
                toolCall.name == "request_health_data"
            else {
                throw AIProviderServiceError.irrelevantHealthDataRequest
            }
            guard let request = AIHealthDataToolRequest.parse(
                arguments: toolCall.arguments,
                availableCapabilities: requestableCapabilities,
                prompt: prompt
            ) else {
                throw AIProviderServiceError.irrelevantHealthDataRequest
            }
            continuation.yield(.healthDataRequest(request))
            return
        }
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIProviderServiceError.invalidResponse
        }
    }

    private func collect(_ bytes: URLSession.AsyncBytes) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1_024 * 1_024 else {
                throw AIProviderServiceError.responseTooLarge
            }
            data.append(byte)
        }
        return data
    }

    private func decodeReply(
        _ data: Data,
        prompt: String,
        requestableCapabilities: [AIDataCapability]
    ) throws -> AIProviderReply {
        let message = try JSONDecoder().decode(ChatResponse.self, from: data)
            .choices.first?.message
        if let toolCall = message?.toolCalls?.first(where: {
            $0.function.name == "request_health_data"
        }) {
            if let request = AIHealthDataToolRequest.parse(
                arguments: toolCall.function.arguments,
                availableCapabilities: requestableCapabilities,
                prompt: prompt
            ) {
                return .healthDataRequest(request)
            }
            throw AIProviderServiceError.irrelevantHealthDataRequest
        }
        guard
            let content = message?.content?
                .trimmingCharacters(in: .whitespacesAndNewlines),
            !content.isEmpty
        else {
            throw AIProviderServiceError.invalidResponse
        }
        return .message(content)
    }
}
