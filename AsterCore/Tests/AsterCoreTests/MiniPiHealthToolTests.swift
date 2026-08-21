import Foundation
import Testing
@testable import AsterCore

@Suite("Mini-Pi health tools")
struct MiniPiHealthToolTests {
    private var now: Date { Date(timeIntervalSince1970: 1_786_115_200) }

    private var snapshot: MiniPiHealthSnapshot {
        let input = AgentInsightInput(
            generatedAt: now,
            localHour: 12,
            dataOrigin: "appleHealth",
            today: .init(
                recoveryScore: 58, sleepMinutes: 390,
                hrvMilliseconds: 42, restingHeartRate: 62,
                steps: 5_200, respiratoryRate: 14.5
            ),
            baseline: .init(
                days: 7, sleepMinutes: 430, hrvMilliseconds: 51,
                restingHeartRate: 56, steps: 7_000, respiratoryRate: 14
            )
        )
        return MiniPiHealthSnapshot(
            generatedAt: now,
            input: input,
            evidenceRefsByField: [
                .sleepMinutes: ["health:sleep"],
                .recoveryScore: ["health:recovery"],
                .hrvMilliseconds: ["health:hrv"],
            ]
        )
    }

    private var skill: MiniPiSkillDocument {
        MiniPiSkillDocument(
            metadata: MiniPiSkillMetadata(
                id: "sleep-recovery", description: "test",
                allowedTools: ["read_health_summary", "compare_health_baseline"],
                disableModelInvocation: false
            ),
            instructions: "Stay grounded."
        )
    }

    @Test("cloud reads return only fields granted for this run")
    func cloudGrantIsFieldLevel() async {
        let result = await MiniPiHealthToolRegistry().execute(
            call: MiniPiToolCall(
                id: "c1", name: "read_health_summary",
                arguments: ["fields": .array([.string("sleepMinutes"), .string("hrvMilliseconds")])]
            ),
            snapshot: snapshot,
            policy: MiniPiRunPolicy(
                destination: .cloud(providerLabel: "Test"),
                grantedFields: [.sleepMinutes]
            ),
            loadedSkill: skill
        )
        #expect(result.isError)
        #expect(result.content == .object(["code": .string("grant_required")]))
        #expect(result.evidenceRefs.isEmpty)
    }

    @Test("on-device tools need no cloud grant")
    func localReadIsAllowed() async {
        let result = await MiniPiHealthToolRegistry().execute(
            call: MiniPiToolCall(
                id: "c1", name: "read_health_summary",
                arguments: ["fields": .array([.string("sleepMinutes")])]
            ),
            snapshot: snapshot,
            policy: MiniPiRunPolicy(destination: .onDevice),
            loadedSkill: skill
        )
        #expect(!result.isError)
        #expect(result.content == .object(["sleepMinutes": .number(390)]))
        #expect(result.evidenceRefs == ["health:sleep"])
    }

    @Test("unknown arguments and undeclared tools fail closed")
    func argumentAndAllowlistValidation() async {
        let registry = MiniPiHealthToolRegistry()
        let malformed = await registry.execute(
            call: MiniPiToolCall(
                id: "c1", name: "read_health_summary",
                arguments: ["fields": .array([.string("sleepMinutes")]), "all": .bool(true)]
            ),
            snapshot: snapshot,
            policy: MiniPiRunPolicy(destination: .onDevice),
            loadedSkill: skill
        )
        #expect(malformed.isError)
        #expect(malformed.content == .object(["code": .string("invalid_arguments")]))

        let undeclared = await registry.execute(
            call: MiniPiToolCall(id: "c2", name: "read_recent_mood"),
            snapshot: snapshot,
            policy: MiniPiRunPolicy(destination: .onDevice),
            loadedSkill: skill
        )
        #expect(undeclared.content == .object(["code": .string("tool_not_allowed")]))
    }

    @Test("the tool surface has no shell, arbitrary URL, credential, or direct HealthKit access")
    func registryIsClosed() {
        let names = Set(MiniPiHealthToolRegistry().definitions.map(\.name))
        #expect(names == MiniPiSkillCatalog.knownToolNames)
        #expect(names.isDisjoint(with: ["shell", "http", "filesystem", "healthkit", "credential"]))
    }
}
