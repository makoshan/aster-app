import Foundation
import Testing
@testable import AsterCore

@Suite("Metric explainer")
struct MetricExplainerTests {
    @Test("每个进入恢复分的指标都有可查的释义")
    func everyMetricKindHasADefinition() {
        for kind in MetricKind.allCases {
            let topic = MetricTopic(kind)
            let definition = MetricExplainer.definition(for: topic)
            #expect(definition.topic == topic)
            #expect(!definition.title.isEmpty)
            #expect(!definition.unit.isEmpty)
            #expect(!definition.whatItIs.isEmpty)
            #expect(!definition.howMeasured.isEmpty)
            #expect(!definition.appPipeline.isEmpty)
            #expect(!definition.scoreRule.isEmpty)
            #expect(!definition.evidenceDetail.isEmpty)
        }
    }

    @Test("恢复分本身也能查到算法说明")
    func recoveryTopicIsExplained() {
        let definition = MetricExplainer.definition(for: .recovery)
        #expect(definition.evidence == .productDefined)
        // 总分是自造分而不是测量值，说明里必须直说，否则会被当成体检指标读。
        #expect(definition.unit.contains("无量纲"))
        #expect(definition.evidenceDetail.contains("不用于诊断"))
    }

    @Test("释义写出的换算端点与实际打分公式一致")
    func scoreRulesMatchTheImplementation() {
        // 释义里的数字如果和代码漂移，说明页就成了新的误导来源。
        // 这里用真实打分函数把每个端点跑一遍。
        let sleepInBand = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 480,
                hrvMilliseconds: 80,
                hrvMethod: .sdnn,
                restingHeartRate: 40,
                steps: nil
            )
        )
        #expect(sleepInBand.score == 100)

        let atFloor = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 120,
                hrvMilliseconds: 20,
                hrvMethod: .sdnn,
                restingHeartRate: 90,
                steps: nil
            )
        )
        #expect(atFloor.contributions.first { $0.kind == .hrv }?.score == 0)
        #expect(atFloor.contributions.first { $0.kind == .restingHeartRate }?.score == 0)

        // 睡眠：不足 7 小时每少 3 分钟扣 1 分。
        let shortSleep = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 330,
                hrvMilliseconds: 50,
                hrvMethod: .sdnn,
                restingHeartRate: 60,
                steps: nil
            )
        )
        #expect(shortSleep.contributions.first { $0.kind == .sleep }?.score == 70)

        // 静息心率：每 1 次/分值 2 分。
        #expect(shortSleep.contributions.first { $0.kind == .restingHeartRate }?.score == 60)
        // HRV：每 0.6 毫秒值 1 分。
        #expect(shortSleep.contributions.first { $0.kind == .hrv }?.score == 50)
    }

    @Test("步数说明写明它不进恢复分")
    func stepsAreNotPartOfTheScore() {
        let steps = MetricExplainer.definition(for: .steps)
        #expect(steps.scoreRule.contains("不参与"))

        // 打分函数也确实不认步数：只有步数时凑不满两项，不出分。
        let stepsOnly = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: nil,
                hrvMilliseconds: nil,
                restingHeartRate: nil,
                steps: 12_000
            )
        )
        #expect(stepsOnly.score == nil)
        #expect(stepsOnly.contributions.isEmpty)
    }

    /// 「这个数是什么」之外，用户接着问的永远是「那我能做什么」。
    /// 这条钉三件事：每项都有建议、建议逐条标了依据、文案真的存在
    /// （查表落空会回落成 key 本身，界面上就是一串 metricTopic.hrv.improve.x）。
    @Test("每项指标都有可操作的改进建议，且逐条标依据")
    func everyTopicOffersImprovements() {
        for topic in MetricTopic.allCases {
            let definition = MetricExplainer.definition(for: topic)
            #expect(!definition.improvements.isEmpty, "\(topic.rawValue) 没有改进建议")
            for improvement in definition.improvements {
                let text = improvement.text(for: topic)
                #expect(!text.hasPrefix("metricTopic."), "\(topic.rawValue).\(improvement.id) 缺文案")
                #expect(text.count > 8)
            }
        }
    }

    /// 建议不许读用户当前的值，也不许写剂量。前者需要个体化判断，
    /// 后者是医嘱——两样这个 App 都不做。
    @Test("改进建议既不个体化也不开剂量")
    func improvementsStayGeneric() {
        let forbidden = ["你的 HRV", "你的读数", "mg", "毫克", "剂量", "疗程"]
        for topic in MetricTopic.allCases {
            for improvement in MetricExplainer.definition(for: topic).improvements {
                let text = improvement.text(for: topic)
                for word in forbidden {
                    #expect(!text.contains(word), "\(topic.rawValue).\(improvement.id) 出现「\(word)」")
                }
            }
        }
    }

    @Test("自定阈值的指标不假装有医学依据")
    func productDefinedTopicsSaySo() {
        #expect(MetricExplainer.definition(for: .hrv).evidence == .productDefined)
        // 睡眠区间是三项里唯一有共识文件的，但扣分曲线仍是自定的，
        // 说明文字必须把这两件事分开讲。
        let sleep = MetricExplainer.definition(for: .sleep)
        #expect(sleep.evidence == .consensus)
        #expect(sleep.evidenceDetail.contains("自定"))
        #expect(MetricExplainer.definition(for: .restingHeartRate).evidence == .directional)
    }

    @Test("HRV 说明区分口径并与夜间中位数和个人基线实现一致")
    func hrvExplanationMatchesThePipeline() {
        let hrv = MetricExplainer.definition(for: .hrv)

        #expect(hrv.title == "HRV（心率变异性）")
        #expect(hrv.whatItIs.contains("同一设备、同一口径"))
        #expect(hrv.howMeasured.contains("SDNN"))
        #expect(hrv.howMeasured.contains("RMSSD"))
        #expect(hrv.appPipeline.contains("夜间"))
        #expect(hrv.appPipeline.contains("中位数"))
        // 抄常量的断言就是下一处会漂的文案。跟着常量走，
        // 天数本身由 `RecoveryCopyConsistencyTests` 统一盯。
        #expect(hrv.appPipeline.contains("\(RecoveryBaseline.windowDays) 天"))
        #expect(hrv.scoreRule.contains("个人基线"))
        #expect(hrv.scoreRule.contains("SDNN"))
        #expect(hrv.evidenceDetail.contains("不能直接套用"))
    }

    @Test("释义覆盖全部主题且主题唯一")
    func allTopicsAreCovered() {
        let definitions = MetricExplainer.all
        #expect(definitions.count == MetricTopic.allCases.count)
        #expect(Set(definitions.map(\.topic)).count == definitions.count)
    }

    /// `MetricKind` 只覆盖进恢复分的四项；`comparability` 不在其中，
    /// 上面那条测试因此漏得掉它。缺文案在 `L()` 里是 fatalError，
    /// 漏一条就是线上崩溃，所以按 topic 全集再走一遍。
    @Test("每个释义主题在两种语言下都齐全")
    func everyTopicResolvesInBothLanguages() {
        for topic in MetricTopic.allCases {
            for language in AppLanguage.allCases {
                for key in [
                    "title", "unit", "whatItIs", "howMeasured",
                    "appPipeline", "scoreRule", "evidenceDetail",
                ] {
                    let text = L("metricTopic.\(topic.rawValue).\(key)", language: language)
                    #expect(!text.isEmpty, "缺 \(topic.rawValue).\(key)（\(language)）")
                }
            }
        }
    }

    @Test("可比性释义把不选赢家写在明面上，且不假装有外部依据")
    func comparabilityExplainsWithoutPickingAWinner() {
        let definition = MetricExplainer.definition(for: .comparability)
        #expect(definition.evidence == .productDefined)
        // 规则出处要写进去：统计量定义 + 那次真实的口径标签事故
        #expect(definition.evidenceDetail.contains("RMSSD"))
        #expect(definition.evidenceDetail.contains("SDNN"))
        // 立场必须明说，不能只在代码注释里
        #expect(definition.whatItIs.contains("不替你"))
    }
}

