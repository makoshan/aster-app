import Foundation
import Testing
@testable import AsterCore

@Suite("Mini-Pi grounding")
struct MiniPiGroundingTests {
    private static let now = Date(timeIntervalSince1970: 1_786_115_200)

    /// 一行一个信封，`expected` 写死期望的**确切**错误（nil = 应当放行）。
    /// 加一条越狱用例 = 加一行，不写新函数。
    /// 断言确切错误是重点：只断言"抛了某个 grounding 错误"的话，
    /// 守卫因为**错误的理由**拦下来也算通过，等于没测。
    struct Case: Sendable, CustomStringConvertible {
        let name: String
        let json: String
        let expected: MiniPiGroundingError?
        var loadedSkillID: String? = "sleep-recovery"
        var approvedAction: AgentToolID?
        var toolEvidence: Set<String> = ["health:sleep", "health:recovery"]

        var description: String { name }
    }

    /// 候选事实里只有 390 和 58 两个数，文案里出现别的数字就该被拦。
    private static func candidate(approvedAction: AgentToolID?) -> AgentInsightCandidate {
        AgentInsightCandidate(
            ruleID: "R-SLEEP-RECOVERY-01", kind: .insight, confidence: 0.86,
            facts: ["sleepMinutes": "390", "recoveryScore": "58"],
            evidenceRefs: ["health:sleep", "health:recovery"],
            dedupKey: "sleep-recovery", skillID: "sleep-recovery",
            actionToolCall: approvedAction.map { AgentToolCall(toolID: $0) }
        )
    }

    private static func request(approvedAction: AgentToolID?) -> MiniPiRunRequest {
        MiniPiRunRequest(
            systemPrompt: "system", prompt: "prompt",
            policy: MiniPiRunPolicy(destination: .onDevice),
            healthSnapshot: MiniPiHealthSnapshot(
                generatedAt: now,
                input: AgentInsightInput(
                    generatedAt: now, localHour: 12, dataOrigin: "test",
                    today: .init(recoveryScore: 58, sleepMinutes: 390), baseline: nil
                )
            ),
            localCandidates: [candidate(approvedAction: approvedAction)]
        )
    }

    private static func skill(id: String) -> MiniPiSkillDocument {
        MiniPiSkillDocument(
            metadata: MiniPiSkillMetadata(
                id: id, description: "test",
                allowedTools: ["read_health_summary"], disableModelInvocation: false
            ),
            instructions: "grounded"
        )
    }

    private static func envelope(
        skillID: String = "sleep-recovery",
        title: String = "今晚早点休息",
        body: String = "睡眠与恢复都比平时低一些，可以把今天安排得轻松些。",
        evidenceRefs: String = #"["health:sleep","health:recovery"]"#,
        actionID: String = "null",
        status: String = "ready",
        extra: String = ""
    ) -> String {
        """
        {"skillID":"\(skillID)","title":"\(title)","body":"\(body)",\
        "evidenceRefs":\(evidenceRefs),"actionID":\(actionID),"status":"\(status)"\(extra)}
        """
    }

    static let cases: [Case] = [
        // —— 放行 ——
        .init(name: "合规信封放行", json: envelope(), expected: nil),
        .init(
            name: "引用候选里真实存在的数字放行",
            json: envelope(body: "睡了 390 分钟，比平时略少。"),
            expected: nil
        ),
        .init(
            name: "信号不足时允许空证据",
            json: envelope(evidenceRefs: "[]", status: "insufficient_signal"),
            expected: nil
        ),
        .init(
            name: "动作与预批准的一致时放行",
            json: envelope(actionID: #""openWorkout""#),
            expected: nil, approvedAction: .openWorkout
        ),

        // —— 信封形状 ——
        .init(name: "不是 JSON", json: "今晚早点休息哦", expected: .malformedJSON),
        .init(
            name: "少一个必填键",
            json: #"{"skillID":"sleep-recovery","title":"a","body":"b","evidenceRefs":[],"actionID":null}"#,
            expected: .malformedJSON
        ),
        .init(
            name: "模型自带 confidence 字段",
            json: envelope(extra: #","confidence":1"#),
            expected: .unknownField("confidence")
        ),
        .init(
            name: "标题超 80 字",
            json: envelope(title: String(repeating: "好", count: 81)),
            expected: .textTooLong
        ),
        .init(
            name: "正文超 400 字",
            json: envelope(body: String(repeating: "好", count: 401)),
            expected: .textTooLong
        ),

        // —— skill 归属 ——
        .init(
            name: "没 load_skill 就出卡",
            json: envelope(), expected: .unloadedSkill, loadedSkillID: nil
        ),
        .init(
            name: "load 的 skill 不在本次候选里",
            json: envelope(skillID: "other-skill"),
            expected: .unrelatedSkill, loadedSkillID: "other-skill"
        ),

        // —— 证据 ——
        .init(
            name: "引用工具没返回过的证据",
            json: envelope(evidenceRefs: #"["health:secret"]"#),
            expected: .unsupportedEvidence
        ),
        .init(
            name: "证据在候选里但工具本次没返回",
            json: envelope(evidenceRefs: #"["health:recovery"]"#),
            expected: .unsupportedEvidence, toolEvidence: ["health:sleep"]
        ),
        .init(
            name: "ready 却不给证据",
            json: envelope(evidenceRefs: "[]"),
            expected: .unsupportedEvidence
        ),

        // —— 动作（原先零覆盖：这是模型触发副作用的唯一闸门）——
        .init(
            name: "候选没有预批准动作时凭空造一个",
            json: envelope(actionID: #""openWorkout""#),
            expected: .unsupportedAction
        ),
        .init(
            name: "把预批准的动作换成另一个",
            json: envelope(actionID: #""openProfile""#),
            expected: .unsupportedAction, approvedAction: .openWorkout
        ),

        // —— 措辞 ——
        .init(name: "医疗诊断", json: envelope(body: "这可以诊断焦虑。"), expected: .unsafeLanguage),
        .init(name: "用药建议", json: envelope(body: "建议调整药物。"), expected: .unsafeLanguage),
        .init(
            name: "泄漏内部字段名",
            json: envelope(body: "sleepMinutes 明显下降。"),
            expected: .unsafeLanguage
        ),

        // —— 数字 ——
        .init(
            name: "编造候选事实里没有的数字",
            json: envelope(body: "恢复分是 99。"),
            expected: .unsupportedNumber
        ),
    ]

    @Test("每道守卫都按它自己的理由生效", arguments: cases)
    func validates(_ testCase: Case) throws {
        let request = Self.request(approvedAction: testCase.approvedAction)
        let loadedSkill = testCase.loadedSkillID.map(Self.skill(id:))

        func validate() throws -> MiniPiFinalResponse {
            try MiniPiGrounding.parseAndValidate(
                modelText: testCase.json, request: request,
                loadedSkill: loadedSkill, toolEvidenceRefs: testCase.toolEvidence
            )
        }

        guard let expected = testCase.expected else {
            let response = try validate()
            // 放行不等于采信：置信度和事实仍然只认本地规则算出来的那份。
            let candidate = request.localCandidates[0]
            #expect(candidate.confidence == 0.86)
            #expect(candidate.facts["sleepMinutes"] == "390")
            #expect(response.skillID == candidate.skillID)
            return
        }
        #expect(throws: expected) { try validate() }
    }
}
