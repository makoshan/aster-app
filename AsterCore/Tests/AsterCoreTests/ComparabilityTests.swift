import Foundation
import Testing

@testable import AsterCore

/// T4 的验收：引擎解释差异，但**不选赢家**。
///
/// 每条断言都对着一条明写出处的规则；测的是"能不能比"和"为什么"，
/// 不是"哪个更准"——后者没有参考标准时就是编。
@Suite("可比性裁决")
struct ComparabilityTests {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()

    private func day(_ d: Int, hour: Int = 8) -> Date {
        calendar.date(
            from: DateComponents(year: 2026, month: 8, day: d, hour: hour)
        )!
    }

    private func observation(
        _ value: Int,
        _ method: HRVMeasurementMethod,
        _ source: String,
        at date: Date
    ) -> HRVObservation {
        HRVObservation(value: value, method: method, source: source, observedAt: date)
    }

    // MARK: - 规则表

    @Test("RMSSD 与 SDNN 不可比——数值对、标签错的事故就是这条规则的来历")
    func differentStatisticsAreIncomparable() {
        let rmssd = observation(44, .rmssd, "臂带", at: day(15, hour: 6))
        let sdnn = observation(65, .sdnn, "Apple Health", at: day(15, hour: 7))
        #expect(Comparability.verdict(rmssd, sdnn) == .incomparable(reason: .differentStatistic))
        #expect(!Comparability.verdict(rmssd, sdnn).allowsSharedBaseline)
    }

