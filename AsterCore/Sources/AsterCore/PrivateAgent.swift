import Foundation

public enum AIProviderKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case local
    case openAI
    case claude
    case gemini
    case deepSeek
    case qwen
    case kimiCoding
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .local: L("ai.provider.local")
        case .openAI: L("ai.provider.openAI")
        case .claude: L("ai.provider.claude")
        case .gemini: L("ai.provider.gemini")
        case .deepSeek: L("ai.provider.deepSeek")
        case .qwen: L("ai.provider.qwen")
        case .kimiCoding: L("ai.provider.kimiCoding")
        case .custom: L("ai.provider.custom")
        }
    }

    public var defaultEndpoint: String? {
        switch self {
        case .local:
            nil
        case .custom:
            nil
        case .openAI:
            "https://api.openai.com/v1/"
        case .claude:
            // Anthropic 官方的 OpenAI 兼容层：同一套 chat/completions + Bearer，
            // 所以整条请求链一行都不用改。官方定位是「便于试用，不是长期生产方案」，
            // 不支持 prompt caching / 结构化输出，strict 参数被忽略。
            // 要吃到这些得改走原生 /v1/messages。
            "https://api.anthropic.com/v1/"
        case .gemini:
            "https://generativelanguage.googleapis.com/v1beta/openai/"
        case .deepSeek:
            "https://api.deepseek.com/v1/"
        case .qwen:
            "https://dashscope.aliyuncs.com/compatible-mode/v1/"
        case .kimiCoding:
            "https://api.kimi.com/coding/v1/"
        }
    }

    public var defaultModel: String? {
        switch self {
        case .local:
            nil
        case .custom:
            nil
        case .openAI:
            "gpt-5.6-terra"
        case .claude:
            "claude-sonnet-5"
        case .gemini:
            "gemini-3.6-flash"
        case .deepSeek:
            "deepseek-chat"
        case .qwen:
            // Flash 而不是 Plus：记一餐饭要的是"看清盘子里有什么、多少份"，
            // 这档就够，而输入价差着一个数量级。
            "qwen3-vl-flash"
        case .kimiCoding:
            "kimi-for-coding"
        }
    }
}

public enum ReleaseFeaturePolicy {
    public static let iCloudSyncEnabled = false
    public static let geminiEnabled = false
}

public extension AIProviderKind {
    static var availableInCurrentRelease: [Self] {
        allCases.filter { provider in
            provider != .gemini || ReleaseFeaturePolicy.geminiEnabled
        }
    }
}

public struct AIProviderConfiguration: Codable, Equatable, Sendable {
    public let kind: AIProviderKind
    public let baseURL: URL
    public let model: String
    public let samplingTemperature: Double

    public init?(
        kind: AIProviderKind,
        endpoint: String,
        model: String
    ) {
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEndpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            kind != .local,
            !cleanModel.isEmpty,
            let url = URL(string: cleanEndpoint),
            let scheme = url.scheme?.lowercased(),
            let host = url.host?.lowercased()
        else {
            return nil
        }
        let isHTTPS = scheme == "https"
        let isLocal = scheme == "http"
            && (["127.0.0.1", "localhost", "::1"].contains(host)
                || Self.isPrivateIPv4(host))
        guard isHTTPS || isLocal else {
            return nil
        }
        self.kind = kind
        baseURL = url
        self.model = cleanModel
        samplingTemperature = kind == .kimiCoding ? 1 : 0.2
    }

    public static var local: AIProviderConfiguration {
        AIProviderConfiguration(
            uncheckedKind: .local,
            baseURL: URL(string: "https://local.invalid/")!,
            model: "pulse-local"
        )
    }

    private init(
        uncheckedKind: AIProviderKind,
        baseURL: URL,
        model: String
    ) {
        kind = uncheckedKind
        self.baseURL = baseURL
        self.model = model
        samplingTemperature = uncheckedKind == .kimiCoding ? 1 : 0.2
    }

    public var chatCompletionsURL: URL {
        baseURL.appending(path: "chat/completions")
    }

    /// 逐次授权那套流程要成立，模型必须先能「开口要数据」——也就是
    /// OpenAI 风格的 function calling。这原来只对 Gemini 打开，于是配了
    /// DeepSeek 的用户永远等不到那张授权卡：模型根本没被告知可以请求。
    /// 除本地模式外一律打开；自定义网关万一不支持，请求层会自动去掉
    /// tools 重发一次。
    public var supportsToolCalling: Bool {
        kind != .local
    }

    private static func isPrivateIPv4(_ host: String) -> Bool {
        let octets = host.split(separator: ".").compactMap { UInt8($0) }
        guard octets.count == 4 else { return false }
        return octets[0] == 10
            || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168)
    }

    private var isSelfHosted: Bool {
        kind == .custom && baseURL.scheme?.lowercased() == "http"
    }

    public var requiresAPIKey: Bool { !isSelfHosted }

    public var reasoningEffort: String? { nil }

    public var supportsImageInput: Bool {
        switch kind {
        case .local, .deepSeek:
            return false
        case .custom:
            return true
        case .gemini, .kimiCoding, .openAI, .claude:
            return true
        case .qwen:
            let normalizedModel = model.lowercased()
            return normalizedModel.contains("-vl-")
                || normalizedModel.contains("qwen-vl")
                || normalizedModel.contains("omni")
                || normalizedModel.contains("ocr")
        }
    }
}

public struct AIImageAttachment: Equatable, Sendable {
    public static let maximumByteCount = 3 * 1_024 * 1_024
    /// 请求体整体上限 5MB（见 AIProviderService），单图上限 3MB。
    /// 四张压过的餐食照片仍然稳稳在里面，再多就是在赌网关的脸色。
    public static let maximumCount = 4

    public let jpegData: Data

    public init?(jpegData: Data) {
        guard !jpegData.isEmpty, jpegData.count <= Self.maximumByteCount else {
            return nil
        }
        self.jpegData = jpegData
    }

    public var dataURL: String {
        "data:image/jpeg;base64,\(jpegData.base64EncodedString())"
    }
}

public struct AIChatRequestPayload: Encodable, Sendable {
    private struct Message: Encodable, Sendable {
        let role: String
        let content: Content
    }

    private enum Content: Encodable, Sendable {
        struct Part: Encodable, Sendable {
            struct ImageURL: Encodable, Sendable {
                let url: String
            }

            let type: String
            let text: String?
            let imageURL: ImageURL?

            enum CodingKeys: String, CodingKey {
                case type
                case text
                case imageURL = "image_url"
            }

            static func text(_ value: String) -> Part {
                Part(type: "text", text: value, imageURL: nil)
            }

            static func image(_ attachment: AIImageAttachment) -> Part {
                Part(
                    type: "image_url",
                    text: nil,
                    imageURL: ImageURL(url: attachment.dataURL)
                )
            }
        }

        case text(String)
        case parts([Part])

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case let .text(value):
                try container.encode(value)
            case let .parts(parts):
                try container.encode(parts)
            }
        }
    }

    private struct Tool: Encodable, Sendable {
        struct Function: Encodable, Sendable {
            struct Parameters: Encodable, Sendable {
                struct Property: Encodable, Sendable {
                    struct Items: Encodable, Sendable {
                        let type = "string"
                        let allowedValues: [String]

                        enum CodingKeys: String, CodingKey {
                            case type
                            case allowedValues = "enum"
                        }
                    }

                    let type: String
                    let description: String
                    let items: Items?
                }

                let type = "object"
                let properties: [String: Property]
                let required = ["capability_ids", "reason"]
                let additionalProperties = false

                enum CodingKeys: String, CodingKey {
                    case type
                    case properties
                    case required
                    case additionalProperties = "additionalProperties"
                }
            }

            let name = "request_health_data"
            let description: String
            let parameters: Parameters
        }

        let type = "function"
        let function: Function
    }

    private let model: String
    private let messages: [Message]
    private let temperature: Double
    private let stream: Bool
    private let reasoningEffort: String?
    private let tools: [Tool]?
    private let toolChoice: String?

    private enum CodingKeys: String, CodingKey {
        case model
        case messages
        case temperature
        case stream
        case reasoningEffort = "reasoning_effort"
        case tools
        case toolChoice = "tool_choice"
    }

    public init(
        model: String,
        systemMessage: String,
        history: [AIConversationMessage],
        prompt: String,
        imageAttachments: [AIImageAttachment],
        temperature: Double,
        stream: Bool = false,
        reasoningEffort: String? = nil,
        requestableCapabilities: [AIDataCapability] = [],
        language: AppLanguage = LocalizationStore.shared.current
    ) {
        let historyMessages = history.suffix(AIConversationContext.maximumMessageCount).map {
            Message(
                role: $0.role.rawValue,
                content: .text(String($0.content.prefix(2_000)))
            )
        }
        let currentContent: Content
        if imageAttachments.isEmpty {
            currentContent = .text(String(prompt.prefix(2_000)))
        } else {
            // 一顿饭常常是几个盘子分开拍的。多张图放进同一条 user 消息，
            // 模型才会当成"同一餐"合并估算，而不是分几轮各算各的。
            currentContent = .parts(
                imageAttachments.prefix(AIImageAttachment.maximumCount).map { .image($0) }
                    + [.text(String(prompt.prefix(2_000)))]
            )
        }
        self.model = model
        messages = [
            Message(role: "system", content: .text(systemMessage)),
        ] + historyMessages + [
            Message(role: "user", content: currentContent),
        ]
        self.temperature = temperature
        self.stream = stream
        self.reasoningEffort = reasoningEffort
        if requestableCapabilities.isEmpty {
            tools = nil
            toolChoice = nil
        } else {
            let capabilityDescription = requestableCapabilities
                .map { "\($0.id.stableID)=\($0.title)" }
                .joined(separator: L("ai.prompt.listSeparator", language: language))
            let allowedValues = requestableCapabilities.map(\.id.stableID)
            tools = [
                Tool(
                    function: Tool.Function(
                        description: L(
                            "ai.prompt.toolDescription",
                            language: language,
                            capabilityDescription
                        ),
                        parameters: Tool.Function.Parameters(
                            properties: [
                                "capability_ids": Tool.Function.Parameters.Property(
                                    type: "array",
                                    description: L("ai.prompt.toolCapabilityIDs", language: language),
                                    items: Tool.Function.Parameters.Property.Items(
                                        allowedValues: allowedValues
                                    )
                                ),
                                "reason": Tool.Function.Parameters.Property(
                                    type: "string",
                                    description: L("ai.prompt.toolReason", language: language),
                                    items: nil
                                ),
                            ]
                        )
                    )
                ),
            ]
            toolChoice = "auto"
        }
    }
}

