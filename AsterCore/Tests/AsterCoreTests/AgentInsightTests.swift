import Foundation
import Testing
@testable import AsterCore

@Suite("Agent daily insight")
struct AgentInsightTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// 时区钉死：策略里「是不是同一天」要过日历，不钉就跟着运行机器的时区跑。
    /// `now` 在 UTC-8 下正好是当地零点，往前十分钟就跨到前一天，
    /// 于是「数据没变就别重复调模型」在那种时区下会判成该刷新。
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()

    private func input(
        recoveryScore: Int? = 72,
        sleepMinutes: Int? = 430,
        hrv: Int? = 58,
        digestSuffix: Int = 0
    ) -> AgentInsightInput {
        AgentInsightInput(
            generatedAt: now,
            localHour: 9,
            dataOrigin: "live",
            today: AgentInsightInput.Today(
                recoveryScore: recoveryScore,
                sleepMinutes: sleepMinutes,
                hrvMilliseconds: hrv,
                mealCount: digestSuffix,
                caloriesLogged: 0
            ),
            baseline: nil
        )
    }

    @Test("只发送有值的字段，缺失项不进入请求体")
    func payloadOmitsMissingFields() throws {
        let payload = AgentInsightPrompt.userMessage(
            for: input(recoveryScore: nil, hrv: nil)
        )

        #expect(payload.contains("sleepMinutes"))
        // 缺失不能被补成 0——那会让模型基于一个不存在的读数下结论。
        #expect(!payload.contains("recoveryScore"))
        #expect(!payload.contains("hrvMilliseconds"))
    }

    @Test("发送字段清单和请求体一致")
    func sharedFieldNamesMatchThePayload() {
        let fields = input().sharedFieldNames
        #expect(fields.contains("恢复分"))
        #expect(fields.contains("睡眠时长"))
        #expect(fields.contains("HRV"))
        #expect(!fields.contains("步数"))
        #expect(!input(recoveryScore: nil).sharedFieldNames.contains("恢复分"))
    }

    @Test("指标不足两项时不发起分析")
    func refusesToAnalyseThinData() {
        #expect(input().hasEnoughSignal)
        #expect(!input(recoveryScore: nil, sleepMinutes: nil, hrv: nil).hasEnoughSignal)
        #expect(!input(recoveryScore: nil, hrv: nil).hasEnoughSignal)
    }

    @Test("能从带 ``` 包裹和前后废话的回复里取出结构化结果")
    func parsesFencedJSON() throws {
        let raw = """
        好的，这是今天的分析：
        ```json
        {"title":"今天可以正常推进","body":"睡眠 7 小时 10 分，HRV 58 ms。","evidence":["睡眠","HRV"],
        "findings":[{"title":"睡眠达标","detail":"7 小时 10 分处于常见参考区间。"}],
        "actions":[{"title":"下午散步 15 分钟","detail":"饭后一小时。"}]}
        ```
        希望有帮助！
        """
        let parsed = try #require(AgentInsightParser.parse(raw))

        #expect(parsed.title == "今天可以正常推进")
        #expect(parsed.evidence == ["睡眠", "HRV"])
        #expect(parsed.findings.count == 1)
        #expect(parsed.actions.first?.title == "下午散步 15 分钟")
    }

    @Test("不是 JSON 就返回 nil，而不是把整段话塞进卡片")
    func rejectsProse() {
        #expect(AgentInsightParser.parse("今天状态不错，多喝水。") == nil)
        #expect(AgentInsightParser.parse("{\"title\":\"\",\"body\":\"\"}") == nil)
    }

    @Test("能解析追问和它的快捷回答")
    func parsesFollowUpQuestion() throws {
        let raw = """
        {"title":"今天可以正常推进","body":"睡眠 7 小时 10 分。","evidence":["睡眠"],
        "findings":[],"actions":[],
        "followUpQuestion":"昨晚睡得这么沉，是心事放下了吗？",
        "quickReplies":["确实轻松多了","只是太困了","还是老样子"]}
        """
        let parsed = try #require(AgentInsightParser.parse(raw))

        #expect(parsed.followUpQuestion == "昨晚睡得这么沉，是心事放下了吗？")
        #expect(parsed.quickReplies == ["确实轻松多了", "只是太困了", "还是老样子"])
    }

    @Test("没有追问时快捷回答字段直接省略，不是空数组占位")
    func omitsFollowUpWhenNotPresent() throws {
        let raw = """
        {"title":"今天可以正常推进","body":"睡眠 7 小时 10 分。","evidence":["睡眠"],
        "findings":[],"actions":[]}
        """
        let parsed = try #require(AgentInsightParser.parse(raw))

        #expect(parsed.followUpQuestion == nil)
        #expect(parsed.quickReplies.isEmpty)
    }

    @Test("追问没通过校验时，快捷回答一并清空，不留一排答非所问的按钮")
    func clearsQuickRepliesWhenFollowUpIsEmpty() {
        let sanitized = AgentInsightParser.sanitized(
            DailyInsightResponse(
                title: "标题",
                body: "正文",
                evidence: [],
                followUpQuestion: "   ",
                quickReplies: ["还是老样子"]
            )
        )

        #expect(sanitized?.followUpQuestion == nil)
        #expect(sanitized?.quickReplies.isEmpty == true)
    }

    @Test("追问和快捷回答也有长度与条数上限")
    func clampsFollowUpQuestionAndReplies() throws {
        let long = String(repeating: "很", count: 100)
        let parsed = try #require(
            AgentInsightParser.sanitized(
                DailyInsightResponse(
                    title: "标题",
                    body: "正文",
                    evidence: [],
                    followUpQuestion: long,
                    quickReplies: Array(repeating: long, count: 9)
                )
            )
        )

        #expect(parsed.followUpQuestion?.count == 40)
        #expect(parsed.quickReplies.count == 3)
        #expect(parsed.quickReplies.allSatisfy { $0.count == 10 })
    }

    @Test("过长的文本被截断，避免首页卡片被撑成一堵墙")
    func clampsOverlongText() throws {
        let long = String(repeating: "很", count: 400)
        let parsed = try #require(
            AgentInsightParser.sanitized(
                DailyInsightResponse(
                    title: long,
                    body: long,
                    evidence: Array(repeating: "睡眠", count: 9),
                    findings: Array(
                        repeating: InsightFinding(title: long, detail: long),
                        count: 9
                    ),
                    actions: Array(
                        repeating: InsightAction(title: long, detail: long),
                        count: 9
                    )
                )
            )
        )

        #expect(parsed.title.count == 30)
        #expect(parsed.body.count == 220)
        #expect(parsed.evidence.count == 3)
        #expect(parsed.findings.count == 4)
        #expect(parsed.actions.count == 4)
    }

    // MARK: - 自动触发策略

    private func conditions(
        isEnabled: Bool = true,
        isCloudProvider: Bool = true,
        isMockAccount: Bool = false,
        isRefreshing: Bool = false,
        hasAPIKey: Bool = true
    ) -> AutoInsightPolicy.Conditions {
        AutoInsightPolicy.Conditions(
            isEnabled: isEnabled,
            isCloudProvider: isCloudProvider,
            isMockAccount: isMockAccount,
            isRefreshing: isRefreshing,
            hasAPIKey: hasAPIKey
        )
    }

    private func snapshot(
        digest: String,
        generatedAt: Date
    ) -> AgentInsightSnapshot {
        AgentInsightSnapshot(
            insight: DailyInsightResponse(title: "标题", body: "正文", evidence: []),
            generatedAt: generatedAt,
            providerLabel: "DeepSeek",
            sharedFields: ["恢复分"],
            dataDigest: digest
        )
    }

    @Test("开关关闭、本地模式、模拟账户、没有 Key 都不会自动发送")
    func autoRefreshStaysOffByDefault() {
        let payload = input()
        for condition in [
            conditions(isEnabled: false),
            conditions(isCloudProvider: false),
            conditions(isMockAccount: true),
            conditions(isRefreshing: true),
            conditions(hasAPIKey: false),
        ] {
            #expect(
                !AutoInsightPolicy.shouldRefresh(
                    conditions: condition,
                    input: payload,
                    snapshot: nil,
                    now: now,
                    calendar: calendar
                )
            )
        }
    }

    @Test("没有历史结果时首次开启会分析一次")
    func firstRunAnalyses() {
        #expect(
            AutoInsightPolicy.shouldRefresh(
                conditions: conditions(),
                input: input(),
                snapshot: nil,
                now: now,
                calendar: calendar
            )
        )
    }

    @Test("数据没变且未过期就不重复调用模型")
    func skipsWhenNothingChanged() {
        let payload = input()
        #expect(
            !AutoInsightPolicy.shouldRefresh(
                conditions: conditions(),
                input: payload,
                snapshot: snapshot(
                    digest: payload.dataDigest,
                    generatedAt: now.addingTimeInterval(-600)
                ),
                now: now,
                calendar: calendar
            )
        )
    }

    @Test("读数变化或过了 6 小时才重新分析")
    func refreshesOnNewDataOrStaleness() {
        let payload = input()
        #expect(
            AutoInsightPolicy.shouldRefresh(
                conditions: conditions(),
                input: payload,
                snapshot: snapshot(
                    digest: "别的摘要",
                    generatedAt: now.addingTimeInterval(-600)
                ),
                now: now,
                calendar: calendar
            )
        )
        #expect(
            AutoInsightPolicy.shouldRefresh(
                conditions: conditions(),
                input: payload,
                snapshot: snapshot(
                    digest: payload.dataDigest,
                    generatedAt: now.addingTimeInterval(-AutoInsightPolicy.staleAfter)
                ),
                now: now,
                calendar: calendar
            )
        )
    }

    @Test("模拟账户生成的分析不会带进真实账户")
    func mockInsightIsStrippedForProduction() {
        var state = AsterState.production
        state.applyAgentInsight(
            AgentInsightSnapshot(
                insight: DailyInsightResponse(title: "标题", body: "正文", evidence: []),
                generatedAt: now,
                providerLabel: "模拟账户示例",
                sharedFields: [],
                dataDigest: "d"
            )
        )
        #expect(state.sanitizedForProduction().agentInsight == nil)
    }

    @Test("分析结果随本机状态一起加密保存并能读回")
    func snapshotSurvivesEncoding() throws {
        var state = AsterState.production
        let stored = snapshot(digest: "d", generatedAt: now)
        state.applyAgentInsight(stored)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let restored = try decoder.decode(
            AsterState.self,
            from: encoder.encode(state)
        )
        #expect(restored.agentInsight == stored)
    }

    // MARK: - 点赞/点踩

    @Test("点赞点踩只改这一份快照的评价，不动分析本身")
    func ratingOnlyTouchesTheRatingField() {
        var state = AsterState.production
        let original = snapshot(digest: "d", generatedAt: now)
        state.applyAgentInsight(original)

        state.rateAgentInsight(.helpful)

        #expect(state.agentInsight?.rating == .helpful)
        #expect(state.agentInsight?.insight == original.insight)
        #expect(state.agentInsight?.dataDigest == original.dataDigest)

        // 改主意了也能改回去，不是一次性写死。
        state.rateAgentInsight(.notHelpful)
        #expect(state.agentInsight?.rating == .notHelpful)
    }

    @Test("没有分析时点赞什么都不做")
    func ratingIsNoopWithoutAnInsight() {
        var state = AsterState.production
        state.rateAgentInsight(.helpful)
        #expect(state.agentInsight == nil)
    }

    @Test("旧存档里没有 rating 这个键也能正常解出来")
    func decodesLegacySnapshotWithoutRatingKey() throws {
        // 手写一份「rating 字段加进去之前」的存档格式，模拟真实升级路径。
        let json = """
        {"insight":{"title":"标题","body":"正文","evidence":[],"findings":[],"actions":[]},
        "generatedAt":"2027-01-01T00:00:00Z","providerLabel":"DeepSeek",
        "sharedFields":["恢复分"],"dataDigest":"d"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(
            AgentInsightSnapshot.self,
            from: Data(json.utf8)
        )
        #expect(decoded.rating == nil)
        #expect(decoded.destination == nil)
    }

    @Test("今日行动落点随快照保存，重启后仍可跳转")
    func actionDestinationSurvivesSnapshotRoundTrip() throws {
        let snapshot = AgentInsightSnapshot(
            insight: DailyInsightResponse(title: "今天动一动", body: "去运动页开始。", evidence: []),
            generatedAt: now,
            providerLabel: "本机",
            sharedFields: [],
            dataDigest: "d",
            destination: .workout
        )
        let decoded = try JSONDecoder().decode(
            AgentInsightSnapshot.self,
            from: JSONEncoder().encode(snapshot)
        )

        #expect(decoded.destination == .workout)
    }
}

@Suite("晚间习惯上下文")
struct EveningHabitContextTests {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ d: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(
            from: DateComponents(year: 2026, month: 8, day: d, hour: hour, minute: minute)
        )!
    }

    private func state(mealTitle: String, caffeineTitle: String) -> AsterState {
        var state = AsterState.production
        state.addMealRecord(
            MealRecord(
                timestamp: date(13, 21, 30),
                title: mealTitle,
                calories: 600,
                proteinGrams: 20,
                carbohydrateGrams: 70,
                fatGrams: 20
            )
        )
        state.addTimelineEvent(
            TimelineEvent(
                timestamp: date(13, 17, 30),
                kind: .caffeine,
                title: caffeineTitle,
                subtitle: "",
                trailing: nil
            )
        )
        return state
    }

    @Test("只发派生判断，不发餐名和事件标题")
    func eveningContextUsesDerivedValuesOnly() throws {
        let input = AgentInsightInput.make(
            from: state(mealTitle: "私人晚餐名称", caffeineTitle: "私人咖啡名称"),
            at: date(13, 22),
            calendar: calendar,
            preferredBedtimeMinutes: 23 * 60
        )
        let evening = try #require(input.evening)
        #expect(evening.lateMealWithinThreeHours)
        #expect(evening.caffeineWithinEightHours)
        #expect(evening.minutesUntilBedtime == 60)

        let payload = AgentInsightPrompt.userMessage(
            for: input,
            language: .chineseSimplified
        )
        #expect(payload.contains("lateMealWithinThreeHours"))
        #expect(!payload.contains("私人晚餐名称"))
        #expect(!payload.contains("私人咖啡名称"))
    }

    @Test("没有用户自选的入睡时刻就没有晚间上下文——不猜")
    func eveningContextRequiresExplicitBedtime() {
        let input = AgentInsightInput.make(
            from: state(mealTitle: "餐", caffeineTitle: "咖啡"),
            at: date(13, 22),
            calendar: calendar
        )
        #expect(input.evening == nil)
    }

    @Test("窗口外的晚餐和咖啡因不触发判断")
    func outsideWindowsStaysFalse() throws {
        var state = AsterState.production
        state.addMealRecord(
            MealRecord(
                timestamp: date(13, 18, 0),
                title: "早晚餐",
                calories: 500,
                proteinGrams: 0,
                carbohydrateGrams: 0,
                fatGrams: 0
            )
        )
        // 23 点睡：18:00 的晚餐在 3 小时窗外，15:00 之前的咖啡因在 8 小时窗外。
        state.addTimelineEvent(
            TimelineEvent(
                timestamp: date(13, 14, 0),
                kind: .caffeine,
                title: "早咖啡",
                subtitle: "",
                trailing: nil
            )
        )
        let input = AgentInsightInput.make(
            from: state,
            at: date(13, 22),
            calendar: calendar,
            preferredBedtimeMinutes: 23 * 60
        )
        let evening = try #require(input.evening)
        #expect(!evening.lateMealWithinThreeHours)
        #expect(!evening.caffeineWithinEightHours)
    }

    @Test("晚间判断进入数据摘要——同读数不同判断是两次不同的分析")
    func eveningAffectsDigest() {
        let base = state(mealTitle: "餐", caffeineTitle: "咖啡")
        let with = AgentInsightInput.make(
            from: base, at: date(13, 22), calendar: calendar,
            preferredBedtimeMinutes: 23 * 60
        )
        let without = AgentInsightInput.make(
            from: base, at: date(13, 22), calendar: calendar
        )
        #expect(with.dataDigest != without.dataDigest)
    }
}

@Suite("餐食搭配上下文")
struct MealBalanceContextTests {
    @Test("每日 AI 只收到当天的可见食物组，不收到餐名")
    func sendsTodayVisibleGroupsOnly() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(
            from: DateComponents(year: 2026, month: 8, day: 15, hour: 12)
        )!
        var state = AsterState.production
        state.addMealRecord(
            MealRecord(
                timestamp: now,
                title: "私人午餐名称",
                calories: 600,
                visibleGroups: [.staple, .vegetable]
            )
        )

        let input = AgentInsightInput.make(from: state, at: now, calendar: calendar)
        let payload = AgentInsightPrompt.userMessage(for: input)

        #expect(input.today.mealFoodGroups == [.staple, .vegetable])
        #expect(payload.contains("mealFoodGroups"))
        #expect(!payload.contains("私人午餐名称"))
    }
}

@Suite("AHDS 导出")
struct AHDSExportTests {
    /// 时区钉死：golden 比对要求导出物逐字节确定，跟着机器时区跑就不确定了。
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()

    private func day(_ d: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 8, day: d, hour: 8))!
    }

    /// 14 天稳定基线 + 今天 HRV 大幅走低、静息心率走高的状态。
    private func stressedState() -> AsterState {
        var state = AsterState.production
        var records = (1...14).map { d in
            DailyHealthRecord(
                date: day(d),
                sleepMinutes: 430 + (d % 3) * 6,
                hrvMilliseconds: 55 + (d % 5),
                hrvMethod: .rmssd,
                restingHeartRate: 58 + (d % 3),
                steps: 8_000,
                recoveryScore: 75,
                sources: ["测试"]
            )
        }
        records.append(
            DailyHealthRecord(
                date: day(15),
                sleepMinutes: 428,
                hrvMilliseconds: 30,
                hrvMethod: .rmssd,
                // 带一条真实观测，golden 才覆盖得到 Layer 1/2；值与上面的
                // 兼容投影一致，所以恢复分不变。
                hrvObservations: [
                    HRVObservation(
                        value: 30, method: .rmssd,
                        source: HealthSourceID.band, observedAt: day(15),
                        coverage: 0.82
                    ),
                ],
                restingHeartRate: 71,
                steps: 6_000,
                recoveryScore: 48,
                sources: ["测试"]
            )
        )
        state.mergeHealthHistory(records, calendar: calendar)
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 428, hrvMilliseconds: 30, hrvMethod: .rmssd,
                restingHeartRate: 71, steps: 6_000
            ),
            at: day(15),
            source: "测试",
            calendar: calendar
        )
        return state
    }

    @Test("导出的语义对象符合 schema：drivers 带 SD、算法带版本、口径进概念名")
    func exportConformsToSchema() throws {
        let semantic = try #require(
            AHDSExport.recoverySemantic(from: stressedState(), at: day(15), calendar: calendar)
        )
        #expect(semantic.schemaVersion == 1)
        #expect(semantic.concept == "recovery_state")
        // HRV 30 vs 基线 ~57：必须以 driver 出现，概念名带口径
        // Layer 1 的口径名。厂商给的 RMSSD 不是 Aster 的 RRIntervalAnalysis
        // 算的，标成 nightly_hrv_rmssd 就是冒充 provenance。
        let hrvDriver = try #require(
            semantic.drivers.first { $0.concept == "hrv_rmssd" }
        )
        #expect(hrvDriver.magnitudeSD ?? 0 < -1)
        #expect(hrvDriver.statement.contains("SD below"))
        #expect(!semantic.algorithm.version.isEmpty)
        // 睡眠在基线范围内 → 应是 counter-signal，不是 driver
        #expect(semantic.counterSignals.contains { $0.concept == "sleep_session" })
    }

    @Test("档位与算法版本各只有一份定义——契约与 App 不许各说各话")
    func verdictAndVersionHaveSingleSource() throws {
        let semantic = try #require(
            AHDSExport.recoverySemantic(from: stressedState(), at: day(15), calendar: calendar)
        )
        // 导出的 state 必须就是 App 里那个档位判定，不是另一套阈值
        let score = try #require(semantic.score)
        #expect(semantic.state == RecoveryLevel(score: Int(score)).rawValue)
        #expect(semantic.algorithm.id == RecoveryAlgorithm.id)
        #expect(semantic.algorithm.version == String(RecoveryAlgorithm.version))
        #expect(RecoveryAlgorithm.label == "aster-recovery-v\(RecoveryAlgorithm.version)")
    }

    /// Standalone synthetic snapshot regression; external AHDS conformance is not exercised.
    @Test("确定性导出与 golden 逐字节一致")
    func exportMatchesGolden() throws {
        let data = try #require(
            AHDSExport.exportJSON(from: stressedState(), at: day(15), calendar: calendar)
        )
        let goldenURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/recovery.golden.json")
        // golden 文件按 POSIX 惯例带结尾换行，编码器的输出不带。
        let golden = try String(contentsOf: goldenURL, encoding: .utf8)
        #expect(String(decoding: data, as: UTF8.self) + "\n" == golden)
    }

    @Test("没有恢复分或解释不了时导出为空——缺失就是缺失")
    func absentWhenUnexplainable() {
        #expect(AHDSExport.recoverySemantic(from: .production, at: day(15), calendar: calendar) == nil)
        #expect(AHDSExport.exportJSON(from: .production, at: day(15), calendar: calendar) == nil)
    }

    @Test("导出 JSON 的字段名与 fixtures 一致（snake_case 关键字段）")
    func jsonFieldNamesMatchStandard() throws {
        let data = try #require(
            AHDSExport.exportJSON(from: stressedState(), at: day(15), calendar: calendar)
        )
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains("\"schema_version\""))
        #expect(json.contains("\"counter_signals\""))
        #expect(json.contains("\"valid_from\""))
        #expect(json.contains("\"magnitude_sd\""))
        #expect(!json.contains("\"schemaVersion\""))
    }

    // MARK: - Task 2b：真的产出 Layer 1/2 对象

    /// 三源日：三条观测并列，各带自己的 provenance——导出侧的「不选赢家」。
    @Test("三源日导出三条观测，各带来源与方法")
    func threeSourceDayExportsThreeObservations() throws {
        var state = stressedState()
        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: day(15),
                    hrvObservations: [
                        HRVObservation(
                            value: 30, method: .rmssd,
                            source: HealthSourceID.googleFitbit,
                            observedAt: day(15),
                            rawEnvelopeID: "raw/google-fitbit/2026-08-15/x.json"
                        ),
                        HRVObservation(
                            value: 65, method: .sdnn,
                            source: HealthSourceID.appleHealth, observedAt: day(15)
                        ),
                        HRVObservation(
                            value: 44, method: .rmssd,
                            source: HealthSourceID.band, observedAt: day(15),
                            coverage: 0.82
                        ),
                    ]
                ),
            ],
            calendar: calendar
        )

        let observations = AHDSExport.observations(
            from: state, at: day(15), calendar: calendar
        )
        #expect(observations.count == 3)
        #expect(Set(observations.map(\.provenance.source)) == ["fitbit", "apple_health", "ble_strap"])
        #expect(Set(observations.map(\.concept)) == ["hrv_rmssd", "hrv_sdnn"])
        #expect(observations.allSatisfy { $0.unit == "ms" })
        #expect(observations.allSatisfy { !$0.time.timezone.isEmpty })

        // 臂带那条是 Aster 自算的，必须带算法版本；厂商那两条不许假装有
        let band = try #require(observations.first { $0.provenance.source == "ble_strap" })
        #expect(band.provenance.method == "aster_derived")
        #expect(band.provenance.algorithm != nil)
        #expect(band.quality?.coverage == 0.82)
        let fitbit = try #require(observations.first { $0.provenance.source == "fitbit" })
        #expect(fitbit.provenance.method == "vendor_derived")
        #expect(fitbit.provenance.algorithm == nil)
        #expect(fitbit.provenance.sourceRecordID == "raw/google-fitbit/2026-08-15/x.json")
    }

    @Test("派生值只认真实生产者，evidence 指得回观测")
    func derivedOnlyFromRealProducer() throws {
        // 整段历史都来自臂带：这时 source_matched 才能是 true
        var state = AsterState.production
        state.mergeHealthHistory(
            (1...15).map { d in
                DailyHealthRecord(
                    date: day(d),
                    hrvObservations: [
                        HRVObservation(
                            value: 44 + (d % 3), method: .rmssd,
                            source: HealthSourceID.band, observedAt: day(d),
                            coverage: 0.82
                        ),
                    ]
                )
            },
            calendar: calendar
        )
        let derived = AHDSExport.derivedMetrics(from: state, at: day(15), calendar: calendar)
        let metric = try #require(derived.first)
        #expect(metric.concept == "nightly_hrv_rmssd")
        #expect(metric.unit == "ms")
        #expect(metric.algorithm.id == RRIntervalAnalysis.NightlyHRVAlgorithm.id)
        #expect(metric.baseline?.sourceMatched == true)
        #expect(metric.baseline?.methodMatched == true)
        let ids = AHDSExport
            .observations(from: state, at: day(15), calendar: calendar)
            .map(\.id)
        #expect(!metric.evidence.isEmpty)
        #expect(metric.evidence.allSatisfy { ids.contains($0) })
    }

    @Test("没有臂带就没有 nightly_hrv_rmssd——厂商的 RMSSD 不冒充它")
    func vendorRMSSDDoesNotImpersonateAsterDerived() {
        var state = AsterState.production
        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: day(15),
                    hrvObservations: [
                        HRVObservation(
                            value: 30, method: .rmssd,
                            source: HealthSourceID.googleFitbit, observedAt: day(15)
                        ),
                    ]
                ),
            ],
            calendar: calendar
        )
        #expect(
            AHDSExport.derivedMetrics(from: state, at: day(15), calendar: calendar).isEmpty
        )
    }

    @Test("认不出的来源不出厂——不 slugify 任意字符串")
    func unknownSourcesAreOmitted() {
        var state = AsterState.production
        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: day(15),
                    hrvObservations: [
                        HRVObservation(
                            value: 50, method: .rmssd,
                            source: "某个没登记的来源", observedAt: day(15)
                        ),
                    ]
                ),
            ],
            calendar: calendar
        )
        #expect(
            AHDSExport.observations(from: state, at: day(15), calendar: calendar).isEmpty
        )
    }

    @Test("基线里混进旧档时 source_matched 照实写 false")
    func legacyFallbackIsNotClaimedAsSourceMatched() throws {
        let metric = try #require(
            AHDSExport.derivedMetrics(
                from: stressedState(), at: day(15), calendar: calendar
            ).first
        )
        // 前 14 天是没有观测的旧档记录，它们进了基线——那就不算来源一致
        #expect(metric.baseline?.sourceMatched == false)
        #expect(metric.baseline?.methodMatched == true)
    }
}