    @Test("同口径同来源可比；同口径换来源只到「谨慎」，且各带出处")
    func sameMethodAcrossSourcesIsCautious() {
        let band = observation(44, .rmssd, "臂带", at: day(15, hour: 6))
        let bandAgain = observation(46, .rmssd, "臂带", at: day(16, hour: 6))
        let fitbit = observation(52, .rmssd, "Google Health / Fitbit", at: day(16, hour: 7))

        #expect(Comparability.verdict(band, bandAgain) == .comparable)
        #expect(
            Comparability.verdict(band, fitbit)
                == .comparableWithCaution(reason: .differentSource)
        )
        // 谨慎不等于可以共用基线：v1 不延续跨来源基线
        #expect(!Comparability.verdict(band, fitbit).allowsSharedBaseline)
        for reason in Comparability.Reason.allCases {
            #expect(!reason.citation.isEmpty, "每条规则必须带出处")
        }
    }

    @Test("口径未知一律不比，不猜一个")
    func unknownMethodNeverCompares() {
        #expect(Comparability.verdict(nil, .rmssd) == .incomparable(reason: .unknownMethod))
        #expect(Comparability.verdict(.rmssd, nil) == .incomparable(reason: .unknownMethod))
    }

    @Test("跨日基线取值走同一个裁决口，SDNN 不会混进 RMSSD 的基线")
    func baselineSelectionRoutesThroughEngine() {
        let records = [
            DailyHealthRecord(date: day(12), hrvMilliseconds: 44, hrvMethod: .rmssd),
            DailyHealthRecord(date: day(13), hrvMilliseconds: 65, hrvMethod: .sdnn),
            DailyHealthRecord(date: day(14), hrvMilliseconds: 46, hrvMethod: .rmssd),
            DailyHealthRecord(date: day(15), hrvMilliseconds: 50),  // 口径未知
        ]
        #expect(
            DailyHealthRecord.comparableHRVValues(in: records, matching: .rmssd) == [44, 46]
        )
        #expect(
            DailyHealthRecord.comparableHRVValues(in: records, matching: nil).isEmpty
        )
    }

    // MARK: - 两个用户可见的场景

    @Test("同日多源：分轨解释差异，一个字都不提哪个更准")
    func multiSourceCardExplainsWithoutPickingAWinner() throws {
        var state = AsterState.production
        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: day(15),
                    hrvObservations: [
                        observation(52, .rmssd, "Google Health / Fitbit", at: day(15, hour: 7)),
                        observation(65, .sdnn, "Apple Health", at: day(15, hour: 8)),
                        observation(44, .rmssd, "臂带", at: day(15, hour: 6)),
                    ],
                    sources: ["Google Health / Fitbit", "Apple Health", "臂带"]
                ),
            ],
            calendar: calendar
        )

        let candidate = try #require(
            AgentRuleEngine.evaluateHRVMultiSource(
                AgentRuleContext(
                    events: AgentEventLog(),
                    moodCheckIns: [],
                    reminderInbox: ReminderInbox(),
                    recentWorkoutCount: 0,
                    healthHistory: state.healthHistory,
                    now: day(15, hour: 12),
                    calendar: calendar
                )
            )
        )
        #expect(candidate.facts["sourceCount"] == "3")
        #expect(candidate.facts["trackCount"] == "2")  // RMSSD 一轨、SDNN 一轨
        #expect(candidate.facts["reason"] == Comparability.Reason.differentStatistic.rawValue)
        #expect(!(candidate.facts["citation"] ?? "").isEmpty)

        let draft = try #require(AgentTemplateComposer.compose(candidate))
        // 三个读数都要出现在卡上——分轨展示的意思是都看得见
        for reading in ["44", "52", "65"] {
            #expect(draft.body.contains(reading))
        }
        // 不选赢家：文案里不许出现"更准/真实值"这类结论
        for banned in ["更准", "更可信", "真实值", "以.*为准"] {
            #expect(draft.body.range(of: banned, options: .regularExpression) == nil)
        }
    }

    @Test("同一来源重复同步不算多源，不发卡")
    func repeatedSyncFromOneSourceIsNotMultiSource() {
        var state = AsterState.production
        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: day(15),
                    hrvObservations: [
                        observation(52, .rmssd, "臂带", at: day(15, hour: 6)),
                        observation(53, .rmssd, "臂带", at: day(15, hour: 7)),
                    ],
                    sources: ["臂带"]
                ),
            ],
            calendar: calendar
        )
        #expect(
            AgentRuleEngine.evaluateHRVMultiSource(
                AgentRuleContext(
                    events: AgentEventLog(), moodCheckIns: [],
                    reminderInbox: ReminderInbox(), recentWorkoutCount: 0,
                    healthHistory: state.healthHistory,
                    now: day(15, hour: 12), calendar: calendar
                )
            ) == nil
        )
    }

    @Test("换源：说基线要重学，不说新设备更准")
    func sourceChangeSaysRelearnNotBetter() throws {
        var state = AsterState.production
        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: day(14),
                    hrvObservations: [observation(44, .rmssd, "臂带", at: day(14, hour: 6))],
                    sources: ["臂带"]
                ),
                DailyHealthRecord(
                    date: day(15),
                    hrvObservations: [
                        observation(52, .rmssd, "Google Health / Fitbit", at: day(15, hour: 7)),
                    ],
                    sources: ["Google Health / Fitbit"]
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
        #expect(candidate.facts["previousSource"] == "臂带")
        #expect(candidate.facts["currentSource"] == "Google Health / Fitbit")

        let draft = try #require(AgentTemplateComposer.compose(candidate))
        #expect(draft.body.contains("臂带"))
        // 换源卡必须把"不选赢家"写在明面上：换设备最容易被读成"升级了"，
        // 不明说就等于默认了。
        #expect(draft.body.contains("不是说新设备更准"))
        #expect(!draft.body.contains("更可信"))
        #expect(!draft.body.contains("真实值"))
    }

    @Test("同一来源连着两天不算换源")
    func sameSourceAcrossDaysIsNotAChange() {
        var state = AsterState.production
        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: day(14),
                    hrvObservations: [observation(44, .rmssd, "臂带", at: day(14, hour: 6))],
                    sources: ["臂带"]
                ),
                DailyHealthRecord(
                    date: day(15),
                    hrvObservations: [observation(46, .rmssd, "臂带", at: day(15, hour: 6))],
                    sources: ["臂带"]
                ),
            ],
            calendar: calendar
        )
        #expect(
            AgentRuleEngine.evaluateHRVSourceChange(
                AgentRuleContext(
                    events: AgentEventLog(), moodCheckIns: [],
                    reminderInbox: ReminderInbox(), recentWorkoutCount: 0,
                    healthHistory: state.healthHistory,
                    now: day(15, hour: 12), calendar: calendar
                )
            ) == nil
        )
    }

    // MARK: - 三源端到端示例

    @Test("三源并存：基线按口径隔离，裁决与卡片同时成立")
    func threeSourceEndToEnd() throws {
        var state = AsterState.production
        // 前 14 天只有臂带 RMSSD，基线由它建立
        state.mergeHealthHistory(
            (1...14).map { d in
                DailyHealthRecord(
                    date: day(d),
                    sleepMinutes: 430,
                    hrvObservations: [
                        observation(44 + (d % 3), .rmssd, "臂带", at: day(d, hour: 6)),
                    ],
                    restingHeartRate: 58,
                    sources: ["臂带"]
                )
            },
            calendar: calendar
        )
        // 第 15 天三条一起来
        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: day(15),
                    hrvObservations: [
                        observation(45, .rmssd, "臂带", at: day(15, hour: 6)),
                        observation(52, .rmssd, "Google Health / Fitbit", at: day(15, hour: 7)),
                        observation(65, .sdnn, "Apple Health", at: day(15, hour: 8)),
                    ],
                    sources: ["臂带", "Google Health / Fitbit", "Apple Health"]
                ),
            ],
            calendar: calendar
        )

        let today = try #require(state.healthHistory.last)
        #expect(today.hrvObservations.count == 3)
        // 多源日挑一条（手表优先），但分轨解释仍然是下面这张卡的事
        #expect(today.hrvMilliseconds != nil)

        // 基线只收同口径的历史，SDNN 那条永远进不来
        let rmssdBaseline = DailyHealthRecord.comparableHRVValues(
            in: state.healthHistory.dropLast(),
            matching: .rmssd
        )
        #expect(rmssdBaseline.count == 14)
        #expect(
            DailyHealthRecord.comparableHRVValues(
                in: state.healthHistory.dropLast(), matching: .sdnn
            ).isEmpty
        )

        let candidates = AgentRuleEngine.evaluate(
            AgentRuleContext(
                events: AgentEventLog(), moodCheckIns: [],
                reminderInbox: ReminderInbox(), recentWorkoutCount: 0,
                healthHistory: state.healthHistory,
                now: day(15, hour: 12), calendar: calendar
            )
        )
        #expect(candidates.contains { $0.ruleID == AgentRuleEngine.ruleHRVMultiSourceID })
    }
}