public enum AIChatStreamDelta: Equatable, Sendable {
    case text(String)
    case toolCall(index: Int, nameFragment: String, argumentsFragment: String)
    case incomplete(String)
    case done
}

public struct AIChatStreamToolCallAccumulator: Equatable, Sendable {
    public private(set) var name = ""
    public private(set) var arguments = ""

    public init() {}

    public mutating func append(_ delta: AIChatStreamDelta) {
        guard case let .toolCall(_, nameFragment, argumentsFragment) = delta else { return }
        name += nameFragment
        arguments += argumentsFragment
    }
}

public enum AIChatStreamDecoder {
    private struct Envelope: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                struct ToolCall: Decodable {
                    struct Function: Decodable {
                        let name: String?
                        let arguments: String?
                    }

                    let index: Int
                    let function: Function?
                }

                let content: String?
                let toolCalls: [ToolCall]?

                enum CodingKeys: String, CodingKey {
                    case content
                    case toolCalls = "tool_calls"
                }
            }

            let delta: Delta
            let finishReason: String?

            enum CodingKeys: String, CodingKey {
                case delta
                case finishReason = "finish_reason"
            }
        }

        let choices: [Choice]
    }

    public static func decode(line: String) throws -> [AIChatStreamDelta] {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix(":") else { return [] }
        guard trimmed.hasPrefix("data:") else { return [] }
        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard payload != "[DONE]" else { return [.done] }
        guard let data = payload.data(using: .utf8) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: [], debugDescription: "Invalid SSE UTF-8 payload")
            )
        }
        let choice = try JSONDecoder().decode(Envelope.self, from: data)
            .choices.first
        guard let choice else { return [] }
        let delta = choice.delta
        var events: [AIChatStreamDelta] = []
        if let content = delta.content, !content.isEmpty {
            events.append(.text(content))
        }
        events.append(contentsOf: (delta.toolCalls ?? []).compactMap { call in
            guard let function = call.function else { return nil }
            let name = function.name ?? ""
            let arguments = function.arguments ?? ""
            guard !name.isEmpty || !arguments.isEmpty else { return nil }
            return .toolCall(
                index: call.index,
                nameFragment: name,
                argumentsFragment: arguments
            )
        })
        if let finishReason = choice.finishReason {
            events.append(
                ["stop", "tool_calls"].contains(finishReason)
                    ? .done
                    : .incomplete(finishReason)
            )
        }
        return events
    }
}

public enum AIMessageRole: String, Codable, Equatable, Sendable {
    case user
    case assistant
    case system
}

/// 消息的归属方。
///
/// 存身份而不是存那句译文：`providerLabel` 是构造时语言拼好的字符串，
/// 随对话落盘，切语言后英文界面里会留着「本地隐私模式」。
public enum AIMessageAttribution: Codable, Equatable, Sendable {
    /// 模型提供方，展示名跟着当前语言走（品牌名如 DeepSeek 本身不翻译）。
    case provider(AIProviderKind)
    /// 本机动作（授权、回执），值是文案 key。
    case localized(String)

    public var label: String {
        switch self {
        case let .provider(kind): kind.title
        case let .localized(key): L(key)
        }
    }
}

public struct AIConversationMessage: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let role: AIMessageRole
    public let content: String
    public let timestamp: Date
    /// 构造时那一刻的展示名。只作旧存档的回落值；展示一律走
    /// `displayProviderLabel`。
    public let providerLabel: String?
    /// `nil` 只出现在旧版本写盘的对话里。
    public let attribution: AIMessageAttribution?

    public init(
        id: UUID = UUID(),
        role: AIMessageRole,
        content: String,
        timestamp: Date = Date(),
        providerLabel: String? = nil,
        attribution: AIMessageAttribution? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        self.timestamp = timestamp
        self.providerLabel = providerLabel
        self.attribution = attribution
    }

    public var displayProviderLabel: String? {
        attribution?.label ?? providerLabel
    }
}

/// Selects the short-lived transcript sent with one Coach request.
///
/// The app persists the visible transcript before most requests. A health-data
/// authorization retries the original prompt without adding another user
/// bubble, so that retry must also remove the already-persisted prompt and the
/// local permission receipt that follows it. The request payload appends the
/// current prompt separately, ensuring it is sent exactly once.
public enum AIConversationContext {
    public static let maximumMessageCount = 10

    public static func priorMessages(
        from messages: [AIConversationMessage],
        currentPrompt: String,
        currentPromptWasPersisted: Bool
    ) -> [AIConversationMessage] {
        guard currentPromptWasPersisted else {
            return Array(messages.suffix(maximumMessageCount))
        }

        let cleanPrompt = currentPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentTurnIndex = messages.lastIndex { message in
            guard message.role == .user else { return false }
            return message.content == cleanPrompt
                || message.content.hasPrefix("\(cleanPrompt)\n")
        } ?? messages.lastIndex { $0.role == .user }

        guard let currentTurnIndex else { return [] }
        return Array(messages[..<currentTurnIndex].suffix(maximumMessageCount))
    }
}

public struct AgentHealthMetricEvidence: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let category: String
    public let status: GoogleHealthMetricStatus
    public let displayValue: String?
    public let numericValue: Double?
    public let unit: String?
    public let period: String
    public let source: String?
    public let observedAt: Date?

    public init(metric: GoogleHealthMetricSummary) {
        id = metric.id
        // 发给模型的是当前语言的名字，不是存下来的那份。模型会照着输入的语言
        // 作答，喂中文字段名就别指望它回英文。`id` 同时也在包里，模型要对齐
        // 具体指标仍然有个不随语言变的锚点。
        title = metric.displayTitle
        category = metric.categoryTitle
        status = metric.status
        displayValue = metric.isAvailable ? metric.formattedValue : nil
        numericValue = metric.isAvailable ? metric.numericValue : nil
        unit = metric.isAvailable ? metric.unit : nil
        period = metric.periodTitle
        source = metric.isAvailable ? metric.source : nil
        observedAt = metric.isAvailable ? metric.observedAt : nil
    }
}

/// 一条运动记录的最小摘要，只给模型判断「最近做过哪几种运动」用。
/// 不带路线、心率样本、配速、时长——那些数据回答不了这个问题，
/// 却是这个 App 里最容易泄露隐私的字段。`daysAgo` 而不是绝对日期，
/// 是因为模型不需要知道具体哪天，只需要知道多近。
public struct WorkoutHistoryEntry: Codable, Equatable, Sendable {
    public let activity: WorkoutActivityKind
    public let daysAgo: Int

    public init(activity: WorkoutActivityKind, daysAgo: Int) {
        self.activity = activity
        self.daysAgo = daysAgo
    }
}

/// 一条证据值的出处：来源、观测时间、HRV 口径、算法版本。模型和用户靠它
/// 核对「这个数是谁、什么时候、按什么口径给出的」，而不是只看到裸数字。
public struct HealthEvidenceProvenance: Codable, Equatable, Sendable {
    public let capabilityID: String
    public let source: String
    public let observedAt: Date?
    public let hrvMethod: HRVMeasurementMethod?
    public let algorithmVersion: String?

    public init(
        capabilityID: String,
        source: String,
        observedAt: Date? = nil,
        hrvMethod: HRVMeasurementMethod? = nil,
        algorithmVersion: String? = nil
    ) {
        self.capabilityID = capabilityID
        self.source = source
        self.observedAt = observedAt
        self.hrvMethod = hrvMethod
        self.algorithmVersion = algorithmVersion
    }
}

