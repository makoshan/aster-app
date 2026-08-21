import Foundation

public enum MiniPiJSONValue: Codable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([MiniPiJSONValue])
    case object([String: MiniPiJSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([MiniPiJSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: MiniPiJSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

public struct MiniPiToolCall: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let arguments: [String: MiniPiJSONValue]

    public init(id: String, name: String, arguments: [String: MiniPiJSONValue] = [:]) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

public struct MiniPiToolResult: Codable, Equatable, Sendable {
    public let callID: String
    public let toolName: String
    public let content: MiniPiJSONValue
    public let evidenceRefs: [String]
    public let isError: Bool
    public let terminate: Bool

    public init(
        callID: String,
        toolName: String,
        content: MiniPiJSONValue,
        evidenceRefs: [String] = [],
        isError: Bool = false,
        terminate: Bool = false
    ) {
        self.callID = callID
        self.toolName = toolName
        self.content = content
        self.evidenceRefs = evidenceRefs
        self.isError = isError
        self.terminate = terminate
    }
}

public enum MiniPiMessage: Codable, Equatable, Sendable {
    case system(String)
    case user(String)
    case assistant(text: String?, toolCalls: [MiniPiToolCall])
    case toolResult(MiniPiToolResult)
}

public struct MiniPiToolDefinition: Codable, Equatable, Sendable {
    public let name: String
    public let labelKey: String
    public let description: String
    public let parameters: MiniPiJSONValue
    public let requiresHealthGrant: Bool

    public init(
        name: String,
        labelKey: String,
        description: String,
        parameters: MiniPiJSONValue,
        requiresHealthGrant: Bool
    ) {
        self.name = name
        self.labelKey = labelKey
        self.description = description
        self.parameters = parameters
        self.requiresHealthGrant = requiresHealthGrant
    }
}

public struct MiniPiAssistantResponse: Equatable, Sendable {
    public let text: String?
    public let toolCalls: [MiniPiToolCall]

    public init(text: String?, toolCalls: [MiniPiToolCall]) {
        self.text = text
        self.toolCalls = toolCalls
    }
}

public struct MiniPiCancellationSignal: Sendable {
    public let isCancelled: @Sendable () -> Bool

    public init(isCancelled: @escaping @Sendable () -> Bool) {
        self.isCancelled = isCancelled
    }

    public static let active = MiniPiCancellationSignal { false }
}

public protocol MiniPiModelClient: Sendable {
    func complete(
        messages: [MiniPiMessage],
        tools: [MiniPiToolDefinition],
        signal: MiniPiCancellationSignal
    ) async throws -> MiniPiAssistantResponse
}

public enum MiniPiDataDestination: Equatable, Sendable {
    case onDevice
    case cloud(providerLabel: String)
}

public struct MiniPiRunPolicy: Equatable, Sendable {
    public static let maximumTurns = 3
    public static let maximumToolCalls = 3

    public let destination: MiniPiDataDestination
    public let grantedFields: Set<MiniPiHealthField>
    public let deadline: Date?

    public init(
        destination: MiniPiDataDestination,
        grantedFields: Set<MiniPiHealthField> = [],
        deadline: Date? = nil
    ) {
        self.destination = destination
        self.grantedFields = grantedFields
        self.deadline = deadline
    }
}

public enum MiniPiEventKind: String, Codable, Equatable, Sendable {
    case agentStarted, turnStarted, assistantCompleted
    case toolStarted, toolCompleted, turnCompleted
    case fallbackSelected, agentCompleted
}

public struct MiniPiEvent: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let runID: UUID
    public let kind: MiniPiEventKind
    public let turnIndex: Int?
    public let callID: String?
    public let toolName: String?
    public let occurredAt: Date

    public init(
        id: UUID = UUID(),
        runID: UUID,
        kind: MiniPiEventKind,
        turnIndex: Int? = nil,
        callID: String? = nil,
        toolName: String? = nil,
        occurredAt: Date = Date()
    ) {
        self.id = id
        self.runID = runID
        self.kind = kind
        self.turnIndex = turnIndex
        self.callID = callID
        self.toolName = toolName
        self.occurredAt = occurredAt
    }
}

public enum MiniPiFallbackReason: String, Codable, Equatable, Sendable {
    case localProvider, cloudDisabled, missingCredential, insufficientSignal
    case grantDenied, providerUnsupported, providerFailure, invalidModelOutput
    case turnLimit, toolCallLimit, cancelled, backgroundExpired
}

public enum MiniPiRunOutcome: String, Codable, Equatable, Sendable {
    case modelCard, localFallback, noCandidate
}

public enum MiniPiFinalStatus: String, Codable, Equatable, Sendable {
    case ready
    case insufficientSignal = "insufficient_signal"
}

public struct MiniPiFinalResponse: Codable, Equatable, Sendable {
    public let skillID: String
    public let title: String
    public let body: String
    public let evidenceRefs: [String]
    public let actionID: String?
    public let status: MiniPiFinalStatus

    public init(
        skillID: String,
        title: String,
        body: String,
        evidenceRefs: [String],
        actionID: String?,
        status: MiniPiFinalStatus
    ) {
        self.skillID = skillID
        self.title = title
        self.body = body
        self.evidenceRefs = evidenceRefs
        self.actionID = actionID
        self.status = status
    }
}

public struct MiniPiRunRequest: Sendable {
    public let id: UUID
    public let systemPrompt: String
    public let prompt: String
    public let policy: MiniPiRunPolicy
    public let healthSnapshot: MiniPiHealthSnapshot
    public let localCandidates: [AgentInsightCandidate]

    public init(
        id: UUID = UUID(),
        systemPrompt: String,
        prompt: String,
        policy: MiniPiRunPolicy,
        healthSnapshot: MiniPiHealthSnapshot,
        localCandidates: [AgentInsightCandidate]
    ) {
        self.id = id
        self.systemPrompt = systemPrompt
        self.prompt = prompt
        self.policy = policy
        self.healthSnapshot = healthSnapshot
        self.localCandidates = localCandidates
    }
}

public struct MiniPiRunResult: Equatable, Sendable {
    public let runID: UUID
    public let outcome: MiniPiRunOutcome
    public let finalResponse: MiniPiFinalResponse?
    public let fallbackReason: MiniPiFallbackReason?
    public let turnCount: Int
    public let toolCallCount: Int
    public let events: [MiniPiEvent]

    public init(
        runID: UUID,
        outcome: MiniPiRunOutcome,
        finalResponse: MiniPiFinalResponse?,
        fallbackReason: MiniPiFallbackReason?,
        turnCount: Int,
        toolCallCount: Int,
        events: [MiniPiEvent]
    ) {
        self.runID = runID
        self.outcome = outcome
        self.finalResponse = finalResponse
        self.fallbackReason = fallbackReason
        self.turnCount = turnCount
        self.toolCallCount = toolCallCount
        self.events = events
    }
}

public struct MiniPiRunSummary: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let startedAt: Date
    public let completedAt: Date
    public let outcome: MiniPiRunOutcome
    public let providerLabel: String
    public let skillID: String?
    public let toolNames: [String]
    public let sharedFields: [String]
    public let evidenceRefs: [String]
    public let fallbackReason: MiniPiFallbackReason?

    public init(
        id: UUID = UUID(),
        startedAt: Date,
        completedAt: Date,
        outcome: MiniPiRunOutcome,
        providerLabel: String,
        skillID: String?,
        toolNames: [String],
        sharedFields: [String],
        evidenceRefs: [String],
        fallbackReason: MiniPiFallbackReason?
    ) {
        self.id = id
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.outcome = outcome
        self.providerLabel = providerLabel
        self.skillID = skillID
        self.toolNames = toolNames
        self.sharedFields = sharedFields
        self.evidenceRefs = evidenceRefs
        self.fallbackReason = fallbackReason
    }
}

public struct MiniPiRunSummaryLog: Codable, Equatable, Sendable {
    public static let entryLimit = 200
    public static let retentionDays = 30

    public private(set) var entries: [MiniPiRunSummary]

    public init(entries: [MiniPiRunSummary] = []) {
        self.entries = entries.sorted { $0.completedAt < $1.completedAt }
    }

    public mutating func record(_ summary: MiniPiRunSummary, now: Date = Date()) {
        entries.append(summary)
        entries.sort { $0.completedAt < $1.completedAt }
        let cutoff = now.addingTimeInterval(-Double(Self.retentionDays) * 86_400)
        entries.removeAll { $0.completedAt < cutoff }
        if entries.count > Self.entryLimit {
            entries.removeFirst(entries.count - Self.entryLimit)
        }
    }
}
