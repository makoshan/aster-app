import Foundation
import Testing
@testable import AsterCore

@Suite("Daily insight decoding")
struct InsightResponseDecodingTests {
    @Test("旧后端只有 title/body/evidence 时仍能解码")
    func decodesLegacyPayload() throws {
        let json = Data("""
        {"title":"今日 Agent 建议","body":"昨晚睡眠约 7 小时。","evidence":["睡眠"]}
        """.utf8)
        let response = try JSONDecoder().decode(DailyInsightResponse.self, from: json)
        #expect(response.title == "今日 Agent 建议")
        #expect(response.findings.isEmpty)
        #expect(response.actions.isEmpty)
    }

    @Test("新后端的三段式结构完整解码")
    func decodesStructuredPayload() throws {
        let json = Data("""
        {
          "title": "今日 Agent 建议",
          "body": "昨晚睡眠约 7 小时 56 分钟，达到参考区间。但目前步数仅 2,800；建议午后安排 15 分钟轻量散步。",
          "evidence": ["睡眠", "步数"],
          "findings": [
            {"title": "睡眠达标", "detail": "昨晚睡眠约 7 小时 56 分钟，处于 7–9 小时参考区间。"},
            {"title": "活动量偏低", "detail": "到目前为止走了 2,800 步。"}
          ],
          "actions": [
            {"title": "午后安排 15 分钟轻量散步", "detail": "拆成两段也可以。"},
            {"title": "只有标题的动作"}
          ]
        }
        """.utf8)
        let response = try JSONDecoder().decode(DailyInsightResponse.self, from: json)
        #expect(response.findings.count == 2)
        #expect(response.findings[0].detail.contains("7 小时 56 分钟"))
        #expect(response.actions.count == 2)
        #expect(response.actions[1].detail == nil)
    }
}

@Suite("Google Health refresh policy")
struct GoogleHealthRefreshPolicyTests {
    private let policy = GoogleHealthRefreshPolicy(
        successInterval: 60 * 60,
        retryInterval: 15 * 60
    )
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    @Test("首次连接后没有同步记录时立即刷新")
    func refreshesWithoutHistory() {
        #expect(policy.shouldRefresh(lastSuccessfulAt: nil, lastAttemptAt: nil, now: now))
    }

    @Test("成功同步满一小时后才再次刷新")
    func waitsOneHourAfterSuccess() {
        #expect(!policy.shouldRefresh(
            lastSuccessfulAt: now.addingTimeInterval(-(60 * 60 - 1)),
            lastAttemptAt: now.addingTimeInterval(-(60 * 60 - 1)),
            now: now
        ))
        #expect(policy.shouldRefresh(
            lastSuccessfulAt: now.addingTimeInterval(-60 * 60),
            lastAttemptAt: now.addingTimeInterval(-60 * 60),
            now: now
        ))
    }

    @Test("失败后十五分钟内不重复请求")
    func backsOffAfterFailure() {
        #expect(!policy.shouldRefresh(
            lastSuccessfulAt: now.addingTimeInterval(-2 * 60 * 60),
            lastAttemptAt: now.addingTimeInterval(-(15 * 60 - 1)),
            now: now
        ))
        #expect(policy.shouldRefresh(
            lastSuccessfulAt: now.addingTimeInterval(-2 * 60 * 60),
            lastAttemptAt: now.addingTimeInterval(-15 * 60),
            now: now
        ))
    }
}