public struct HealthEvidencePacket: Codable, Equatable, Sendable {
    /// Derived health comparisons use the recent two-week window. Workout
    /// history has its own projection window below.
    public static let evidenceWindowDays = 14
    /// 生成锻炼方案时用来判断「最近都做过什么」的窗口。超过这个窗口的
    /// 运动记录对「接下来试点新的」这个问题没有参考价值。
    private static let recentWorkoutWindowDays = 30
    private static let recentWorkoutLimit = 10

    /// 恢复参考当前算法的版本号，写进 provenance。算法一改就得跟着改，
    /// 否则没法解释「同样的数据为什么分数不一样」——所以它派生自
    /// `RecoveryAlgorithm`，不再自己写一份。
    public static let recoveryAlgorithmVersion = RecoveryAlgorithm.label

    public let schemaVersion: Int
    public let generatedAt: Date
    public let evidenceWindowDays: Int
    /// 今日恢复参考（Aster 派生指标，非健康总分）。没攒够真实数据时是
    /// nil，不拿占位分数糊给模型。
    public let recoveryScore: Int?
    public let sleepMinutes: Int?
    public let hrvMilliseconds: Int?
    public let hrvMethod: HRVMeasurementMethod?
    public let restingHeartRate: Int?
    public let steps: Int?
    public let mealCount: Int
    public let caloriesLogged: Int
    public let latestWeightKilograms: Double?
    public let dataOrigin: HealthDataOrigin
    public let googleHealthCoverage: GoogleHealthCoverage?
    public let googleHealthMetrics: [AgentHealthMetricEvidence]
    public let recentWorkouts: [WorkoutHistoryEntry]
    public let provenance: [HealthEvidenceProvenance]
    /// 设备本地的候选池：只有用户在报告详情页打开过"允许在授权卡中选择"
    /// 的报告才进来。进了池子也不等于会发出去——发送仍要逐份勾选。
    public let labReports: [LabReport]
    /// 最近一次完整的七项体能自测。没测满七项时为 nil——半套面板算不出
    /// 功能年龄，也没什么可发给模型的。
    public let functionalAge: FunctionalAgeMeasurement?
    /// 允许参与选择的那些报告里，每个化验指标的最近一次值。
    public let labIndex: [LabIndexEntry]

    public static func make(
        from state: AsterState,
        at date: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> HealthEvidencePacket {
        let typedSleepMinutes = state.healthDetails.sleep.isPartial ? 0 : state.healthDetails.sleep.asleepMinutes
        // 数值一律取 typed 历史记录，不再从本地化后的 UI 字符串反解析——
        // 换语言、换数字格式都不该影响发给模型的数。
        // 找「最近一条有 HRV 信息的日子」，不是「最近一条有单值的日子」。
        // 多源日的兼容投影是 nil，按后者找会跳过今天、把昨天的读数当成
        // 今天的证据发给模型——而模型不会怀疑手里那个数是不是昨天的。
        // 那一天真的给不出单一真值时，`hrvMilliseconds` 如实为 nil：
        // 缺失就是缺失，不拿陈的顶上。
        let latestHRVRecord = state.healthHistory.last {
            !$0.hrvObservations.isEmpty || $0.hrvMilliseconds != nil
        }
        let latestRHRRecord = state.healthHistory.last { $0.restingHeartRate != nil }
        let latestStepsRecord = state.healthHistory.last { $0.steps != nil }
        let recentWorkouts = state.workouts
            .sorted { $0.startedAt > $1.startedAt }
            .compactMap { workout -> WorkoutHistoryEntry? in
                let days = calendar.dateComponents(
                    [.day],
                    from: calendar.startOfDay(for: workout.startedAt),
                    to: calendar.startOfDay(for: date)
                ).day ?? 0
                guard (0...recentWorkoutWindowDays).contains(days) else { return nil }
                return WorkoutHistoryEntry(activity: workout.activity, daysAgo: days)
            }
            .prefix(recentWorkoutLimit)

        let recoveryScore = state.hasRecoveryScore ? state.recovery.score : nil
        func sourceLabel(_ record: DailyHealthRecord) -> String {
            record.sources.isEmpty
                ? state.healthDetails.origin.rawValue
                : record.sources.joined(separator: ", ")
        }

        var provenance: [HealthEvidenceProvenance] = []
        if recoveryScore != nil {
            provenance.append(
                HealthEvidenceProvenance(
                    capabilityID: AIDataCapabilityID.recoveryScore.stableID,
                    source: "Aster derived metric",
                    observedAt: state.healthHistory.last?.date,
                    algorithmVersion: recoveryAlgorithmVersion
                )
            )
        }
        if let record = latestHRVRecord {
            provenance.append(
                HealthEvidenceProvenance(
                    capabilityID: AIDataCapabilityID.hrv.stableID,
                    source: sourceLabel(record),
                    observedAt: record.date,
                    hrvMethod: record.hrvMethod
                )
            )
        }
        if let record = latestRHRRecord {
            provenance.append(
                HealthEvidenceProvenance(
                    capabilityID: AIDataCapabilityID.restingHeartRate.stableID,
                    source: sourceLabel(record),
                    observedAt: record.date
                )
            )
        }
        if let record = latestStepsRecord {
            provenance.append(
                HealthEvidenceProvenance(
                    capabilityID: AIDataCapabilityID.steps.stableID,
                    source: sourceLabel(record),
                    observedAt: record.date
                )
            )
        }

        let latestFunctionalAge = state.functionalAgeHistory.last
        if let measurement = latestFunctionalAge {
            provenance.append(
                HealthEvidenceProvenance(
                    capabilityID: AIDataCapabilityID.functionalAge.stableID,
                    source: "Aster self-administered tests",
                    observedAt: measurement.date,
                    algorithmVersion: FunctionalAgeCalculator.methodVersion
                )
            )
        }

        return HealthEvidencePacket(
            schemaVersion: 5,
            generatedAt: date,
            evidenceWindowDays: Self.evidenceWindowDays,
            recoveryScore: recoveryScore,
            sleepMinutes: typedSleepMinutes > 0 ? typedSleepMinutes : nil,
            hrvMilliseconds: latestHRVRecord?.hrvMilliseconds,
            hrvMethod: latestHRVRecord?.hrvMethod,
            restingHeartRate: latestRHRRecord?.restingHeartRate,
            steps: latestStepsRecord?.steps,
            mealCount: state.mealRecords.count,
            caloriesLogged: state.mealRecords.map(\.calories).reduce(0, +),
            latestWeightKilograms: state.bodyMeasurements.last?.weightKilograms,
            dataOrigin: state.healthDetails.origin,
            googleHealthCoverage: state.googleHealthCoverage.catalogTotal > 0
                ? state.googleHealthCoverage
                : nil,
            googleHealthMetrics: state.googleHealthMetrics.map(
                AgentHealthMetricEvidence.init
            ),
            recentWorkouts: Array(recentWorkouts),
            provenance: provenance,
            labReports: state.labReports.filter(\.isAvailableForAISelection),
            functionalAge: latestFunctionalAge,
            labIndex: LabResultIndex.make(
                from: state.labReports.filter(\.isAvailableForAISelection)
            )
        )
    }

    public var sharedFieldNames: [String] {
        sharedFieldNames(language: LocalizationStore.shared.current)
    }

    public func sharedFieldNames(language: AppLanguage) -> [String] {
        var fields = [
            L("ai.field.mealCount", language: language),
            L("ai.field.calories", language: language),
            L("ai.field.dataOrigin", language: language),
        ]
        if recoveryScore != nil {
            fields.insert(L("ai.field.recoveryScore", language: language), at: 0)
        }
        if sleepMinutes != nil { fields.append(L("ai.field.sleep", language: language)) }
        if hrvMilliseconds != nil, hrvMethod != nil {
            fields.append(L("ai.field.hrv", language: language))
        }
        if restingHeartRate != nil { fields.append(L("ai.field.restingHeartRate", language: language)) }
        if steps != nil { fields.append(L("ai.field.steps", language: language)) }
        if latestWeightKilograms != nil { fields.append(L("ai.field.weight", language: language)) }
        if let googleHealthCoverage {
            fields.append(
                L(
                    "ai.field.googleCoverage",
                    language: language,
                    googleHealthCoverage.modelMapped,
                    googleHealthCoverage.availableTypes
                )
            )
        }
        return fields
    }

}

/// A capability identifier is the smallest unit of health data that a user can
/// grant to a cloud model for one request. Associated Google metric IDs keep the
/// authorization layer extensible without allowing the model to query data.
public enum AIDataCapabilityID: Hashable, Sendable {
    case recoveryScore
    case sleep
    case hrv
    case restingHeartRate
    case steps
    case meals
    case weight
    case recentWorkouts
    /// 最近一次完整的七项体能自测。整套一起授权而不是逐项：单看握力
    /// 说明不了什么，功能年龄的意思全在七项一起看。
    case functionalAge
    /// 化验指标索引：所有「允许参与选择」的报告里，每个指标的最近一次值。
    ///
    /// 和逐份报告分开是因为问法不同：报告是按「一次抽血」组织的，用户却是
    /// 按指标问的（「我的尿酸」）。没有这一项时，回答一个指标要把每份报告
    /// 都授权一遍。
    case labIndex
    case googleHealthMetric(String)
    /// 一份化验报告是一个授权单位。逐份授权而不是"所有报告"一把梭，
    /// 是因为报告里每一行都是可识别的临床事实。
    case labReport(UUID)

