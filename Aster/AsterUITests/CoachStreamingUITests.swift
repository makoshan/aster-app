import XCTest

/// Coach 流式回复的端到端验收。
///
/// 关键取舍：**不断言回复内容**。LLM 说什么不可预测，断言内容的测试只会变成
/// 定期修断言的负担。这里只断言两件确定的事：用户自己发的消息回显进了转录区，
/// 以及之后出现了「服务端有推进」的任意一种气泡。
///
/// 默认跳过（需要真实 provider 凭据）。用 `scripts/run_coach_e2e.sh` 跑，
/// 那个脚本会在 xcodebuild 退出码 0 之后额外确认这条测试**没有被 skip** ——
/// XCTSkip 也是 exit 0，只看退出码会把「根本没跑」报成「通过」。
final class CoachStreamingUITests: XCTestCase {
    private enum E2E {
        static let enabledEnv = "ASTER_E2E_COACH_ENABLED"
        static let promptEnv = "ASTER_E2E_COACH_PROMPT"
        static let configPathEnv = "ASTER_E2E_CONFIG_PATH"
        static let defaultConfigPath = NSTemporaryDirectory() + "aster_coach_e2e_config.env"
        static let responseTimeout: TimeInterval = 45
    }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testCoachStreamsAReplyAfterSendingAPrompt() throws {
        let environment = mergedE2EEnvironment()
        try XCTSkipUnless(
            environment[E2E.enabledEnv] == "1",
            "Coach E2E 未启用：设 \(E2E.enabledEnv)=1（见 scripts/run_coach_e2e.sh）"
        )
        let prompt = environment[E2E.promptEnv] ?? "用一句话说说我今天的状态"

        let app = XCUIApplication()
        app.launchEnvironment = environment
        app.launch()

        let coachTab = app.buttons["rootTab_coach"]
        XCTAssertTrue(coachTab.waitForExistence(timeout: 20), "找不到 Coach tab")
        coachTab.tap()

        let field = app.textFields["coachPromptField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "找不到输入框")
        field.tap()
        field.typeText(prompt)

        let send = app.buttons["coachSendButton"]
        XCTAssertTrue(waitForEnabled(send, timeout: 10), "发送按钮一直不可用")
        send.tap()

        // 确定的那一半：用户消息一定会回显。
        let echo = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@", prompt)
        ).firstMatch
        XCTAssertTrue(echo.waitForExistence(timeout: 15), "用户消息没有回显进转录区")

        // 不确定的那一半：只要求服务端有推进，不要求推进成什么样。
        let progressed = waitForAny(
            [
                app.otherElements["coachStreamingBubble"],
                app.otherElements["coachAssistantBubble"],
                app.otherElements["coachThinkingIndicator"],
            ],
            timeout: E2E.responseTimeout
        )
        if !progressed, app.otherElements["coachErrorBanner"].exists {
            XCTFail("Coach 返回了错误横幅，没有产生回复")
        }
        XCTAssertTrue(progressed, "\(Int(E2E.responseTimeout))s 内没有任何回复迹象")
    }

    // MARK: - Helpers

    /// 多个元素任意一个出现就返回。用手写轮询而不是 XCTNSPredicateExpectation，
    /// 因为要的是 OR 语义，predicate expectation 只能盯一个元素。
    private func waitForAny(_ elements: [XCUIElement], timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if elements.contains(where: { $0.exists }) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return false
    }

    private func waitForEnabled(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "exists == true AND isEnabled == true")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// 配置走两条通道：脚本写的 .env 文件打底，进程环境覆盖。
    /// xcodebuild 往模拟器里的 UI test runner 转发环境变量并不总是可靠，文件是兜底。
    private func mergedE2EEnvironment() -> [String: String] {
        let processEnvironment = ProcessInfo.processInfo.environment
        let path = processEnvironment[E2E.configPathEnv] ?? E2E.defaultConfigPath
        return loadConfigFile(at: path).merging(processEnvironment) { _, process in process }
    }

    private func loadConfigFile(at path: String) -> [String: String] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [:] }
        var values: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"),
                  let separator = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[trimmed.startIndex ..< separator])
            var value = String(trimmed[trimmed.index(after: separator)...])
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value = String(value.dropFirst().dropLast())
            }
            values[key] = value
        }
        return values
    }
}
