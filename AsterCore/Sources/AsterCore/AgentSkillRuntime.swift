import Foundation

// MARK: - Tool contracts

/// Mini-Pi only exposes tools compiled into the app. This is deliberately not
/// an arbitrary function name or URL: adding a tool requires a reviewed app
/// release, and a skill can call only the IDs declared in its manifest.
public enum AgentToolID: String, Codable, CaseIterable, Hashable, Sendable {
    case inspectReminderFatigue
    case inspectMoodStreak
    case inspectActivityGap
    case openProfile
    case openWorkout
    case prefillMoodQuestion

    public var isAction: Bool {
        switch self {
        case .openProfile, .openWorkout, .prefillMoodQuestion:
            true
        default:
            false
        }
    }
}

public struct AgentToolCall: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let toolID: AgentToolID
    public let arguments: [String: String]

    public init(
        id: UUID = UUID(),
        toolID: AgentToolID,
        arguments: [String: String] = [:]
    ) {
        self.id = id
        self.toolID = toolID
        self.arguments = arguments
    }
}

public enum AgentActionToolEffect: String, Codable, Equatable, Sendable {
    case openProfile
    case openWorkout
    case prefillMoodQuestion
}

public struct AgentToolResult: Equatable, Sendable {
    public let callID: UUID
    public let toolID: AgentToolID
    public let candidate: AgentInsightCandidate?
    public let actionEffect: AgentActionToolEffect?

    public init(
        callID: UUID,
        toolID: AgentToolID,
        candidate: AgentInsightCandidate? = nil,
        actionEffect: AgentActionToolEffect? = nil
    ) {
        self.callID = callID
        self.toolID = toolID
        self.candidate = candidate
        self.actionEffect = actionEffect
    }
}

public struct AgentToolDescriptor: Codable, Equatable, Sendable {
    public let id: AgentToolID
    public let isAction: Bool

    public init(id: AgentToolID, isAction: Bool) {
        self.id = id
        self.isAction = isAction
    }
}

public struct AgentTool: Sendable {
    public let descriptor: AgentToolDescriptor
    private let handler: @Sendable (AgentToolCall, AgentRuleContext?) -> AgentToolResult?

    public init(
        descriptor: AgentToolDescriptor,
        handler: @escaping @Sendable (AgentToolCall, AgentRuleContext?) -> AgentToolResult?
    ) {
        self.descriptor = descriptor
        self.handler = handler
    }

    fileprivate func execute(
        _ call: AgentToolCall,
        context: AgentRuleContext?
    ) -> AgentToolResult? {
        handler(call, context)
    }
}

public enum AgentToolRegistryError: Error, Equatable, Sendable {
    case duplicateTool(AgentToolID)
    case descriptorKindMismatch(AgentToolID)
}

public struct AgentToolRegistry: Sendable {
    private var tools: [AgentToolID: AgentTool]

    public init(tools: [AgentTool] = []) throws {
        self.tools = [:]
        for tool in tools {
            try register(tool)
        }
    }

    /// Empty registry is useful for fail-closed tests and degraded runtimes.
    public init() {
        tools = [:]
    }

    public var descriptors: [AgentToolDescriptor] {
        tools.values.map(\.descriptor).sorted { $0.id.rawValue < $1.id.rawValue }
    }

    public mutating func register(_ tool: AgentTool) throws {
        guard tools[tool.descriptor.id] == nil else {
            throw AgentToolRegistryError.duplicateTool(tool.descriptor.id)
        }
        guard tool.descriptor.isAction == tool.descriptor.id.isAction else {
            throw AgentToolRegistryError.descriptorKindMismatch(tool.descriptor.id)
        }
        tools[tool.descriptor.id] = tool
    }

    fileprivate func execute(
        _ call: AgentToolCall,
        context: AgentRuleContext?
    ) -> AgentToolResult? {
        tools[call.toolID]?.execute(call, context: context)
    }