@Suite("指标当前位置", .pinnedChinese)
struct MetricStandingTests {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: Date()))!
    }

    /// 高低是和这个人自己的中位数比出来的，不是人群区间。
    @Test("相对自己的中位数判高低，10% 以内算日常波动")
    func comparesAgainstOwnMedian() throws {
        func history(todayHRV: Int) -> [DailyHealthRecord] {
            (1...7).map { offset in
                DailyHealthRecord(
                    date: day(-offset),
                    hrvObservations: [
                        HRVObservation(
                            value: 50, method: .rmssd,
                            source: HealthSourceID.googleFitbit, observedAt: day(-offset)
                        ),
                    ],
                    sources: ["Google Health / Fitbit"]
                )
            }.reversed() + [
                DailyHealthRecord(
                    date: day(0),
                    hrvObservations: [
                        HRVObservation(
                            value: todayHRV, method: .rmssd,
                            source: HealthSourceID.googleFitbit, observedAt: day(0)
                        ),
                    ],
                    sources: ["Google Health / Fitbit"]
                ),
            ]
        }

        #expect(
            MetricExplainer.standing(for: .hrv, history: history(todayHRV: 62), calendar: calendar)
                == .above(percent: 24, baselineDays: 7)
        )
        #expect(
            MetricExplainer.standing(for: .hrv, history: history(todayHRV: 38), calendar: calendar)
                == .below(percent: 24, baselineDays: 7)
        )
        // 5% 的差别是日常波动，不该说成「高」。
        #expect(
            MetricExplainer.standing(for: .hrv, history: history(todayHRV: 52), calendar: calendar)
                == .near(baselineDays: 7)
        )
    }

    /// 跨口径不比：昨天的 SDNN 不能当今天 RMSSD 的基线。
    @Test("口径对不上时不给结论，如实说还差几天")
    func refusesCrossMethodComparison() {
        let history = (1...7).map { offset in
            DailyHealthRecord(
                date: day(-offset),
                hrvObservations: [
                    HRVObservation(
                        value: 50, method: .sdnn,
                        source: HealthSourceID.appleHealth, observedAt: day(-offset)
                    ),
                ],
                sources: ["Apple Health"]
            )
        }.reversed() + [
            DailyHealthRecord(
                date: day(0),
                hrvObservations: [
                    HRVObservation(
                        value: 62, method: .rmssd,
                        source: HealthSourceID.googleFitbit, observedAt: day(0)
                    ),
                ],
                sources: ["Google Health / Fitbit"]
            ),
        ]

        #expect(
            MetricExplainer.standing(for: .hrv, history: Array(history), calendar: calendar)
                == .needsMoreDays(3)
        )
    }

    /// 攒够 3 天之前不宣布高低；恢复分和可比性没有「高低」这回事。
    @Test("天数不足与无高低可言的两种情形")
    func handlesInsufficientAndNonScalarTopics() {
        let twoDays = [
            DailyHealthRecord(date: day(-1), restingHeartRate: 60, sources: ["Apple Health"]),
            DailyHealthRecord(date: day(0), restingHeartRate: 72, sources: ["Apple Health"]),
        ]
        #expect(
            MetricExplainer.standing(for: .restingHeartRate, history: twoDays, calendar: calendar)
                == .needsMoreDays(2)
        )
        #expect(MetricExplainer.standing(for: .recovery, history: twoDays, calendar: calendar) == nil)
        #expect(MetricExplainer.standing(for: .comparability, history: twoDays, calendar: calendar) == nil)
        #expect(
            MetricExplainer.standing(for: .steps, history: twoDays, calendar: calendar)
                == .noReading
        )
    }

    @Test("个人常规范围 = 基线中位数 ±10%，与 standing 同一门槛")
    func personalBandMatchesTheStandingThreshold() throws {
        // 今天之前四天静息心率 58/60/62/64，中位数 61。
        let history = [58, 60, 62, 64, 70].enumerated().map { index, rhr in
            DailyHealthRecord(
                date: day(index - 4),
                restingHeartRate: rhr,
                sources: ["Apple Health"]
            )
        }
        let band = try #require(
            MetricExplainer.personalBand(for: .restingHeartRate, history: history)
        )
        #expect(band.baselineDays == 4)
        #expect(abs(band.range.lowerBound - 61 * 0.9) < 0.001)
        #expect(abs(band.range.upperBound - 61 * 1.1) < 0.001)
        // 今天的 70 在带外，standing 必须同时说「高于基线」——
        // 图上带外的点配一句「在范围内」就是两处说不同的话。
        #expect(
            MetricExplainer.standing(for: .restingHeartRate, history: history, calendar: calendar)
                == .above(percent: 15, baselineDays: 4)
        )
    }

    @Test("基线天数不足或没有该项历史时不画范围带")
    func personalBandRequiresEnoughDays() {
        let twoDays = [
            DailyHealthRecord(date: day(-1), restingHeartRate: 60, sources: ["Apple Health"]),
            DailyHealthRecord(date: day(0), restingHeartRate: 72, sources: ["Apple Health"]),
        ]
        #expect(MetricExplainer.personalBand(for: .restingHeartRate, history: twoDays) == nil)
        #expect(MetricExplainer.personalBand(for: .recovery, history: twoDays) == nil)
        #expect(MetricExplainer.personalBand(for: .steps, history: twoDays) == nil)
    }
}
