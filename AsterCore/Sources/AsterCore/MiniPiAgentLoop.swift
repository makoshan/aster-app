import Foundation

public enum MiniPiModelError: Error, Equatable, Sendable {
    case providerUnsupported
    case responseTooLarge
    case invalidResponse
}

private actor MiniPiEventCollector {
    private var values: [MiniPiEvent] = []
    func append(_ event: MiniPiEvent) { values.append(event) }
    func all() -> [MiniPiEvent] { values }
}

public enum MiniPiAgentLoop {
    public static func run(
        _ request: MiniPiRunRequest,
        model: any MiniPiModelClient,
        tools: MiniPiHealthToolRegistry,
        signal: MiniPiCancellationSignal = .active,
        eventSink: @Sendable (MiniPiEvent) async -> Void = { _ in }
    ) async -> MiniPiRunResult {
        let collector = MiniPiEventCollector()
        await emit(.agentStarted, request: request, collector: collector, sink: eventSink)
        guard !request.localCandidates.isEmpty else {
            return await finish(
                request: request, outcome: .noCandidate, reason: .insufficientSignal,
                turns: 0, calls: 0, response: nil, collector: collector, sink: eventSink
            )
        }

        var messages: [MiniPiMessage] = [
            .system(request.systemPrompt), .user(request.prompt),
        ]
        var loadedSkill: MiniPiSkillDocument?
        var evidenceRefs: Set<String> = []
        var seenCallIDs: Set<String> = []
        var toolCallCount = 0

        for turn in 1...MiniPiRunPolicy.maximumTurns {
            if signal.isCancelled() || Task.isCancelled {
                return await finish(request: request, outcome: .localFallback, reason: .cancelled, turns: turn - 1, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
            }
            if expired(request.policy) {
                return await finish(request: request, outcome: .localFallback, reason: .backgroundExpired, turns: turn - 1, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
            }
            await emit(.turnStarted, request: request, turn: turn, collector: collector, sink: eventSink)

            let assistant: MiniPiAssistantResponse
            do {
                assistant = try await model.complete(messages: messages, tools: tools.definitions, signal: signal)
            } catch let error as MiniPiModelError {
                let reason: MiniPiFallbackReason = error == .providerUnsupported ? .providerUnsupported : .providerFailure
                return await finish(request: request, outcome: .localFallback, reason: reason, turns: turn, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
            } catch is CancellationError {
                return await finish(request: request, outcome: .localFallback, reason: .cancelled, turns: turn, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
            } catch {
                return await finish(request: request, outcome: .localFallback, reason: .providerFailure, turns: turn, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
            }
            await emit(.assistantCompleted, request: request, turn: turn, collector: collector, sink: eventSink)
            messages.append(.assistant(text: assistant.text, toolCalls: assistant.toolCalls))

            if assistant.toolCalls.isEmpty {
                guard let text = assistant.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                    return await finish(request: request, outcome: .localFallback, reason: .invalidModelOutput, turns: turn, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
                }
                do {
                    let response = try MiniPiGrounding.parseAndValidate(
                        modelText: text, request: request, loadedSkill: loadedSkill,
                        toolEvidenceRefs: evidenceRefs
                    )
                    await emit(.turnCompleted, request: request, turn: turn, collector: collector, sink: eventSink)
                    return await finish(request: request, outcome: .modelCard, reason: nil, turns: turn, calls: toolCallCount, response: response, collector: collector, sink: eventSink)
                } catch {
                    return await finish(request: request, outcome: .localFallback, reason: .invalidModelOutput, turns: turn, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
                }
            }

            for call in assistant.toolCalls {
                guard seenCallIDs.insert(call.id).inserted else {
                    return await finish(request: request, outcome: .localFallback, reason: .invalidModelOutput, turns: turn, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
                }
                guard toolCallCount < MiniPiRunPolicy.maximumToolCalls else {
                    return await finish(request: request, outcome: .localFallback, reason: .toolCallLimit, turns: turn, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
                }
                if signal.isCancelled() || Task.isCancelled {
                    return await finish(request: request, outcome: .localFallback, reason: .cancelled, turns: turn, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
                }
                if expired(request.policy) {
                    return await finish(request: request, outcome: .localFallback, reason: .backgroundExpired, turns: turn, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
                }
                if call.name == "load_skill" {
                    guard case let .string(id)? = call.arguments["id"],
                          request.localCandidates.contains(where: { MiniPiGrounding.compatibleSkillID($0.skillID) == id }) else {
                        return await finish(request: request, outcome: .localFallback, reason: .invalidModelOutput, turns: turn, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
                    }
                }
                toolCallCount += 1
                await emit(
                    .toolStarted, request: request, turn: turn, callID: call.id,
                    toolName: call.name, collector: collector, sink: eventSink
                )
                let result = await tools.execute(
                    call: call, snapshot: request.healthSnapshot,
                    policy: request.policy, loadedSkill: loadedSkill
                )
                await emit(.toolCompleted, request: request, turn: turn, callID: call.id, collector: collector, sink: eventSink)
                messages.append(.toolResult(result))
                evidenceRefs.formUnion(result.evidenceRefs)
                if call.name == "load_skill", !result.isError,
                   case let .string(id)? = call.arguments["id"] {
                    loadedSkill = tools.skillDocument(id: id)
                }
                if result.isError {
                    let reason: MiniPiFallbackReason = result.content == .object(["code": .string("grant_required")]) ? .grantDenied : .invalidModelOutput
                    return await finish(request: request, outcome: .localFallback, reason: reason, turns: turn, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
                }
            }
            await emit(.turnCompleted, request: request, turn: turn, collector: collector, sink: eventSink)
            if turn == MiniPiRunPolicy.maximumTurns {
                return await finish(request: request, outcome: .localFallback, reason: .turnLimit, turns: turn, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
            }
        }
        return await finish(request: request, outcome: .localFallback, reason: .turnLimit, turns: MiniPiRunPolicy.maximumTurns, calls: toolCallCount, response: nil, collector: collector, sink: eventSink)
    }

    private static func expired(_ policy: MiniPiRunPolicy) -> Bool {
        policy.deadline.map { Date() >= $0 } ?? false
    }

    private static func emit(
        _ kind: MiniPiEventKind,
        request: MiniPiRunRequest,
        turn: Int? = nil,
        callID: String? = nil,
        toolName: String? = nil,
        collector: MiniPiEventCollector,
        sink: @Sendable (MiniPiEvent) async -> Void
    ) async {
        let event = MiniPiEvent(
            runID: request.id, kind: kind, turnIndex: turn, callID: callID,
            toolName: toolName
        )
        await collector.append(event)
        await sink(event)
    }

    private static func finish(
        request: MiniPiRunRequest,
        outcome: MiniPiRunOutcome,
        reason: MiniPiFallbackReason?,
        turns: Int,
        calls: Int,
        response: MiniPiFinalResponse?,
        collector: MiniPiEventCollector,
        sink: @Sendable (MiniPiEvent) async -> Void
    ) async -> MiniPiRunResult {
        if outcome != .modelCard {
            await emit(.fallbackSelected, request: request, collector: collector, sink: sink)
        }
        await emit(.agentCompleted, request: request, collector: collector, sink: sink)
        return MiniPiRunResult(
            runID: request.id, outcome: outcome, finalResponse: response,
            fallbackReason: reason, turnCount: turns, toolCallCount: calls,
            events: await collector.all()
        )
    }
}
