import Foundation
import Testing
@testable import AsterCore

@Suite("Native Mini-Pi agent loop")
struct MiniPiAgentLoopTests {
    private actor ScriptedModel: MiniPiModelClient {
        var responses: [Result<MiniPiAssistantResponse, Error>]
        var received: [[MiniPiMessage]] = []

        init(_ responses: [Result<MiniPiAssistantResponse, Error>]) {
            self.responses = responses
        }

        func complete(
            messages: [MiniPiMessage],
            tools: [MiniPiToolDefinition],
            signal: MiniPiCancellationSignal
        ) async throws -> MiniPiAssistantResponse {
            received.append(messages)
            guard !responses.isEmpty else { throw MiniPiModelError.invalidResponse }
            return try responses.removeFirst().get()
        }

        func messageBatches() -> [[MiniPiMessage]] { received }
    }

    private let now = Date(timeIntervalSince1970: 1_786_115_200)

    private var candidate: AgentInsightCandidate {
        AgentInsightCandidate(
            ruleID: "R-SLEEP-RECOVERY-01", kind: .insight, confidence: 0.86,
            facts: ["sleepMinutes": "390", "recoveryScore": "58"],
            evidenceRefs: ["health:sleep", "health:recovery"],
            dedupKey: "sleep-recovery", skillID: "sleep-recovery"
        )
    }

    private func request(grants: Set<MiniPiHealthField> = [.sleepMinutes, .recoveryScore]) -> MiniPiRunRequest {
        let input = AgentInsightInput(
            generatedAt: now, localHour: 12, dataOrigin: "test",
            today: .init(recoveryScore: 58, sleepMinutes: 390), baseline: nil
        )
        return MiniPiRunRequest(
            systemPrompt: "Use metadata, then load exactly one Skill.",
            prompt: "Compose the selected local candidate.",
            policy: MiniPiRunPolicy(
                destination: .cloud(providerLabel: "Test"), grantedFields: grants
            ),
            healthSnapshot: MiniPiHealthSnapshot(
                generatedAt: now, input: input,
                evidenceRefsByField: [
                    .sleepMinutes: ["health:sleep"],
                    .recoveryScore: ["health:recovery"],
                ]
            ),
            localCandidates: [candidate]
        )
    }

    private var tools: MiniPiHealthToolRegistry {
        let catalog = try? MiniPiSkillCatalog(source: BundledMiniPiSkillSource())
        return MiniPiHealthToolRegistry(skills: catalog)
    }

    @Test("model loads a Skill, reads data, and finishes across three distinct turns")
    func canonicalThreeTurnFlow() async throws {
        let load = MiniPiToolCall(
            id: "load-1", name: "load_skill",
            arguments: ["id": .string("sleep-recovery")]
        )
        let read = MiniPiToolCall(
            id: "read-1", name: "read_health_summary",
            arguments: ["fields": .array([.string("sleepMinutes"), .string("recoveryScore")])]
        )
        let final = #"{"skillID":"sleep-recovery","title":"今晚早点休息","body":"睡眠与恢复都比平时低一些，可以把今天安排得轻松些。","evidenceRefs":["health:sleep","health:recovery"],"actionID":null,"status":"ready"}"#
        let model = ScriptedModel([
            .success(.init(text: nil, toolCalls: [load])),
            .success(.init(text: nil, toolCalls: [read])),
            .success(.init(text: final, toolCalls: [])),
        ])

        let result = await MiniPiAgentLoop.run(request(), model: model, tools: tools)
        #expect(result.outcome == .modelCard)
        #expect(result.turnCount == 3)
        #expect(result.toolCallCount == 2)
        #expect(result.events.map(\.kind) == [
            .agentStarted, .turnStarted, .assistantCompleted,
            .toolStarted, .toolCompleted, .turnCompleted,
            .turnStarted, .assistantCompleted, .toolStarted,
            .toolCompleted, .turnCompleted, .turnStarted,
            .assistantCompleted, .turnCompleted, .agentCompleted,
        ])
        let batches = await model.messageBatches()
        #expect(batches.count == 3)
        #expect(batches[1].contains { if case .toolResult = $0 { true } else { false } })
        #expect(batches[2].filter { if case .toolResult = $0 { true } else { false } }.count == 2)
    }

    @Test("denied field grant falls back without leaking a tool value")
    func grantDenialFallsBack() async {
        let load = MiniPiToolCall(id: "load", name: "load_skill", arguments: ["id": .string("sleep-recovery")])
        let broadRead = MiniPiToolCall(
            id: "read", name: "read_health_summary",
            arguments: ["fields": .array([.string("sleepMinutes"), .string("recoveryScore")])]
        )
        let model = ScriptedModel([
            .success(.init(text: nil, toolCalls: [load])),
            .success(.init(text: nil, toolCalls: [broadRead])),
        ])
        let result = await MiniPiAgentLoop.run(
            request(grants: [.sleepMinutes]), model: model, tools: tools
        )
        #expect(result.outcome == .localFallback)
        #expect(result.fallbackReason == .grantDenied)
        #expect(result.events.count { $0.kind == .agentCompleted } == 1)
    }

    @Test("duplicate call IDs and provider failures terminate once")
    func stopConditions() async {
        let duplicate = MiniPiToolCall(id: "same", name: "load_skill", arguments: ["id": .string("sleep-recovery")])
        let model = ScriptedModel([
            .success(.init(text: nil, toolCalls: [duplicate])),
            .success(.init(text: nil, toolCalls: [duplicate])),
        ])
        let duplicateResult = await MiniPiAgentLoop.run(request(), model: model, tools: tools)
        #expect(duplicateResult.fallbackReason == .invalidModelOutput)
        #expect(duplicateResult.events.count { $0.kind == .agentCompleted } == 1)

        let failing = ScriptedModel([.failure(MiniPiModelError.providerUnsupported)])
        let providerResult = await MiniPiAgentLoop.run(request(), model: failing, tools: tools)
        #expect(providerResult.fallbackReason == .providerUnsupported)
        #expect(providerResult.events.count { $0.kind == .agentCompleted } == 1)
    }

    @Test("cancellation and an expired background deadline preserve local fallback")
    func cancellationAndDeadline() async {
        let neverCalled = ScriptedModel([.failure(MiniPiModelError.invalidResponse)])
        let cancelled = await MiniPiAgentLoop.run(
            request(), model: neverCalled, tools: tools,
            signal: MiniPiCancellationSignal { true }
        )
        #expect(cancelled.fallbackReason == .cancelled)
        #expect(cancelled.turnCount == 0)

        let base = request()
        let expiredRequest = MiniPiRunRequest(
            id: base.id, systemPrompt: base.systemPrompt, prompt: base.prompt,
            policy: MiniPiRunPolicy(
                destination: base.policy.destination,
                grantedFields: base.policy.grantedFields,
                deadline: Date(timeIntervalSinceNow: -1)
            ),
            healthSnapshot: base.healthSnapshot,
            localCandidates: base.localCandidates
        )
        let expired = await MiniPiAgentLoop.run(expiredRequest, model: neverCalled, tools: tools)
        #expect(expired.fallbackReason == .backgroundExpired)
        #expect(expired.events.count { $0.kind == .agentCompleted } == 1)
    }
}