    public static let builtIn: AgentToolRegistry = {
        let tools: [AgentTool] = [
            AgentTool(
                descriptor: AgentToolDescriptor(
                    id: .inspectReminderFatigue, isAction: false
                )
            ) { call, context in
                guard let context else { return nil }
                return AgentToolResult(
                    callID: call.id,
                    toolID: call.toolID,
                    candidate: AgentRuleEngine.evaluateReminderFatigue(context)
                )
            },
            AgentTool(
                descriptor: AgentToolDescriptor(id: .inspectMoodStreak, isAction: false)
            ) { call, context in
                guard let context else { return nil }
                return AgentToolResult(
                    callID: call.id,
                    toolID: call.toolID,
                    candidate: AgentRuleEngine.evaluateMoodStreak(context)
                )
            },
            AgentTool(
                descriptor: AgentToolDescriptor(id: .inspectActivityGap, isAction: false)
            ) { call, context in
                guard let context else { return nil }
                return AgentToolResult(
                    callID: call.id,
                    toolID: call.toolID,
                    candidate: AgentRuleEngine.evaluateActivityGap(context)
                )
            },
            AgentTool(
                descriptor: AgentToolDescriptor(id: .openProfile, isAction: true)
            ) { call, _ in
                AgentToolResult(
                    callID: call.id, toolID: call.toolID, actionEffect: .openProfile
                )
            },
            AgentTool(
                descriptor: AgentToolDescriptor(id: .openWorkout, isAction: true)
            ) { call, _ in
                AgentToolResult(
                    callID: call.id, toolID: call.toolID, actionEffect: .openWorkout
                )
            },
            AgentTool(
                descriptor: AgentToolDescriptor(id: .prefillMoodQuestion, isAction: true)
            ) { call, _ in
                AgentToolResult(
                    callID: call.id,
                    toolID: call.toolID,
                    actionEffect: .prefillMoodQuestion
                )
            },
        ]
        // The literal has unique, kind-matched IDs. A construction failure is a
        // programmer error, so fail closed with an empty registry in release.
        return (try? AgentToolRegistry(tools: tools)) ?? AgentToolRegistry()
    }()
}

// MARK: - Skill manifests and registry

public struct AgentSkillManifest: Codable, Equatable, Sendable {
    public let id: String
    public let version: Int
    public let ruleID: String
    public let allowedTools: Set<AgentToolID>
    public let maximumToolCalls: Int

    public init(
        id: String,
        version: Int,
        ruleID: String,
        allowedTools: Set<AgentToolID>,
        maximumToolCalls: Int
    ) {
        self.id = id
        self.version = version
        self.ruleID = ruleID
        self.allowedTools = allowedTools
        self.maximumToolCalls = maximumToolCalls
    }
}

public struct AgentSkillDefinition: Equatable, Sendable {
    public let manifest: AgentSkillManifest
    public let inspectionTool: AgentToolID
    public let actionTool: AgentToolID?

    public init(
        manifest: AgentSkillManifest,
        inspectionTool: AgentToolID,
        actionTool: AgentToolID?
    ) {
        self.manifest = manifest
        self.inspectionTool = inspectionTool
        self.actionTool = actionTool
    }
}

public enum AgentSkillRegistryError: Error, Equatable, Sendable {
    case emptyID
    case duplicateID(String)
    case duplicateRuleID(String)
    case invalidVersion(String)
    case unknownRuleID(String)
    case emptyAllowlist(String)
    case invalidToolCallLimit(String)
    case undeclaredTool(String, AgentToolID)
    case wrongToolKind(String, AgentToolID)
}

public struct AgentSkillRegistry: Sendable {
    private let definitions: [AgentSkillDefinition]