    public var stableID: String {
        switch self {
        case .recoveryScore: "health.recovery-score"
        case .sleep: "health.sleep"
        case .hrv: "health.hrv"
        case .restingHeartRate: "health.resting-heart-rate"
        case .steps: "health.steps"
        case .meals: "health.meals"
        case .weight: "health.weight"
        case .recentWorkouts: "health.recent-workouts"
        case .functionalAge: "health.functional-age"
        case .labIndex: "health.lab-index"
        case let .googleHealthMetric(id): "google-health.\(id)"
        case let .labReport(id): "health.lab-report.\(id.uuidString.lowercased())"
        }
    }

    public init?(stableID: String) {
        switch stableID {
        case "health.recovery-score": self = .recoveryScore
        case "health.sleep": self = .sleep
        case "health.hrv": self = .hrv
        case "health.resting-heart-rate": self = .restingHeartRate
        case "health.steps": self = .steps
        case "health.meals": self = .meals
        case "health.weight": self = .weight
        case "health.recent-workouts": self = .recentWorkouts
        case "health.functional-age": self = .functionalAge
        case "health.lab-index": self = .labIndex
        default:
            let labPrefix = "health.lab-report."
            if stableID.hasPrefix(labPrefix),
               let id = UUID(uuidString: String(stableID.dropFirst(labPrefix.count))) {
                self = .labReport(id)
                return
            }
            let prefix = "google-health."
            guard stableID.hasPrefix(prefix), stableID.count > prefix.count else {
                return nil
            }
            self = .googleHealthMetric(String(stableID.dropFirst(prefix.count)))
        }
    }
}

public struct AIDataCapability: Identifiable, Equatable, Sendable {
    public let id: AIDataCapabilityID
    public let title: String
    public let valuePreview: String
    public let source: String

    public init(
        id: AIDataCapabilityID,
        title: String,
        valuePreview: String,
        source: String
    ) {
        self.id = id
        self.title = title
        self.valuePreview = valuePreview
        self.source = source
    }
}

public enum AIDataCapabilityCatalog {
    /// 只把「有哪些数据类型」写进系统提示，数值一律不写。
    ///
    /// 光挂一个 tool 不足以让所有模型意识到自己能要数据——很多模型会
    /// 直接回一句「我看不到你的健康数据」就结束。把目录摆到系统提示里，
    /// 模型才知道该问什么、也才不会顺口编一个睡眠时长出来。
    public static func systemPromptSection(
        for capabilities: [AIDataCapability],
        language: AppLanguage = LocalizationStore.shared.current
    ) -> String? {
        guard !capabilities.isEmpty else { return nil }
        let titles = capabilities.map(\.title)
            .joined(separator: L("ai.prompt.listSeparator", language: language))
        return L("ai.prompt.capabilitySection", language: language, titles)
    }
}

public struct AIHealthDataToolRequest: Equatable, Sendable {
    private struct Envelope: Decodable {
        let capabilityIDs: [String]
        let reason: String

        enum CodingKeys: String, CodingKey {
            case capabilityIDs = "capability_ids"
            case reason
        }
    }

    public let requestedCapabilities: Set<AIDataCapabilityID>
    public let reason: String

    public static func parse(
        arguments: String,
        availableCapabilities: [AIDataCapability],
        prompt: String? = nil
    ) -> AIHealthDataToolRequest? {
        guard
            let data = arguments.data(using: .utf8),
            let envelope = try? JSONDecoder().decode(Envelope.self, from: data)
        else {
            return nil
        }
        let available = Set(availableCapabilities.map(\.id))
        let requested = Set(
            envelope.capabilityIDs
                .compactMap(AIDataCapabilityID.init(stableID:))
                .filter(available.contains)
        )
        if let prompt, requested.contains(.recentWorkouts), prompt.isSleepQuestion {
            return nil
        }
        let reason = envelope.reason
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !requested.isEmpty, !reason.isEmpty else { return nil }
        return AIHealthDataToolRequest(
            requestedCapabilities: requested,
            reason: String(reason.prefix(240))
        )
    }
}

private extension String {
    var isSleepQuestion: Bool {
        let normalized = lowercased()
        return [
            "睡眠", "睡觉", "入睡", "醒来", "睡得", "昨晚睡", "sleep", "slept", "bedtime", "woke"
        ].contains { normalized.contains($0) }
    }
}

public struct PendingAIHealthDataRequest: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let recipient: AIProviderKind
    public let originalPrompt: String
    public let requestedCapabilities: Set<AIDataCapabilityID>
    public let reason: String
    public let requestedAt: Date

    public init(
        id: UUID = UUID(),
        recipient: AIProviderKind,
        originalPrompt: String,
        requestedCapabilities: Set<AIDataCapabilityID>,
        reason: String,
        requestedAt: Date = Date()
    ) {
        self.id = id
        self.recipient = recipient
        self.originalPrompt = originalPrompt
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.requestedCapabilities = requestedCapabilities
        self.reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        self.requestedAt = requestedAt
    }
}

private extension HealthDataOrigin {
    var aiSourceLabel: String {
        aiSourceLabel(language: LocalizationStore.shared.current)
    }

    func aiSourceLabel(language: AppLanguage) -> String {
        switch self {
        case .live: L("ai.source.live", language: language)
        case .local: L("ai.source.local", language: language)
        case .demo: L("ai.source.demo", language: language)
        case .unavailable: L("ai.source.unavailable", language: language)
        }
    }
}

public extension HealthEvidencePacket {
    var availableAICapabilities: [AIDataCapability] {
        aiCapabilities(language: LocalizationStore.shared.current)
    }

    func aiCapabilities(language: AppLanguage) -> [AIDataCapability] {
        var capabilities: [AIDataCapability] = []
        // 恢复参考没攒出真实分数时不上目录——一个不存在的数没有「可授权」
        // 一说，摆出来只会让模型拿到 nil 还照样谈论恢复。
        if let recoveryScore, dataOrigin != .unavailable {
            capabilities.append(
                AIDataCapability(
                    id: .recoveryScore,
                    title: L("ai.capability.recoveryScore", language: language),
                    valuePreview: "\(recoveryScore)",
                    source: dataOrigin.aiSourceLabel(language: language)
                )
            )
        }
        if let sleepMinutes {
            capabilities.append(
                AIDataCapability(
                    id: .sleep,
                    title: L("ai.capability.sleep", language: language),
                    valuePreview: L(
                        "ai.capability.sleepValue",
                        language: language,
                        "\(sleepMinutes / 60)",
                        "\(sleepMinutes % 60)"
                    ),
                    source: dataOrigin.aiSourceLabel(language: language)
                )
            )
        }
        if let hrvMilliseconds, let hrvMethod {
            capabilities.append(
                AIDataCapability(
                    id: .hrv,
                    title: L("ai.capability.hrv", language: language),
                    valuePreview: "\(hrvMilliseconds) ms · \(hrvMethod.rawValue.uppercased())",
                    source: dataOrigin.aiSourceLabel(language: language)
                )
            )
        }
        if let restingHeartRate {
            capabilities.append(
                AIDataCapability(
                    id: .restingHeartRate,
                    title: L("ai.capability.restingHeartRate", language: language),
                    valuePreview: L(
                        "ai.capability.restingHeartRateValue",
                        language: language,
                        "\(restingHeartRate)"
                    ),
                    source: dataOrigin.aiSourceLabel(language: language)
                )
            )
        }
        if let steps {
            capabilities.append(
                AIDataCapability(
                    id: .steps,
                    title: L("ai.capability.steps", language: language),
                    valuePreview: L("ai.capability.stepsValue", language: language, "\(steps)"),
                    source: dataOrigin.aiSourceLabel(language: language)
                )
            )
        }
        if mealCount > 0 {
            capabilities.append(
                AIDataCapability(
                    id: .meals,
                    title: L("ai.capability.meals", language: language),
                    valuePreview: L(
                        "ai.capability.mealsValue",
                        language: language,
                        "\(mealCount)",
                        "\(caloriesLogged)"
                    ),
                    source: L("ai.source.local", language: language)
                )
            )
        }
        if let latestWeightKilograms {
            capabilities.append(
                AIDataCapability(
                    id: .weight,
                    title: L("ai.capability.weight", language: language),
                    valuePreview: "\(latestWeightKilograms.formatted(.number.precision(.fractionLength(1)))) kg",
                    source: dataOrigin.aiSourceLabel(language: language)
                )
            )
        }
        if !recentWorkouts.isEmpty {
            // 授权卡上的预览只给种类和次数，不给日期——具体第几天做的
            // 对「同不同意分享」这个判断没有帮助，只会让卡片更难读。
            let counts = Dictionary(grouping: recentWorkouts, by: \.activity)
                .map {
                    L(
                        "ai.capability.workoutCount",
                        language: language,
                        $0.key.displayName(language: language),
                        "\($0.value.count)"
                    )
                }
                .sorted()
            capabilities.append(
                AIDataCapability(
                    id: .recentWorkouts,
                    title: L("ai.capability.recentWorkouts", language: language),
                    valuePreview: counts.joined(separator: " · "),
                    source: L("ai.source.local", language: language)
                )
            )
        }
        if !labIndex.isEmpty {
            // 授权前只说有多少项，不说是哪几项——「他做过尿酸」本身就是
            // 一条临床线索。
            capabilities.append(
                AIDataCapability(
                    id: .labIndex,
                    title: L("ai.capability.labIndex", language: language, "\(labIndex.count)"),
                    valuePreview: L("ai.capability.available", language: language),
                    source: L("ai.capability.localEncrypted", language: language)
                )
            )
        }
        if functionalAge != nil {
            // 授权前只说「有一次体能自测」。七个数值和算出来的年龄都不进
            // 目录——勾选之前，模型连这个人做了几个俯卧撑都不该知道。
            capabilities.append(
                AIDataCapability(
                    id: .functionalAge,
                    title: L("ai.capability.functionalAge", language: language),
                    valuePreview: L("ai.capability.available", language: language),
                    source: L("ai.capability.localEncrypted", language: language)
                )
            )
        }
        let dynamicMetrics = googleHealthMetrics
            .filter { $0.status == .available && $0.displayValue != nil }
            .map {
                AIDataCapability(
                    id: .googleHealthMetric($0.id),
                    title: $0.title,
                    valuePreview: $0.displayValue ?? L("ai.capability.available", language: language),
                    source: $0.source ?? "Google Health"
                )
            }
        capabilities.append(contentsOf: dynamicMetrics)
        // 授权前只暴露"有这么一份报告"。日期、机构、指标名、数值、单位、
        // 标志位、页码、哈希一律不进目录——勾选之前，模型连报告存在于
        // 哪一天都不该知道。
        capabilities.append(
            contentsOf: labReports.map { report in
                AIDataCapability(
                    id: .labReport(report.id),
                    title: L("ai.capability.labReport", language: language),
                    valuePreview: L("ai.capability.available", language: language),
                    source: L("ai.capability.localEncrypted", language: language)
                )
            }
        )
        return capabilities
    }
}

