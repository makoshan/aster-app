import Foundation
import Testing

@testable import AsterCore

/// T1 的验收：同一天的三条 HRV 必须各自活着。
///
/// 旧模型每天只有一个 `hrvMilliseconds`，同日合并按「新值 ?? 旧值」覆盖——
/// Fitbit RMSSD、Apple SDNN、臂带 RMSSD 三条只能活一条，"同日多源差异解释"
/// 在数据层就不成立。这套测试钉死的就是「不成立」变成「成立」。
@Suite("HRV 多观测模型")
struct HRVObservationTests {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()

    private func time(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(
            from: DateComponents(year: 2026, month: 8, day: 15, hour: hour, minute: minute)
        )!
    }

    private func day(_ d: Int, hour: Int = 6) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 8, day: d, hour: hour))!
    }

    private func record(_ observation: HRVObservation) -> DailyHealthRecord {
        DailyHealthRecord(
            date: time(12),
            hrvObservations: [observation],
            sources: [observation.source]
        )
    }

    private let apple = HRVObservation(
        value: 65, method: .sdnn, source: "Apple Health",
        observedAt: Date(timeIntervalSince1970: 1_786_000_000)
    )

    @Test("同一天三条来源全部保留、互不覆盖")
    func threeSourcesCoexist() {
        var state = AsterState.production
        let fitbit = HRVObservation(
            value: 52, method: .rmssd, source: "Google Health / Fitbit",
            observedAt: time(7)
        )
        let apple = HRVObservation(
            value: 65, method: .sdnn, source: "Apple Health", observedAt: time(8)
        )
        let band = HRVObservation(
            value: 44, method: .rmssd, source: "臂带", observedAt: time(6, 30),
            coverage: 0.82
        )

        for observation in [fitbit, apple, band] {
            state.mergeHealthHistory([record(observation)], calendar: calendar)
        }

        let day = state.healthHistory.first { calendar.isDate($0.date, inSameDayAs: time(12)) }
        #expect(day?.hrvObservations.count == 3)
        #expect(day?.hrvObservations.map(\.value) == [44, 52, 65])  // 按 observedAt 排序
        #expect(day?.hrvObservations.first?.coverage == 0.82)
        // 三条并存时投影挑一条，优先手表那条（产品规则）：
        // 挑的是 Fitbit 那条 52/RMSSD，不是最后写入的 Apple 65，也不是平均。
        #expect(day?.hrvMilliseconds == 52)
        #expect(day?.hrvMethod == .rmssd)
        // 三条仍然一条不少地留着——挑一条是给分数和卡片用的投影，
        // 不是把另外两条丢掉。
        #expect(day?.hrvObservations.count == 3)
    }

    /// 多源日曾经把 HRV 整个从恢复分里踢出去：投影为 nil ⇒ 那一项没有
    /// 贡献分 ⇒ 说明卡上写「缺少：HRV。分数置信度已相应降低」，而数据明明
    /// 有，只是有两条。裁决之后手表那条进分数，另一条仍原样留在观测里。
    @Test("多源日的 HRV 进得了恢复分，不再报「缺少 HRV」")
    func multiSourceDayFeedsRecoveryScore() throws {
        var state = AsterState.production
        let today = calendar.startOfDay(for: time(12))
        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: today,
                    sleepMinutes: 378,
                    hrvObservations: [
                        HRVObservation(
                            value: 61, method: .sdnn,
                            source: HealthSourceID.appleHealth, observedAt: time(6)
                        ),
                        HRVObservation(
                            value: 52, method: .rmssd,
                            source: HealthSourceID.googleFitbit, observedAt: time(7)
                        ),
                    ],
                    restingHeartRate: 64,
                    sources: ["Apple Health", "Google Health / Fitbit"]
                ),
            ],
            calendar: calendar
        )

        let record = try #require(state.healthHistory.last)
        #expect(record.hrvObservations.count == 2)
        // 手表那条进分数，Apple 那条仍然留着。
        #expect(record.hrvMilliseconds == 52)
        #expect(record.hrvMethod == .rmssd)

        // 恢复分读的就是这个投影：以前多源日在这里拿到 nil，于是 HRV 那项
        // 整个缺席，说明卡写「缺少：HRV」。
        //
        // 注意还有第二道门：RMSSD 只有在攒够同口径个人基线之后才进分数
        // （20–80 ms 那个区间是按 SDNN 定的，套 RMSSD 会错）。所以这里
        // 先给几天同来源同口径的历史。
        let history = (1...5).map { offset in
            DailyHealthRecord(
                date: calendar.date(byAdding: .day, value: -offset, to: today)!,
                hrvObservations: [
                    HRVObservation(
                        value: 50 + offset, method: .rmssd,
                        source: HealthSourceID.googleFitbit,
                        observedAt: calendar.date(byAdding: .day, value: -offset, to: time(7))!
                    ),
                ],
                sources: ["Google Health / Fitbit"]
            )
        }
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: record.sleepMinutes,
                hrvMilliseconds: record.hrvMilliseconds,
                hrvMethod: record.hrvMethod,
                restingHeartRate: record.restingHeartRate,
                steps: record.steps
            ),
            baseline: RecoveryBaseline.make(
                history: history,
                calendar: calendar,
                matchingHRVMethod: record.hrvMethod,
                matchingHRVSource: record.projectedHRVSource
            )
        )
        #expect(!assessment.missingEvidenceTitles.contains("HRV"))
        #expect(assessment.contributions.contains { $0.kind == MetricKind.hrv })
    }

    @Test("同键重复同步是替换不是追加")
    func sameKeyReplaces() {
        var state = AsterState.production
        state.mergeHealthHistory([record(apple)], calendar: calendar)
        let corrected = HRVObservation(
            value: 68, method: apple.method, source: apple.source,
            observedAt: apple.observedAt
        )
        state.mergeHealthHistory([record(corrected)], calendar: calendar)

        let day = state.healthHistory.last
        #expect(day?.hrvObservations.count == 1)
        #expect(day?.hrvObservations.first?.value == 68)
        // 只有一条时投影回来，App 里那 100 多处读 hrvMilliseconds 的地方照常工作
        #expect(day?.hrvMilliseconds == 68)
        #expect(day?.hrvMethod == .sdnn)
    }

    @Test("写入顺序不影响编码结果")
    func mergeIsOrderIndependent() throws {
        let a = HRVObservation(value: 52, method: .rmssd, source: "B", observedAt: time(7))
        let b = HRVObservation(value: 65, method: .sdnn, source: "A", observedAt: time(8))

        var forward = AsterState.production
        var backward = AsterState.production
        forward.mergeHealthHistory([record(a), record(b)], calendar: calendar)
        backward.mergeHealthHistory([record(b), record(a)], calendar: calendar)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(
            try encoder.encode(forward.healthHistory)
                == encoder.encode(backward.healthHistory)
        )
    }

    @Test("旧档没有观测时继续读原单值，不反推来源")
    func legacyRecordKeepsItsSingleValue() throws {
        // 旧存档里没有 hrvObservations 这个键
        let legacy = """
        {"date":768000000,"hrvMilliseconds":55,"hrvMethod":"rmssd","sources":["Apple Health"]}
        """
        let decoded = try JSONDecoder().decode(
            DailyHealthRecord.self, from: Data(legacy.utf8)
        )
        #expect(decoded.hrvObservations.isEmpty)
        #expect(decoded.hrvMilliseconds == 55)
        #expect(decoded.hrvMethod == .rmssd)
    }

    @Test("来源给不出观测时刻就不造观测，也不覆盖已有投影")
    func timelessSourceNeitherCreatesNorOverwrites() {
        var state = AsterState.production
        state.mergeHealthHistory([record(apple)], calendar: calendar)

        // 没有 observedAt：只带单值的一次写入
        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: time(12), hrvMilliseconds: 99, hrvMethod: .rmssd,
                    sources: ["来源不明"]
                ),
            ],
            calendar: calendar
        )

        let day = state.healthHistory.last
        #expect(day?.hrvObservations.count == 1)
        #expect(day?.hrvMilliseconds == 65, "99 没有观测时刻，不许盖掉有 provenance 的那条")
    }

    @Test("三条现有入口各自带真实观测时刻，不是同步时刻")
    func realWriteEntriesCarryRealTimes() throws {
        var state = AsterState.production
        let syncedAt = time(23)

        // Apple：LiveHealthSummary 带 NightlyHRV 选中样本的最晚时间
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 430, hrvMilliseconds: 65, hrvMethod: .sdnn,
                hrvObservedAt: time(6), restingHeartRate: 58, steps: 8_000
            ),
            at: syncedAt, source: "Apple Health", calendar: calendar
        )
        // Google：metric 自带的 observedAt
        state.apply(
            googleHealth: GoogleHealthSummary(
                sleepMinutes: nil, hrvMilliseconds: 52, hrvMethod: .rmssd,
                hrvObservedAt: time(7), restingHeartRate: nil, steps: nil,
                source: "Google Health / Fitbit", deviceNames: [],
                updatedAt: syncedAt
            ),
            calendar: calendar
        )
        // 臂带：会话结束时间
        state.apply(
            nightlyBand: RRIntervalAnalysis.NightSummary(
                rmssdMilliseconds: 44, nightlyLowHeartRate: 49,
                windowCount: 40, coverage: 0.82, endedAt: time(6, 30)
            ),
            wakeDay: time(12), source: "臂带", calendar: calendar
        )

        let day = try #require(
            state.healthHistory.first { calendar.isDate($0.date, inSameDayAs: time(12)) }
        )
        #expect(day.hrvObservations.count == 3)
        #expect(day.hrvObservations.map(\.observedAt) == [time(6), time(6, 30), time(7)])
        #expect(!day.hrvObservations.contains { $0.observedAt == syncedAt })
        // 投影挑手表那条，观测时刻仍是各自真实的时刻。
        #expect(day.hrvMilliseconds == 52)
    }

    @Test("旧档（无版本戳）被重放，分数与版本一起更新")
    func versionDrivenReplayUpdatesStaleRecords() throws {
        var state = AsterState.production
        state.healthHistory = (1...10).map { d in
            DailyHealthRecord(
                date: calendar.date(from: DateComponents(year: 2026, month: 8, day: d))!,
                sleepMinutes: 430,
                hrvMilliseconds: 55,
                hrvMethod: .sdnn,
                restingHeartRate: 58,
                steps: 8_000,
                // 旧公式留下的分数，且没有版本戳——就是 v0
                recoveryScore: 99
            )
        }
        #expect(state.healthHistory.allSatisfy { $0.recoveryAlgorithmVersion == nil })

        #expect(state.recomputeRecoveryScores() == 10)
        #expect(
            state.healthHistory.allSatisfy {
                $0.recoveryAlgorithmVersion == RecoveryAlgorithm.version
            }
        )
        #expect(state.healthHistory.allSatisfy { $0.recoveryScore != 99 })

        // 幂等：戳齐了就不再重放，否则每次启动都要翻一遍整段历史
        var again = state
        #expect(again.recomputeRecoveryScores() == 0)
    }

    @Test("输入不全的记录不重算不充数，也不盖版本戳")
    func recordsWithoutInputsAreNeitherScoredNorStamped() {
        var state = AsterState.production
        state.healthHistory = [
            DailyHealthRecord(date: time(12), sources: ["空记录"]),
        ]
        #expect(state.recomputeRecoveryScores() == 0)
        #expect(state.healthHistory.first?.recoveryScore == nil)
        // 盖了戳就等于宣称"已经用当前算法算过"，将来补上数据也不会再重放
        #expect(state.healthHistory.first?.recoveryAlgorithmVersion == nil)
    }

    @Test("实时写入的记录当场带上当前算法版本")
    func liveWritesCarryCurrentVersion() {
        var state = AsterState.production
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 430, hrvMilliseconds: 55, hrvMethod: .sdnn,
                hrvObservedAt: time(6), restingHeartRate: 58, steps: 8_000
            ),
            at: time(12), source: "Apple Health", calendar: calendar
        )
        let day = state.healthHistory.last
        #expect(day?.recoveryScore != nil)
        #expect(day?.recoveryAlgorithmVersion == RecoveryAlgorithm.version)
    }

    @Test("Apple 的 VO2Max 不再在写入路上被丢掉")
    func appleVO2MaxReachesHistory() throws {
        var state = AsterState.production
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 430, hrvMilliseconds: nil, restingHeartRate: 58,
                steps: 8_000, vo2Max: 42.5
            ),
            at: time(12), source: "Apple Health", calendar: calendar
        )
        #expect(state.healthHistory.last?.vo2Max == 42.5)
    }

    // MARK: - Task 0：来源标识必须与显示名分开

    @Test("来源标识是稳定 id，不是任何语言的显示名")
    func sourceIdentityIsStableAcrossLanguages() {
        let ids = [
            HealthSourceID.appleHealth,
            HealthSourceID.googleFitbit,
            HealthSourceID.band,
        ]
        #expect(Set(ids).count == 3)
        // 显示名会跟着语言变，id 不许
        for id in ids {
            #expect(!id.isEmpty)
            #expect(id == id.lowercased())
            #expect(!id.contains(" "))
        }
        #expect(HealthSourceID.band == "aster-band")
        // 已知 id 有显示名；未知 id 原样返回（旧存档里存的显示名仍能显示）
        #expect(!HealthSourceID.displayName(HealthSourceID.band).isEmpty)
        #expect(HealthSourceID.displayName("某个旧显示名") == "某个旧显示名")
    }

    @Test("三条写入路径落进观测的都是稳定 id")
    func writeEntriesStoreStableIDs() throws {
        var state = AsterState.production
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 430, hrvMilliseconds: 65, hrvMethod: .sdnn,
                hrvObservedAt: time(6), restingHeartRate: 58, steps: 8_000
            ),
            at: time(23), source: "Apple Health", calendar: calendar
        )
        state.apply(
            googleHealth: GoogleHealthSummary(
                sleepMinutes: nil, hrvMilliseconds: 52, hrvMethod: .rmssd,
                hrvObservedAt: time(7), restingHeartRate: nil, steps: nil,
                source: GoogleHealthSummary.directSourceName, deviceNames: [],
                updatedAt: time(23)
            ),
            calendar: calendar
        )
        state.apply(
            nightlyBand: RRIntervalAnalysis.NightSummary(
                rmssdMilliseconds: 44, nightlyLowHeartRate: 49,
                windowCount: 40, coverage: 0.82, endedAt: time(6, 30)
            ),
            wakeDay: time(12), source: HealthSourceID.displayName(HealthSourceID.band),
            calendar: calendar
        )

        let today = try #require(
            state.healthHistory.first { calendar.isDate($0.date, inSameDayAs: time(12)) }
        )
        #expect(
            Set(today.hrvObservations.map(\.source)) == [
                HealthSourceID.appleHealth,
                HealthSourceID.googleFitbit,
                HealthSourceID.band,
            ]
        )
        // 显示列表仍是给人看的名字，不受影响
        #expect(today.sources.contains(HealthSourceID.displayName(HealthSourceID.band)))
    }

    @Test("切换界面语言不算换源")
    func languageSwitchIsNotASourceChange() {
        var state = AsterState.production
        for d in [14, 15] {
            state.mergeHealthHistory(
                [
                    DailyHealthRecord(
                        date: day(d),
                        hrvObservations: [
                            HRVObservation(
                                value: 44, method: .rmssd,
                                source: HealthSourceID.band, observedAt: day(d)
                            ),
                        ],
                        sources: [HealthSourceID.displayName(HealthSourceID.band)]
                    ),
                ],
                calendar: calendar
            )
        }
        #expect(
            AgentRuleEngine.evaluateHRVSourceChange(
                AgentRuleContext(
                    events: AgentEventLog(), moodCheckIns: [],
                    reminderInbox: ReminderInbox(), recentWorkoutCount: 0,
                    healthHistory: state.healthHistory,
                    now: day(15, hour: 12), calendar: calendar
                )
            ) == nil,
            "同一来源连着两天不该产出换源洞察——语言变了也不行"
        )
    }

    @Test("换源卡上显示的是人看得懂的名字，不是内部 id")
    func sourceChangeCardRendersDisplayNames() throws {
        var state = AsterState.production
        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: day(14),
                    hrvObservations: [
                        HRVObservation(
                            value: 44, method: .rmssd,
                            source: HealthSourceID.band, observedAt: day(14)
                        ),
                    ]
                ),
                DailyHealthRecord(
                    date: day(15),
                    hrvObservations: [
                        HRVObservation(
                            value: 52, method: .rmssd,
                            source: HealthSourceID.googleFitbit, observedAt: day(15)
                        ),
                    ]
                ),
            ],
            calendar: calendar
        )
        let candidate = try #require(
            AgentRuleEngine.evaluateHRVSourceChange(
                AgentRuleContext(
                    events: AgentEventLog(), moodCheckIns: [],
                    reminderInbox: ReminderInbox(), recentWorkoutCount: 0,
                    healthHistory: state.healthHistory,
                    now: day(15, hour: 12), calendar: calendar
                )
            )
        )
        let draft = try #require(AgentTemplateComposer.compose(candidate))
        #expect(draft.body.contains(HealthSourceID.displayName(HealthSourceID.band)))
        #expect(draft.body.contains(GoogleHealthSummary.directSourceName))
        #expect(!draft.body.contains("aster-band"))
    }

    // MARK: - P1-UI Task 1/2：多源日的展示不许骗人

    @Test("多源日不把旧读数当今天的展示出来")
    func multiSourceDayDoesNotShowStaleHRV() {
        var state = AsterState.production
        // 昨天单源：首页拿到 65
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 430, hrvMilliseconds: 65, hrvMethod: .sdnn,
                hrvObservedAt: day(14), restingHeartRate: 58, steps: 8_000
            ),
            at: day(14), source: "Apple Health", calendar: calendar
        )
        #expect(state.metrics.first { $0.id == .hrv }?.value.contains("65") == true)

        // 今天两条不同口径：兼容投影归 nil。数值刻意都不等于昨天的 65，
        // 「显示的是今天最新一条」和「没在显示昨天的陈数」才分得开。
        for (value, method, at) in [
            (58, HRVMeasurementMethod.sdnn, day(15, hour: 7)),
            (44, HRVMeasurementMethod.rmssd, day(15, hour: 6)),
        ] {
            state.apply(
                health: LiveHealthSummary(
                    sleepMinutes: 430, hrvMilliseconds: value, hrvMethod: method,
                    hrvObservedAt: at, restingHeartRate: 58, steps: 8_000
                ),
                at: day(15), source: "Apple Health", calendar: calendar
            )
        }

        let today = state.metrics.first { $0.id == .hrv }
        #expect(today?.value.contains("65") == false, "多源日不许继续展示昨天那个数")
        // 产品规则：多源日给最新一条的数值，不再显示「多来源」占位
        #expect(today?.value.contains("58") == true, "显示今天最新一条（7 点的 SDNN）")
        #expect(today?.detail.isEmpty == false, "必须说清这个数只是当天 N 条之一")
        // Task 2：口径标注恰恰在这一天最需要
        #expect(today?.detail.contains("RMSSD") == true)
        #expect(today?.detail.contains("SDNN") == true)
    }

    @Test("单源日照旧显示数值与口径")
    func singleSourceDayIsUnchanged() {
        var state = AsterState.production
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 430, hrvMilliseconds: 65, hrvMethod: .sdnn,
                hrvObservedAt: day(15, hour: 7), restingHeartRate: 58, steps: 8_000
            ),
            at: day(15), source: "Apple Health", calendar: calendar
        )
        let metric = state.metrics.first { $0.id == .hrv }
        #expect(metric?.value.contains("65") == true)
        #expect(metric?.detail.contains("SDNN") == true)
    }

    /// R4：臂带是造出多源日的第三条来源，但它走的是 `apply(nightlyBand:)`，
    /// 不经过 `apply(health:)`。指标卡的刷新只挂在后者上时，臂带落地当天
    /// 首页原样挂着单源那个数——数据层已经知道今天是多源日了，界面还在骗人。
    @Test("臂带落地后首页指标卡跟着刷新，不留着单源那个数")
    func bandWriteRefreshesHomeMetrics() throws {
        var state = AsterState.production
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 430, hrvMilliseconds: 65, hrvMethod: .sdnn,
                hrvObservedAt: day(15, hour: 7), restingHeartRate: 58, steps: 8_000
            ),
            at: day(15), source: "Apple Health", calendar: calendar
        )
        #expect(state.metrics.first { $0.id == .hrv }?.value.contains("65") == true)

        // 臂带这条是当天更晚的观测：多源日显示最新一条，刷新是否发生
        // 直接看数值有没有从 65 换成 44。
        state.apply(
            nightlyBand: RRIntervalAnalysis.NightSummary(
                rmssdMilliseconds: 44,
                nightlyLowHeartRate: 52,
                windowCount: 60,
                coverage: 0.9,
                endedAt: day(15, hour: 8)
            ),
            wakeDay: day(15),
            source: HealthSourceID.displayName(HealthSourceID.band),
            calendar: calendar
        )

        let hrv = try #require(state.metrics.first { $0.id == .hrv })
        #expect(hrv.value.contains("44") == true, "臂带写完还挂着 65，就是这条写入路径漏了刷新")
        #expect(hrv.detail.contains("RMSSD") == true)
        #expect(hrv.detail.contains("SDNN") == true)
    }
}