    public init(definitions: [AgentSkillDefinition]) throws {
        var ids: Set<String> = []
        var ruleIDs: Set<String> = []
        let knownRuleIDs: Set<String> = [
            AgentRuleEngine.ruleFatigueID,
            AgentRuleEngine.ruleMoodStreakID,
            AgentRuleEngine.ruleActivityGapID,
        ]
        for definition in definitions {
            let manifest = definition.manifest
            guard !manifest.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AgentSkillRegistryError.emptyID
            }
            guard ids.insert(manifest.id).inserted else {
                throw AgentSkillRegistryError.duplicateID(manifest.id)
            }
            guard ruleIDs.insert(manifest.ruleID).inserted else {
                throw AgentSkillRegistryError.duplicateRuleID(manifest.ruleID)
            }
            guard manifest.version > 0 else {
                throw AgentSkillRegistryError.invalidVersion(manifest.id)
            }
            guard knownRuleIDs.contains(manifest.ruleID) else {
                throw AgentSkillRegistryError.unknownRuleID(manifest.ruleID)
            }
            guard !manifest.allowedTools.isEmpty else {
                throw AgentSkillRegistryError.emptyAllowlist(manifest.id)
            }
            guard (1...AgentSkillRunner.hardToolCallLimit).contains(manifest.maximumToolCalls) else {
                throw AgentSkillRegistryError.invalidToolCallLimit(manifest.id)
            }
            guard manifest.allowedTools.contains(definition.inspectionTool) else {
                throw AgentSkillRegistryError.undeclaredTool(
                    manifest.id, definition.inspectionTool
                )
            }
            guard !definition.inspectionTool.isAction else {
                throw AgentSkillRegistryError.wrongToolKind(
                    manifest.id, definition.inspectionTool
                )
            }
            if let actionTool = definition.actionTool {
                guard manifest.allowedTools.contains(actionTool) else {
                    throw AgentSkillRegistryError.undeclaredTool(manifest.id, actionTool)
                }
                guard actionTool.isAction else {
                    throw AgentSkillRegistryError.wrongToolKind(manifest.id, actionTool)
                }
            }
        }
        self.definitions = definitions
    }

    public var manifests: [AgentSkillManifest] {
        definitions.map(\.manifest)
    }

    public func definition(forRuleID ruleID: String) -> AgentSkillDefinition? {
        definitions.first { $0.manifest.ruleID == ruleID }
    }

    public func definition(forSkillID skillID: String) -> AgentSkillDefinition? {
        definitions.first { $0.manifest.id == skillID }
    }

    public static func builtIn() throws -> AgentSkillRegistry {
        try AgentSkillRegistry(definitions: [
            AgentSkillDefinition(
                manifest: AgentSkillManifest(
                    id: "mini-pi.reminder-fatigue.v1",
                    version: 1,
                    ruleID: AgentRuleEngine.ruleFatigueID,
                    allowedTools: [.inspectReminderFatigue, .openProfile],
                    maximumToolCalls: 2
                ),
                inspectionTool: .inspectReminderFatigue,
                actionTool: .openProfile
            ),
            AgentSkillDefinition(
                manifest: AgentSkillManifest(
                    id: "mini-pi.mood-streak.v1",
                    version: 1,
                    ruleID: AgentRuleEngine.ruleMoodStreakID,
                    allowedTools: [.inspectMoodStreak, .prefillMoodQuestion],
                    maximumToolCalls: 2
                ),
                inspectionTool: .inspectMoodStreak,
                actionTool: .prefillMoodQuestion
            ),
            AgentSkillDefinition(
                manifest: AgentSkillManifest(
                    id: "mini-pi.activity-gap.v1",
                    version: 1,
                    ruleID: AgentRuleEngine.ruleActivityGapID,
                    allowedTools: [.inspectActivityGap, .openWorkout],
                    maximumToolCalls: 2
                ),
                inspectionTool: .inspectActivityGap,
                actionTool: .openWorkout
            ),
        ])
    }

    public static func builtInDefinition(forRuleID ruleID: String) -> AgentSkillDefinition? {
        try? builtIn().definition(forRuleID: ruleID)
    }
}

// MARK: - Audit

public enum AgentToolAuditStatus: String, Codable, Equatable, Sendable {
    case succeeded
    case deniedNotAllowed
    case deniedUnavailable
    case deniedStepLimit
    case deniedUnknownSkill
}

public struct AgentToolAuditEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let skillID: String
    public let toolID: AgentToolID
    public let status: AgentToolAuditStatus
    public let evidenceRefs: [String]
    public let occurredAt: Date

    public init(
        id: UUID = UUID(),
        skillID: String,
        toolID: AgentToolID,
        status: AgentToolAuditStatus,
        evidenceRefs: [String] = [],
        occurredAt: Date = Date()
    ) {
        self.id = id
        self.skillID = skillID
        self.toolID = toolID
        self.status = status
        self.evidenceRefs = evidenceRefs
        self.occurredAt = occurredAt
    }
}

public struct AgentToolAuditLog: Codable, Equatable, Sendable {
    public static let entryLimit = 400
    public static let retentionDays = 30

    public private(set) var entries: [AgentToolAuditEntry]

    public init(entries: [AgentToolAuditEntry] = []) {
        self.entries = entries.sorted { $0.occurredAt < $1.occurredAt }
    }

    public mutating func record(
        _ entry: AgentToolAuditEntry,
        now: Date = Date()
    ) {
        entries.append(entry)
        entries.sort { $0.occurredAt < $1.occurredAt }
        let cutoff = now.addingTimeInterval(
            -TimeInterval(Self.retentionDays) * 24 * 60 * 60
        )
        entries.removeAll { $0.occurredAt < cutoff }
        if entries.count > Self.entryLimit {
            entries.removeFirst(entries.count - Self.entryLimit)
        }
    }

    public mutating func record(
        contentsOf newEntries: [AgentToolAuditEntry],
        now: Date = Date()
    ) {
        for entry in newEntries {
            record(entry, now: now)
        }
    }
}

// MARK: - Bounded runner

public enum AgentSkillRunner {
    public static let hardToolCallLimit = 3

    public struct ExecutionOutput: Equatable, Sendable {
        public let results: [AgentToolResult]
        public let auditEntries: [AgentToolAuditEntry]
    }