/// 出门的报告投影。刻意不带文件哈希和"是否可选"开关——那两样是设备上的
/// 内务，模型不需要，也不该用来反查原件。
public struct AuthorizedLabResult: Codable, Equatable, Sendable {
    public let rawName: String
    public let value: String
    public let numericValue: Double?
    public let unit: String?
    public let referenceRange: String?
    public let sourcePage: Int?

    public init(_ result: LabResult) {
        rawName = result.rawName
        value = result.value
        numericValue = result.numericValue
        unit = result.unit
        referenceRange = result.referenceRange
        sourcePage = result.sourcePage
    }
}

public struct AuthorizedLabReport: Codable, Equatable, Sendable {
    public let id: UUID
    public let collectedAt: Date
    public let facility: String?
    public let results: [AuthorizedLabResult]

    public init(_ report: LabReport) {
        id = report.id
        collectedAt = report.collectedAt
        facility = report.facility
        results = report.results.filter(\.wasConfirmedByUser).map(AuthorizedLabResult.init)
    }
}

/// The only health payload accepted by a cloud provider. Optional properties
/// are omitted from JSON, so unselected data cannot leak as placeholder values.
public struct AuthorizedHealthEvidencePacket: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let generatedAt: Date
    public let evidenceWindowDays: Int
    public let recoveryScore: Int?
    public let sleepMinutes: Int?
    public let hrvMilliseconds: Int?
    public let hrvMethod: HRVMeasurementMethod?
    public let restingHeartRate: Int?
    public let steps: Int?
    public let mealCount: Int?
    public let caloriesLogged: Int?
    public let latestWeightKilograms: Double?
    public let googleHealthMetrics: [AgentHealthMetricEvidence]?
    public let recentWorkouts: [WorkoutHistoryEntry]?
    /// 只带被勾选字段的出处。未授权字段的 provenance 一并裁掉——
    /// 出处本身（来源、时间）也是那个字段的数据。
    public let provenance: [HealthEvidenceProvenance]?
    public let labReports: [AuthorizedLabReport]?
    public let functionalAge: AuthorizedFunctionalAge?
    /// 化验指标索引。勾了 `.labIndex` 才出门。
    public let labIndex: [LabIndexEntry]?
    /// 逐日历史。只有开了「默认全给」时才有；平时是 nil，模型只看得到今天。
    public let dailyHistory: [AuthorizedDailyHistoryEntry]?

    /// 逐日历史最多带多少天。三个月够回答「这半年」「上个月」这类问题，
    /// 又不至于让一次请求变成几百 KB。
    public static let historyWindowDays = 90

    public init(
        source: HealthEvidencePacket,
        selectedCapabilities: Set<AIDataCapabilityID>,
        dailyHistory: [DailyHealthRecord] = []
    ) {
        schemaVersion = 1
        generatedAt = source.generatedAt
        evidenceWindowDays = source.evidenceWindowDays
        recoveryScore = selectedCapabilities.contains(.recoveryScore)
            ? source.recoveryScore : nil
        sleepMinutes = selectedCapabilities.contains(.sleep)
            ? source.sleepMinutes : nil
        let includesHRV = selectedCapabilities.contains(.hrv)
            && source.hrvMethod != nil
        hrvMilliseconds = includesHRV ? source.hrvMilliseconds : nil
        hrvMethod = includesHRV ? source.hrvMethod : nil
        restingHeartRate = selectedCapabilities.contains(.restingHeartRate)
            ? source.restingHeartRate : nil
        steps = selectedCapabilities.contains(.steps) ? source.steps : nil
        let includesMeals = selectedCapabilities.contains(.meals)
        mealCount = includesMeals ? source.mealCount : nil
        caloriesLogged = includesMeals ? source.caloriesLogged : nil
        latestWeightKilograms = selectedCapabilities.contains(.weight)
            ? source.latestWeightKilograms : nil
        let selectedMetricIDs = Set(selectedCapabilities.compactMap {
            if case let .googleHealthMetric(id) = $0 { return id }
            return nil
        })
        let selectedMetrics = source.googleHealthMetrics.filter {
            selectedMetricIDs.contains($0.id) && $0.status == .available
        }
        googleHealthMetrics = selectedMetrics.isEmpty ? nil : selectedMetrics
        recentWorkouts = selectedCapabilities.contains(.recentWorkouts)
            && !source.recentWorkouts.isEmpty
            ? source.recentWorkouts : nil
        let selectedStableIDs = Set(selectedCapabilities.map(\.stableID))
        let selectedProvenance = source.provenance.filter {
            selectedStableIDs.contains($0.capabilityID)
        }
        provenance = selectedProvenance.isEmpty ? nil : selectedProvenance
        let selectedReportIDs = Set(selectedCapabilities.compactMap {
            if case let .labReport(id) = $0 { return id }
            return nil
        })
        let selectedReports = source.labReports.filter { report in
            selectedReportIDs.contains(report.id)
                && report.results.allSatisfy(\.wasConfirmedByUser)
        }
        labReports = selectedReports.isEmpty
            ? nil
            : selectedReports.map(AuthorizedLabReport.init)
        functionalAge = selectedCapabilities.contains(.functionalAge)
            ? source.functionalAge.map(AuthorizedFunctionalAge.init)
            : nil
        labIndex = selectedCapabilities.contains(.labIndex) && !source.labIndex.isEmpty
            ? source.labIndex
            : nil
        // 逐日历史跟着「有没有授权这一项」走：没授权睡眠就不该从历史里
        // 读到睡眠。整段为空时给 nil，不塞一个空数组让模型以为「没有历史」。
        let projected = dailyHistory
            .suffix(Self.historyWindowDays)
            .map { record in
                AuthorizedDailyHistoryEntry(
                    DailyHealthRecord(
                        date: record.date,
                        sleepMinutes: selectedCapabilities.contains(.sleep)
                            ? record.sleepMinutes : nil,
                        hrvMilliseconds: selectedCapabilities.contains(.hrv)
                            ? record.hrvMilliseconds : nil,
                        hrvMethod: selectedCapabilities.contains(.hrv)
                            ? record.hrvMethod : nil,
                        restingHeartRate: selectedCapabilities.contains(.restingHeartRate)
                            ? record.restingHeartRate : nil,
                        steps: selectedCapabilities.contains(.steps) ? record.steps : nil,
                        recoveryScore: selectedCapabilities.contains(.recoveryScore)
                            ? record.recoveryScore : nil,
                        sources: record.sources
                    )
                )
            }
        self.dailyHistory = projected.isEmpty ? nil : Array(projected)
    }
}