    public struct SkillsOutput: Equatable, Sendable {
        public let candidates: [AgentInsightCandidate]
        public let auditEntries: [AgentToolAuditEntry]
    }

    public static func execute(
        calls: [AgentToolCall],
        definition: AgentSkillDefinition,
        context: AgentRuleContext,
        toolRegistry: AgentToolRegistry,
        now: Date? = nil
    ) -> ExecutionOutput {
        let timestamp = now ?? context.now
        let limit = min(
            definition.manifest.maximumToolCalls,
            hardToolCallLimit
        )
        var results: [AgentToolResult] = []
        var audit: [AgentToolAuditEntry] = []

        for (index, call) in calls.enumerated() {
            guard index < limit else {
                audit.append(
                    AgentToolAuditEntry(
                        skillID: definition.manifest.id,
                        toolID: call.toolID,
                        status: .deniedStepLimit,
                        occurredAt: timestamp
                    )
                )
                break
            }
            guard definition.manifest.allowedTools.contains(call.toolID) else {
                audit.append(
                    AgentToolAuditEntry(
                        skillID: definition.manifest.id,
                        toolID: call.toolID,
                        status: .deniedNotAllowed,
                        occurredAt: timestamp
                    )
                )
                continue
            }
            guard let result = toolRegistry.execute(call, context: context) else {
                audit.append(
                    AgentToolAuditEntry(
                        skillID: definition.manifest.id,
                        toolID: call.toolID,
                        status: .deniedUnavailable,
                        occurredAt: timestamp
                    )
                )
                continue
            }
            results.append(result)
            audit.append(
                AgentToolAuditEntry(
                    skillID: definition.manifest.id,
                    toolID: call.toolID,
                    status: .succeeded,
                    evidenceRefs: result.candidate?.evidenceRefs ?? [],
                    occurredAt: timestamp
                )
            )
        }
        return ExecutionOutput(results: results, auditEntries: audit)
    }

    public static func runBuiltInSkills(
        context: AgentRuleContext,
        toolRegistry: AgentToolRegistry = .builtIn
    ) throws -> SkillsOutput {
        let skillRegistry = try AgentSkillRegistry.builtIn()
        var candidates: [AgentInsightCandidate] = []
        var audit: [AgentToolAuditEntry] = []
        for manifest in skillRegistry.manifests {
            guard let definition = skillRegistry.definition(forSkillID: manifest.id) else {
                continue
            }
            let outcome = execute(
                calls: [AgentToolCall(toolID: definition.inspectionTool)],
                definition: definition,
                context: context,
                toolRegistry: toolRegistry,
                now: context.now
            )
            audit.append(contentsOf: outcome.auditEntries)
            if let candidate = outcome.results.compactMap(\.candidate).first {
                candidates.append(
                    candidate.withSkillProvenance(
                        skillID: manifest.id,
                        actionToolCall: definition.actionTool.map {
                            AgentToolCall(toolID: $0)
                        }
                    )
                )
            }
        }
        return SkillsOutput(candidates: candidates, auditEntries: audit)
    }
}

public enum AgentActionToolResolver {
    public struct Outcome: Equatable, Sendable {
        public let effect: AgentActionToolEffect?
        public let auditEntry: AgentToolAuditEntry
    }

    public static func resolve(
        _ call: AgentToolCall,
        skillID: String,
        skillRegistry: AgentSkillRegistry,
        toolRegistry: AgentToolRegistry = .builtIn,
        now: Date = Date()
    ) -> Outcome {
        guard let definition = skillRegistry.definition(forSkillID: skillID) else {
            return Outcome(
                effect: nil,
                auditEntry: AgentToolAuditEntry(
                    skillID: skillID,
                    toolID: call.toolID,
                    status: .deniedUnknownSkill,
                    occurredAt: now
                )
            )
        }
        guard definition.manifest.allowedTools.contains(call.toolID), call.toolID.isAction else {
            return Outcome(
                effect: nil,
                auditEntry: AgentToolAuditEntry(
                    skillID: skillID,
                    toolID: call.toolID,
                    status: .deniedNotAllowed,
                    occurredAt: now
                )
            )
        }
        guard let result = toolRegistry.execute(call, context: nil),
              let effect = result.actionEffect else {
            return Outcome(
                effect: nil,
                auditEntry: AgentToolAuditEntry(
                    skillID: skillID,
                    toolID: call.toolID,
                    status: .deniedUnavailable,
                    occurredAt: now
                )
            )
        }
        return Outcome(
            effect: effect,
            auditEntry: AgentToolAuditEntry(
                skillID: skillID,
                toolID: call.toolID,
                status: .succeeded,
                occurredAt: now
            )
        )
    }
}