/// 逐日健康史投影：模型自己去翻的那份。
///
/// 平时那份证据包只有「今天这一条 + 基线窗口里算出来的几个数」。模型想问
/// 「我上个月睡眠怎么样」「体重这半年的走势」，它手上没有原始的日序列，只能
/// 顺着一句今天的数字往下猜——猜出来的话读起来和事实一模一样。
///
/// 开了「默认全给」之后，把逐日序列一并交出去：不是新增了什么秘密，是把
/// 已经授权的同一批指标按天摊开，让它自己查而不是自己编。
///
/// 仍然不出门的东西一样不出门：原始 RR 信封、餐食照片、聊天记录、位置、
/// 设备标识、API Key。这里只有数、日期和来源名。
public struct AuthorizedDailyHistoryEntry: Codable, Equatable, Sendable {
    public let date: Date
    public let sleepMinutes: Int?
    public let hrvMilliseconds: Int?
    public let hrvMethod: HRVMeasurementMethod?
    public let restingHeartRate: Int?
    public let steps: Int?
    public let recoveryScore: Int?
    public let sources: [String]

    public init(_ record: DailyHealthRecord) {
        date = record.date
        sleepMinutes = record.sleepMinutes
        hrvMilliseconds = record.hrvMilliseconds
        hrvMethod = record.hrvMethod
        restingHeartRate = record.restingHeartRate
        steps = record.steps
        recoveryScore = record.recoveryScore
        sources = record.sources
    }
}

/// 出门的体能自测投影。键用测试名的英文 rawValue，值就是用户填的那个数——
/// 模型要能逐项复述，而不是拿到一个它没法解释的枚举字典。
///
/// 不带常模、不带每项折算了几岁：那是本机算法的中间结果，模型据此二次推理
/// 只会得出比原算法更弱的结论。
public struct AuthorizedFunctionalAge: Codable, Equatable, Sendable {
    public let measuredOn: Date
    public let estimatedAge: Double
    public let chronologicalAge: Int
    public let method: String
    public let tests: [String: Double]

    public init(_ measurement: FunctionalAgeMeasurement) {
        measuredOn = measurement.date
        estimatedAge = measurement.estimatedAge
        chronologicalAge = measurement.chronologicalAge
        method = FunctionalAgeCalculator.methodVersion
        tests = Dictionary(
            uniqueKeysWithValues: measurement.values.map { ($0.key.rawValue, $0.value) }
        )
    }
}

/// An in-memory, short-lived grant bound to one provider and one exact prompt.
/// It is deliberately not Codable, so it cannot enter app persistence or sync.
public struct AIHealthDataGrant: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let recipient: AIProviderKind
    public let selectedCapabilities: Set<AIDataCapabilityID>
    public let grantedAt: Date
    private let promptBinding: String

    public init(
        id: UUID = UUID(),
        recipient: AIProviderKind,
        prompt: String,
        selectedCapabilities: Set<AIDataCapabilityID>,
        grantedAt: Date = Date()
    ) {
        self.id = id
        self.recipient = recipient
        self.selectedCapabilities = selectedCapabilities
        self.grantedAt = grantedAt
        promptBinding = Self.normalized(prompt)
    }

    public func authorizes(
        prompt: String,
        recipient: AIProviderKind,
        at date: Date = Date()
    ) -> Bool {
        !selectedCapabilities.isEmpty
            && self.recipient == recipient
            && promptBinding == Self.normalized(prompt)
            && date >= grantedAt
            && date.timeIntervalSince(grantedAt) <= 300
    }

    private static func normalized(_ prompt: String) -> String {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public struct AICloudRequestContext: Sendable {
    public let prompt: String
    public let recipient: AIProviderKind
    public let grant: AIHealthDataGrant?

    /// 是否把逐日历史一并交出去。只有「默认全给」开着时为 true——
    /// 逐次授权那条路上，用户勾的是「今天这几项」，不是「过去三个月」。
    public let includesDailyHistory: Bool

    public init(
        prompt: String,
        recipient: AIProviderKind,
        grant: AIHealthDataGrant?,
        includesDailyHistory: Bool = false
    ) {
        self.prompt = prompt
        self.recipient = recipient
        self.grant = grant
        self.includesDailyHistory = includesDailyHistory
    }

    public func authorizedHealthPacket(
        from state: AsterState,
        at date: Date = Date()
    ) -> AuthorizedHealthEvidencePacket? {
        guard
            let grant,
            grant.authorizes(prompt: prompt, recipient: recipient, at: date)
        else {
            return nil
        }
        return AuthorizedHealthEvidencePacket(
            source: HealthEvidencePacket.make(from: state, at: date),
            selectedCapabilities: grant.selectedCapabilities,
            dailyHistory: includesDailyHistory ? state.healthHistory : []
        )
    }
}

/// 对话补记。
///
/// 忘戴手表的那天没有任何设备会回填数据，用户手上只有「我大概十一点半睡的，
/// 七点十分醒」这一句话。让他们去翻出对应的补记表单，等于把一句话拆成五次
/// 点击。所以这些写入做成 AI 提议 + 用户确认 + 一键撤销：模型只能提出建议，
/// 真正落盘发生在用户点确认之后，且每一条都能原样撤回。
public enum PendingAgentAction: Codable, Equatable, Sendable {
    case recordBodyMeasurement(
        weightKilograms: Double,
        heightCentimeters: Double?
    )
    /// 主睡眠补记：忘戴手表、手表没电、手动摘表睡觉都会用到。
    case recordSleep(bedtime: Date, wakeTime: Date)
    case recordNap(startedAt: Date, endedAt: Date)
    case recordMeal(title: String, calories: Int, timestamp: Date)
    case recordActivity(
        kind: TimelineKind,
        title: String,
        subtitle: String,
        timestamp: Date
    )

    public var title: String {
        switch self {
        case let .recordBodyMeasurement(weightKilograms, heightCentimeters):
            var parts = [
                L("ai.action.weight", weightKilograms.formatted(.number.precision(.fractionLength(1)))),
            ]
            if let heightCentimeters {
                parts.append(
                    L("ai.action.height", heightCentimeters.formatted(.number.precision(.fractionLength(0...1))))
                )
                let heightMeters = heightCentimeters / 100
                let bmi = weightKilograms / (heightMeters * heightMeters)
                parts.append(
                    "BMI \(bmi.formatted(.number.precision(.fractionLength(1))))"
                )
            }
            return L("ai.action.record", parts.joined(separator: L("ai.prompt.listSeparator")))
        case let .recordSleep(bedtime, wakeTime):
            let minutes = Self.minutes(from: bedtime, to: wakeTime)
            return L("ai.action.sleep", Self.clockRange(bedtime, wakeTime), Self.duration(minutes))
        case let .recordNap(startedAt, endedAt):
            let minutes = Self.minutes(from: startedAt, to: endedAt)
            return L("ai.action.nap", Self.clockRange(startedAt, endedAt), Self.duration(minutes))
        case let .recordMeal(title, calories, timestamp):
            return L("ai.action.meal", title, "\(calories)", Self.clock(timestamp))
        case let .recordActivity(kind, title, _, timestamp):
            return L("ai.action.activity", kind.actionNoun, title, Self.clock(timestamp))
        }
    }

    /// 确认卡上要写清这条会落到哪一页，否则用户点「确认」时并不知道
    /// 自己在改哪份数据。
    public var effectSummary: String {
        switch self {
        case .recordBodyMeasurement:
            L("ai.action.effect.body")
        case .recordSleep:
            L("ai.action.effect.sleep")
        case .recordNap:
            L("ai.action.effect.nap")
        case .recordMeal:
            L("ai.action.effect.meal")
        case .recordActivity:
            L("ai.action.effect.activity")
        }
    }

    static func minutes(from start: Date, to end: Date) -> Int {
        max(0, Int((end.timeIntervalSince(start) / 60).rounded()))
    }

    static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return L("ai.duration.minutesOnly", minutes) }
        let remainder = minutes % 60
        return remainder == 0
            ? L("ai.duration.hoursOnly", minutes / 60)
            : L("ai.duration.hoursMinutes", minutes / 60, remainder)
    }

    static func clock(_ date: Date) -> String {
        date.pulseFormatted(date: .omitted, time: .shortened)
    }

    static func clockRange(_ start: Date, _ end: Date) -> String {
        "\(clock(start))–\(clock(end))"
    }
}

public extension TimelineKind {
    var actionNoun: String {
        switch self {
        case .meal: L("timeline.kind.meal")
        case .calendar: L("timeline.kind.calendar")
        case .movement: L("timeline.kind.movement")
        case .caffeine: L("timeline.kind.caffeine")
        }
    }
}

public struct AgentActionReceipt: Equatable, Sendable {
    /// 撤销要能原样退回，所以回执记的是「撤销时该动哪一条」，
    /// 而不只是一个通用的成功标记。主睡眠会覆盖既有快照，因此它
    /// 额外把被覆盖的内容一起带走。
    public enum UndoTarget: Equatable, Sendable {
        case bodyMeasurement(UUID)
        case nap(String)
        /// 餐食记录和它的时间线条目一起删除，由 removeTimelineEvent 负责。
        case timelineEvent(UUID)
        /// 主睡眠会盖掉当天已有的快照，还会顺带改动数据来源标记和恢复分，
        /// 所以整份被覆盖的内容都要带走——只记一个 ID 撤不回去。
        case mainSleep(
            previousDetails: HealthDetailsSnapshot,
            previousRecord: DailyHealthRecord?,
            previousRecovery: RecoverySnapshot,
            previousMetrics: [HealthMetric],
            day: Date
        )
    }

    public let id: UUID
    public let action: PendingAgentAction
    public let title: String
    public let undoTarget: UndoTarget
    public let appliedAt: Date

    public init(
        id: UUID = UUID(),
        action: PendingAgentAction,
        title: String,
        undoTarget: UndoTarget,
        appliedAt: Date
    ) {
        self.id = id
        self.action = action
        self.title = title
        self.undoTarget = undoTarget
        self.appliedAt = appliedAt
    }
}

public enum AgentActionError: LocalizedError, Equatable {
    case invalidInterval
    case endsInFuture
    case sleepTooShort
    case sleepTooLong
    case invalidMeal
    case invalidTitle

    public var errorDescription: String? {
        switch self {
        case .invalidInterval: L("ai.error.invalidInterval")
        case .endsInFuture: L("ai.error.endsInFuture")
        case .sleepTooShort: L("ai.error.sleepTooShort")
        case .sleepTooLong: L("ai.error.sleepTooLong")
        case .invalidMeal: L("ai.error.invalidMeal")
        case .invalidTitle: L("ai.error.invalidTitle")
        }
    }
}

public enum AgentActionPrompt {
    /// 提示词和解析器写在同一个文件里，是因为两边一漂移，模型就会输出
    /// 一段永远解析不出来的标记，而用户看到的只是「AI 说记好了，但什么
    /// 都没发生」。
    ///
    /// 时间必须由 App 告诉模型：用户说的是「昨晚十一点半」，只有知道
    /// 此刻是几号几点，才能换算成具体时间戳。
    public static func systemPromptSection(
        now: Date = Date(),
        language: AppLanguage = LocalizationStore.shared.current
    ) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = .current
        return L(
            "ai.prompt.actionSection",
            language: language,
            formatter.string(from: now)
        )
    }
}

public enum AgentActionParser {
    private struct ActionEnvelope: Decodable {
        let type: String
        let weightKilograms: Double?
        let heightCentimeters: Double?
        let bedtime: String?
        let wakeTime: String?
        let startedAt: String?
        let endedAt: String?
        let title: String?
        let calories: Int?
        let at: String?
        let kind: String?
        let detail: String?
    }

    public static func parse(_ text: String) -> PendingAgentAction? {
        if let structured = parseStructuredAction(text) {
            return structured
        }

        let normalized = text.lowercased()
        let writeIntent = ["记录", "写入", "保存", "提交", "录入"].contains {
            normalized.contains($0)
        }
        guard writeIntent else { return nil }

        let weightPattern = #"(?i)(?:体重|weight)[^0-9]{0,20}([0-9]{2,3}(?:\.[0-9]{1,2})?)\s*(?:kg|公斤|千克)?"#
        guard let weight = firstNumber(in: text, pattern: weightPattern),
              (20...400).contains(weight)
        else {
            return nil
        }

        let heightPattern = #"(?i)(?:身高|height)[^0-9]{0,20}([0-9]{2,3}(?:\.[0-9]{1,2})?)\s*(?:cm|厘米|公分)?"#
        let parsedHeight = firstNumber(in: text, pattern: heightPattern)
        let height = parsedHeight.flatMap { (80...250).contains($0) ? $0 : nil }
        return .recordBodyMeasurement(
            weightKilograms: weight,
            heightCentimeters: height
        )
    }

    public static func removingActionMarkup(from text: String) -> String {
        guard let expression = actionMarkupExpression else {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let range = NSRange(text.startIndex..., in: text)
        return expression
            .stringByReplacingMatches(
                in: text,
                range: range,
                withTemplate: ""
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static var actionMarkupExpression: NSRegularExpression? {
        try? NSRegularExpression(
            pattern: #"<pulse_action>\s*(\{.*?\})\s*</pulse_action>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        )
    }

    private static func parseStructuredAction(
        _ text: String
    ) -> PendingAgentAction? {
        guard
            let expression = actionMarkupExpression,
            let match = expression.firstMatch(
                in: text,
                range: NSRange(text.startIndex..., in: text)
            ),
            let payloadRange = Range(match.range(at: 1), in: text),
            let data = String(text[payloadRange]).data(using: .utf8),
            let envelope = try? JSONDecoder().decode(ActionEnvelope.self, from: data)
        else {
            return nil
        }
        switch envelope.type {
        case "record_body_measurement":
            guard
                let weight = envelope.weightKilograms,
                (20...400).contains(weight)
            else {
                return nil
            }
            let height = envelope.heightCentimeters.flatMap {
                (80...250).contains($0) ? $0 : nil
            }
            return .recordBodyMeasurement(
                weightKilograms: weight,
                heightCentimeters: height
            )
        case "record_sleep":
            guard
                let bedtime = date(envelope.bedtime ?? envelope.startedAt),
                let wakeTime = date(envelope.wakeTime ?? envelope.endedAt)
            else {
                return nil
            }
            return .recordSleep(bedtime: bedtime, wakeTime: wakeTime)
        case "record_nap":
            guard
                let startedAt = date(envelope.startedAt ?? envelope.bedtime),
                let endedAt = date(envelope.endedAt ?? envelope.wakeTime)
            else {
                return nil
            }
            return .recordNap(startedAt: startedAt, endedAt: endedAt)
        case "record_meal":
            guard
                let title = cleanText(envelope.title),
                let calories = envelope.calories,
                (1...5_000).contains(calories),
                let timestamp = date(envelope.at)
            else {
                return nil
            }
            return .recordMeal(
                title: title,
                calories: calories,
                timestamp: timestamp
            )
        case "record_activity":
            guard
                let title = cleanText(envelope.title),
                let kind = envelope.kind.flatMap(TimelineKind.init(rawValue:)),
                // 餐食有自己的类型，会同时写热量；从这里混进来会得到一条
                // 没有热量的假餐食记录。
                kind != .meal,
                let timestamp = date(envelope.at)
            else {
                return nil
            }
            return .recordActivity(
                kind: kind,
                title: title,
                subtitle: cleanText(envelope.detail) ?? L("ai.source.conversation"),
                timestamp: timestamp
            )
        default:
            return nil
        }
    }

    /// 模型给的时间几乎总是本地时区的 ISO8601，但带不带秒、带不带
    /// 时区偏移各家不一样，全靠一个 formatter 会时不时解析失败。
    private static func date(_ raw: String?) -> Date? {
        guard let raw = cleanText(raw) else { return nil }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [
            .withInternetDateTime,
            .withFractionalSeconds,
        ]
        if let parsed = withFractional.date(from: raw) { return parsed }
        let internetDate = ISO8601DateFormatter()
        if let parsed = internetDate.date(from: raw) { return parsed }
        // 没带时区偏移时按本机时区解释——用户说的「23:30」就是他本地的
        // 23:30，当成 UTC 会把一夜睡眠挪走好几个小时。
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = .current
            formatter.dateFormat = format
            if let parsed = formatter.date(from: raw) { return parsed }
        }
        return nil
    }

    private static func cleanText(_ raw: String?) -> String? {
        guard
            let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty
        else {
            return nil
        }
        return String(trimmed.prefix(40))
    }

    private static func firstNumber(
        in text: String,
        pattern: String
    ) -> Double? {
        guard
            let expression = try? NSRegularExpression(pattern: pattern),
            let match = expression.firstMatch(
                in: text,
                range: NSRange(text.startIndex..., in: text)
            ),
            let range = Range(match.range(at: 1), in: text),
            let value = Double(text[range])
        else {
            return nil
        }
        return value
    }
}

public extension AsterState {
    @discardableResult
    mutating func apply(
        _ action: PendingAgentAction,
        at timestamp: Date = Date()
    ) throws -> AgentActionReceipt {
        switch action {
        case let .recordBodyMeasurement(weightKilograms, heightCentimeters):
            let measurement = try addBodyMeasurement(
                weightKilograms: weightKilograms,
                heightCentimeters: heightCentimeters,
                at: timestamp
            )
            return receipt(for: action, at: timestamp, undo: .bodyMeasurement(measurement.id))

        case let .recordSleep(bedtime, wakeTime):
            let undo = try recordConversationalSleep(
                bedtime: bedtime,
                wakeTime: wakeTime,
                now: timestamp
            )
            return receipt(for: action, at: timestamp, undo: undo)

        case let .recordNap(startedAt, endedAt):
            let nap = try recordManualNap(
                startedAt: startedAt,
                endedAt: endedAt,
                now: timestamp
            )
            return receipt(for: action, at: timestamp, undo: .nap(nap.id))

        case let .recordMeal(title, calories, mealTimestamp):
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AgentActionError.invalidTitle
            }
            guard (1...5_000).contains(calories) else {
                throw AgentActionError.invalidMeal
            }
            guard mealTimestamp <= timestamp else {
                throw AgentActionError.endsInFuture
            }
            let event = TimelineEvent(
                timestamp: mealTimestamp,
                kind: .meal,
                title: title,
                subtitle: L("ai.source.conversation"),
                trailing: "\(calories) kcal"
            )
            addTimelineEvent(event)
            addMealRecord(
                MealRecord(
                    timestamp: mealTimestamp,
                    title: title,
                    calories: calories
                )
            )
            return receipt(for: action, at: timestamp, undo: .timelineEvent(event.id))

        case let .recordActivity(kind, title, subtitle, eventTimestamp):
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AgentActionError.invalidTitle
            }
            guard eventTimestamp <= timestamp else {
                throw AgentActionError.endsInFuture
            }
            let event = TimelineEvent(
                timestamp: eventTimestamp,
                kind: kind,
                title: title,
                subtitle: subtitle
            )
            addTimelineEvent(event)
            return receipt(for: action, at: timestamp, undo: .timelineEvent(event.id))
        }
    }

    @discardableResult
    mutating func undo(_ receipt: AgentActionReceipt) -> Bool {
        switch receipt.undoTarget {
        case let .bodyMeasurement(id):
            return removeBodyMeasurement(id: id)
        case let .nap(id):
            return removeManualNap(id: id)
        case let .timelineEvent(id):
            return removeTimelineEvent(id: id)
        case let .mainSleep(
            previousDetails,
            previousRecord,
            previousRecovery,
            previousMetrics,
            day
        ):
            healthDetails = previousDetails
            recovery = previousRecovery
            metrics = previousMetrics
            if let index = healthHistory.firstIndex(where: {
                Calendar.autoupdatingCurrent.isDate($0.date, inSameDayAs: day)
            }) {
                if let previousRecord {
                    healthHistory[index] = previousRecord
                } else {
                    healthHistory.remove(at: index)
                }
            }
            refreshBiologicalAge()
            return true
        }
    }

    private func receipt(
        for action: PendingAgentAction,
        at timestamp: Date,
        undo: AgentActionReceipt.UndoTarget
    ) -> AgentActionReceipt {
        AgentActionReceipt(
            action: action,
            title: action.title,
            undoTarget: undo,
            appliedAt: timestamp
        )
    }

    /// 主睡眠补记。设备读数缺席的那一天，这是恢复分唯一的睡眠输入；
    /// 它会盖掉当天已有的睡眠快照，所以被盖掉的内容整份留在回执里，
    /// 撤销时原样放回去。
    private mutating func recordConversationalSleep(
        bedtime: Date,
        wakeTime: Date,
        now: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) throws -> AgentActionReceipt.UndoTarget {
        guard wakeTime > bedtime else {
            throw AgentActionError.invalidInterval
        }
        guard wakeTime <= now else {
            throw AgentActionError.endsInFuture
        }
        let minutes = PendingAgentAction.minutes(from: bedtime, to: wakeTime)
        guard minutes >= 30 else { throw AgentActionError.sleepTooShort }
        guard minutes <= 16 * 60 else { throw AgentActionError.sleepTooLong }

        // 睡眠归属醒来那一天，和设备读数的归属口径一致。
        let day = calendar.startOfDay(for: wakeTime)
        let previousRecord = healthHistory.first {
            calendar.isDate($0.date, inSameDayAs: day)
        }
        let undo = AgentActionReceipt.UndoTarget.mainSleep(
            previousDetails: healthDetails,
            previousRecord: previousRecord,
            previousRecovery: recovery,
            previousMetrics: metrics,
            day: day
        )

        healthDetails.sleep = .summary(
            asleepMinutes: minutes,
            source: L("ai.source.conversation"),
            isLive: false,
            wakeTime: wakeTime,
            bedtime: bedtime
        )
        if healthDetails.origin == .unavailable {
            healthDetails.origin = .local
        }
        // 恢复分要连同当天已有的 HRV、静息心率一起重算，只喂睡眠会把
        // 另外两项挤掉。
        apply(
            health: LiveHealthSummary(
                sleepMinutes: minutes,
                hrvMilliseconds: previousRecord?.hrvMilliseconds,
                hrvMethod: previousRecord?.hrvMethod,
                restingHeartRate: previousRecord?.restingHeartRate,
                steps: previousRecord?.steps
            ),
            at: wakeTime,
            source: L("ai.source.conversation"),
            calendar: calendar
        )
        return undo
    }
}

public enum LocalPrivateAgent {
    public static func response(
        to prompt: String,
        packet: HealthEvidencePacket,
        language: AppLanguage = LocalizationStore.shared.current
    ) -> String {
        let clean = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = clean.lowercased()
        // 用户用什么语言问，就用什么语言答；界面语言只是兜底。
        // 中文字符优先于拉丁字母判定：中英夹杂的问题按中文答。
        let language = detectedLanguage(of: clean) ?? language
        if clean.contains("睡") || lowered.contains("sleep") {
            if let sleepMinutes = packet.sleepMinutes {
                return L(
                    "ai.local.sleep",
                    language: language,
                    sleepMinutes / 60,
                    sleepMinutes % 60
                )
            }
            return L("ai.local.sleepMissing", language: language)
        }
        if clean.contains("吃") || clean.contains("餐") || clean.contains("营养")
            || lowered.contains("meal") || lowered.contains("food") || lowered.contains("nutrition")
        {
            return L("ai.local.meal", language: language, packet.mealCount, packet.caloriesLogged)
        }
        // 恢复参考只在用户明确问到恢复/状态时出现；其余问题一律只给证据，
        // 不再把一个派生分数当默认答案。
        let asksRecovery = ["恢复", "状态", "疲", "累", "精力"].contains { clean.contains($0) }
            || ["recovery", "readiness", "tired", "fatigue", "energy"].contains { lowered.contains($0) }
        if asksRecovery {
            return evidenceAnswer(packet: packet, aboutRecovery: true, language: language)
        }
        if let steps = packet.steps, steps < 4_000 {
            return L("ai.local.steps", language: language, steps)
        }
        return evidenceAnswer(packet: packet, aboutRecovery: false, language: language)
    }

    /// 从提问文字判断回答语言：含 CJK 统一表意文字 → 中文；否则含拉丁
    /// 字母 → 英文；纯数字/表情等判不出来 → nil，由调用方兜底。
    private static func detectedLanguage(of prompt: String) -> AppLanguage? {
        let scalars = prompt.unicodeScalars
        if scalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) {
            return .chineseSimplified
        }
        if scalars.contains(where: {
            (0x41...0x5A).contains($0.value) || (0x61...0x7A).contains($0.value)
        }) {
            return .english
        }
        return nil
    }

    /// 固定四段：观察 → 证据 → 缺失 → 可做。哪段没内容就省略哪段。
    /// 证据行带值、单位、来源和 HRV 口径；口径未知的 HRV 只展示读数，
    /// 并写明不与基线比较。
    private static func evidenceAnswer(
        packet: HealthEvidencePacket,
        aboutRecovery: Bool,
        language: AppLanguage
    ) -> String {
        func source(_ id: AIDataCapabilityID) -> String {
            packet.provenance.first { $0.capabilityID == id.stableID }?.source
                ?? packet.dataOrigin.aiSourceLabel(language: language)
        }

        var lines: [String] = []
        if aboutRecovery {
            if let score = packet.recoveryScore {
                lines.append(
                    L("ai.local.evidence.observation.score", language: language, score)
                )
            } else {
                lines.append(
                    L("ai.local.evidence.observation.noScore", language: language)
                )
            }
        } else {
            lines.append(L("ai.local.evidence.observation.generic", language: language))
        }

        var evidence: [String] = []
        if let sleepMinutes = packet.sleepMinutes {
            evidence.append(
                L(
                    "ai.local.evidence.sleep",
                    language: language,
                    sleepMinutes / 60,
                    sleepMinutes % 60,
                    source(.sleep)
                )
            )
        }
        if let hrv = packet.hrvMilliseconds {
            if let method = packet.hrvMethod {
                evidence.append(
                    L(
                        "ai.local.evidence.hrv",
                        language: language,
                        hrv,
                        method.rawValue.uppercased(),
                        source(.hrv)
                    )
                )
            } else {
                evidence.append(
                    L("ai.local.evidence.hrvMethodUnknown", language: language, hrv)
                )
            }
        }
        if let restingHeartRate = packet.restingHeartRate {
            evidence.append(
                L(
                    "ai.local.evidence.rhr",
                    language: language,
                    restingHeartRate,
                    source(.restingHeartRate)
                )
            )
        }
        if let steps = packet.steps {
            evidence.append(
                L("ai.local.evidence.steps", language: language, steps, source(.steps))
            )
        }
        if !evidence.isEmpty {
            lines.append(L("ai.local.evidence.header", language: language))
            lines.append(contentsOf: evidence.map { "- " + $0 })
        }

        var missing: [String] = []
        if packet.sleepMinutes == nil {
            missing.append(L("metricKind.sleep.title", language: language))
        }
        if packet.hrvMilliseconds == nil { missing.append("HRV") }
        if packet.restingHeartRate == nil {
            missing.append(L("metricKind.restingHeartRate.title", language: language))
        }
        if !missing.isEmpty {
            lines.append(
                L(
                    "ai.local.evidence.missing",
                    language: language,
                    missing.joined(
                        separator: L("ai.local.evidence.listSeparator", language: language)
                    )
                )
            )
        }

        lines.append(L("ai.local.evidence.action", language: language))
        return lines.joined(separator: "\n")
    }
}
