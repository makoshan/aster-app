import Foundation
import Testing

@testable import AsterCore

/// HRV 口径与证据出处的边界：口径不猜、未知口径不进派生计算、
/// Evidence Pack 带 provenance 且随授权字段一起裁剪。
@Suite("HRV method and evidence provenance")
struct HRVMethodEvidenceTests {
    private let syncedAt = Date(timeIntervalSince1970: 1_785_328_500)

    @Test("an HRV value without a provider method stays untyped")
    func unknownHRVMethodIsNotGuessed() {
        // 手工构造 / 旧存档解出来的摘要没有口径，仍然按未知处理。
        // 真实 API 解析路径会给出 .rmssd，见 AsterStoreTests 里的
        // googleHealthDirectResponsesBuildSummaryOnDevice。
        let summary = GoogleHealthSummary(
            sleepMinutes: nil,
            hrvMilliseconds: 42,
            restingHeartRate: nil,
            steps: nil,
            source: "Google Health",
            deviceNames: [],
            updatedAt: syncedAt
        )
        #expect(summary.hrvMethod == nil)
        #expect(summary.liveHealthSummary.hrvMethod == nil)
    }

    @Test("Apple SDNN and Google RMSSD never share one baseline")
    func appleAndGoogleHRVNeverMix() {
        let calendar = Calendar(identifier: .gregorian)
        func day(_ offset: Int) -> Date {
            calendar.date(byAdding: .day, value: offset, to: syncedAt)!
        }
        // 两个来源各自攒够 3 天，数值差一个量级（RMSSD 通常显著高于 SDNN）。
        let history = (1...3).map {
            DailyHealthRecord(date: day(-$0), hrvMilliseconds: 30, hrvMethod: .sdnn)
        } + (4...6).map {
            DailyHealthRecord(date: day(-$0), hrvMilliseconds: 90, hrvMethod: .rmssd)
        }

        let appleBaseline = RecoveryBaseline.make(
            history: history,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        let googleBaseline = RecoveryBaseline.make(
            history: history,
            calendar: calendar,
            matchingHRVMethod: .rmssd
        )

        // HRV 基线活在对数尺度上（ln 毫秒），换算回毫秒再断言：
        // 两条基线各自守着自己口径的读数，没有互相污染。
        #expect(abs(exp(appleBaseline.hrv?.center ?? 0) - 30) < 0.001)
        #expect(abs(exp(googleBaseline.hrv?.center ?? 0) - 90) < 0.001)
        #expect(appleBaseline.hrv?.sampleCount == 3)
        #expect(googleBaseline.hrv?.sampleCount == 3)
    }

    @Test("a typed Apple HRV summary preserves SDNN into the daily record")
    func typedAppleHRVSummaryPreservesMethod() {
        var state = AsterState.production
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 400,
                hrvMilliseconds: 55,
                hrvMethod: .sdnn,
                restingHeartRate: 58,
                steps: 9_000
            ),
            at: syncedAt,
            source: "Apple Health"
        )
        #expect(state.healthHistory.last?.hrvMilliseconds == 55)
        #expect(state.healthHistory.last?.hrvMethod == .sdnn)
    }

    @Test("unknown-method HRV never joins recovery scoring")
    func unknownMethodHRVDoesNotJoinRecovery() {
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 420,
                hrvMilliseconds: 42,
                restingHeartRate: 60,
                steps: nil
            )
        )
        #expect(!assessment.contributions.contains { $0.kind == .hrv })
        #expect(assessment.missingEvidenceTitles.contains("HRV"))
    }

    @Test("RMSSD without a personal baseline never uses the SDNN fallback range")
    func rmssdNeedsItsOwnBaselineBeforeScoring() {
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 420,
                hrvMilliseconds: 80,
                hrvMethod: .rmssd,
                restingHeartRate: nil,
                steps: nil
            )
        )

        #expect(!assessment.contributions.contains { $0.kind == .hrv })
        #expect(assessment.missingEvidenceTitles.contains("HRV"))
    }

    @Test("comparable HRV values require a known, matching method")
    func comparableValuesFailClosed() {
        let records = [
            DailyHealthRecord(date: syncedAt, hrvMilliseconds: 40, hrvMethod: .sdnn),
            DailyHealthRecord(
                date: syncedAt.addingTimeInterval(86_400),
                hrvMilliseconds: 90,
                hrvMethod: .rmssd
            ),
            DailyHealthRecord(
                date: syncedAt.addingTimeInterval(2 * 86_400),
                hrvMilliseconds: 45
            ),
        ]
        #expect(
            DailyHealthRecord.comparableHRVValues(in: records, matching: .sdnn) == [40]
        )
        #expect(
            DailyHealthRecord.comparableHRVValues(in: records, matching: nil).isEmpty
        )
    }

    @Test("evidence provenance carries HRV method, source and observation date")
    func evidencePacketCarriesProvenance() {
        var state = AsterState.production
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 400,
                hrvMilliseconds: 55,
                hrvMethod: .sdnn,
                restingHeartRate: 58,
                steps: 9_000
            ),
            at: syncedAt,
            source: "Apple Health"
        )
        let packet = HealthEvidencePacket.make(from: state, at: syncedAt)

        #expect(packet.schemaVersion == 5)
        let hrv = packet.provenance.first {
            $0.capabilityID == AIDataCapabilityID.hrv.stableID
        }
        #expect(hrv?.hrvMethod == .sdnn)
        #expect(hrv?.source == "Apple Health")
        #expect(hrv?.observedAt != nil)
    }

    @Test("waiting recovery state exposes neither score nor capability")
    func waitingRecoveryStateSendsNoScore() {
        let packet = HealthEvidencePacket.make(from: AsterState.production)
        #expect(packet.recoveryScore == nil)
        #expect(!packet.availableAICapabilities.contains { $0.id == .recoveryScore })
        #expect(
            !packet.provenance.contains {
                $0.capabilityID == AIDataCapabilityID.recoveryScore.stableID
            }
        )
    }

    @Test("authorized packet drops provenance of unselected fields")
    func authorizedPacketCropsProvenance() throws {
        var state = AsterState.production
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 400,
                hrvMilliseconds: 55,
                hrvMethod: .sdnn,
                restingHeartRate: 58,
                steps: 9_000
            ),
            at: syncedAt,
            source: "Apple Health"
        )
        let authorized = AuthorizedHealthEvidencePacket(
            source: HealthEvidencePacket.make(from: state, at: syncedAt),
            selectedCapabilities: [.steps]
        )

        #expect(authorized.hrvMilliseconds == nil)
        #expect(
            authorized.provenance?.contains {
                $0.capabilityID == AIDataCapabilityID.hrv.stableID
            } != true
        )
        let json = String(
            decoding: try JSONEncoder().encode(authorized),
            as: UTF8.self
        )
        #expect(!json.contains("health.hrv"))
        #expect(!json.contains("sdnn"))
    }

    // MARK: - 本地证据式回答

    private var fullState: AsterState {
        var state = AsterState.production
        // 真实流程里 healthDetails.sleep 由 HealthKit 同步单独写入，
        // apply(health:) 只管指标与历史，测试里照着补齐。
        state.healthDetails.sleep = .summary(
            asleepMinutes: 408,
            source: "Apple Health",
            isLive: true
        )
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 408,
                hrvMilliseconds: 55,
                hrvMethod: .sdnn,
                restingHeartRate: 58,
                steps: 9_000
            ),
            at: syncedAt,
            source: "Apple Health"
        )
        return state
    }

    @Test("a recovery question is answered with observation, evidence and sources")
    func recoveryQuestionGetsEvidenceAnswer() {
        let answer = LocalPrivateAgent.response(
            to: "为什么这几天恢复差？",
            packet: HealthEvidencePacket.make(from: fullState, at: syncedAt),
            language: .chineseSimplified
        )
        #expect(answer.contains("观察"))
        #expect(answer.contains("SDNN"))
        #expect(answer.contains("Apple Health"))
        #expect(answer.contains("睡眠 6 小时 48 分"))
        #expect(answer.contains("可做"))
        #expect(!answer.contains("健康总分为"))
    }

    @Test("unknown-method HRV is shown as a plain reading, never baselined")
    func unknownMethodHRVIsShownWithoutComparison() {
        var state = AsterState.production
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: nil,
                hrvMilliseconds: 42,
                restingHeartRate: nil,
                steps: nil
            ),
            at: syncedAt,
            source: "Google Health"
        )
        let answer = LocalPrivateAgent.response(
            to: "我的恢复状态怎么样",
            packet: HealthEvidencePacket.make(from: state, at: syncedAt),
            language: .chineseSimplified
        )
        #expect(answer.contains("42 ms"))
        #expect(answer.contains("口径未知"))
        #expect(answer.contains("缺失"))
        #expect(!answer.contains("SDNN"))
    }

    @Test("an English question gets an English answer regardless of UI language")
    func englishQuestionGetsEnglishAnswer() {
        let answer = LocalPrivateAgent.response(
            to: "Why is my recovery bad these days",
            packet: HealthEvidencePacket.make(from: fullState, at: syncedAt),
            language: .chineseSimplified
        )
        #expect(answer.contains("Observation"))
        #expect(answer.contains("Evidence"))
        #expect(!answer.contains("观察"))
    }

    @Test("a Chinese question keeps a Chinese answer even in an English UI")
    func chineseQuestionGetsChineseAnswer() {
        let answer = LocalPrivateAgent.response(
            to: "为什么这几天恢复差？",
            packet: HealthEvidencePacket.make(from: fullState, at: syncedAt),
            language: .english
        )
        #expect(answer.contains("观察"))
        #expect(!answer.contains("Observation"))
    }

    @Test("a steps-only day reports activity facts without inventing conclusions")
    func stepsOnlyAnswerStaysFactual() {
        var state = AsterState.production
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: nil,
                hrvMilliseconds: nil,
                restingHeartRate: nil,
                steps: 9_000
            ),
            at: syncedAt,
            source: "Apple Health"
        )
        let answer = LocalPrivateAgent.response(
            to: "今天怎么样",
            packet: HealthEvidencePacket.make(from: state, at: syncedAt),
            language: .chineseSimplified
        )
        #expect(answer.contains("9000") || answer.contains("9,000"))
        #expect(answer.contains("缺失"))
        for banned in ["压力", "疾病", "诊断", "恢复参考 "] {
            #expect(!answer.contains(banned))
        }
    }
}

/// 身体年龄展示区间：必须由文献误差主导，而不是「几项指标内部一致性」。
@Suite("Body age honest interval")
struct BodyAgeIntervalTests {
    @Test("the displayed interval is dominated by the literature RMSE")
    func intervalUsesLiteratureError() {
        let estimate = BiologicalAgeEstimator.estimate(
            chronologicalAge: 40,
            restingHeartRate: 52,
            hrvMilliseconds: 60,
            sleepMinutes: 450,
            steps: 9_000,
            vo2Max: 48
        )
        // 满配时 marginYears 约 ±2.5——那描述的是这几项彼此吻合，
        // 不是离真实生理年龄多远。上屏的半宽必须是文献 RMSE 那一档。
        #expect(estimate.marginYears < 5)
        #expect(estimate.displayMarginYears == BiologicalAgeEstimate.literatureRMSEYears)
        #expect(
            estimate.upperBoundYears - estimate.lowerBoundYears
                >= BiologicalAgeEstimate.literatureRMSEYears
        )
    }

    @Test("a few years of difference is not called older or younger")
    func smallDeltaStaysOnPar() {
        // 差几岁远小于 ±14 的误差条。判定沿用既有设计——误差区间盖住实际
        // 年龄就不假装看得出高低——只是把区间校准到文献量级。
        let estimate = BiologicalAgeEstimator.estimate(
            chronologicalAge: 40,
            restingHeartRate: 52,
            hrvMilliseconds: 60,
            sleepMinutes: 450,
            steps: 9_000,
            vo2Max: 48
        )
        #expect(!estimate.isConfidentlyYounger)
        #expect(!estimate.isConfidentlyOlder)
    }

    // MARK: - 多源日不许把昨天的数当今天的证据

    /// 三处同型缺陷里的最后一处。首页（`refreshMetrics`）和详情页
    /// （`VitalSigns`）都已经修过：`last { $0.hrvMilliseconds != nil }`
    /// 在多源日会跳过今天——因为那天的兼容投影是 nil——于是回落到昨天。
    ///
    /// 这一处比前两处更值得修：它不是显示给人看的，是**发给模型当证据**的。
    /// 模型不会怀疑手里那个数是不是昨天的，它只会拿它推理。
    @Test("多源日不把昨天的 HRV 当今天的证据发给模型")
    func evidencePacketDoesNotFallBackToYesterdayOnMultiSourceDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func day(_ d: Int, hour: Int = 8) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 8, day: d, hour: hour))!
        }

        var state = AsterState.production
        state.mergeHealthHistory(
            [
                // 昨天：单源，投影得出 58
                DailyHealthRecord(
                    date: day(14),
                    hrvObservations: [
                        HRVObservation(
                            value: 58, method: .sdnn,
                            source: HealthSourceID.appleHealth, observedAt: day(14, hour: 7)
                        ),
                    ]
                ),
                // 今天：两源，兼容投影是 nil
                DailyHealthRecord(
                    date: day(15),
                    hrvObservations: [
                        HRVObservation(
                            value: 44, method: .rmssd,
                            source: HealthSourceID.band, observedAt: day(15, hour: 6)
                        ),
                        HRVObservation(
                            value: 65, method: .sdnn,
                            source: HealthSourceID.appleHealth, observedAt: day(15, hour: 7)
                        ),
                    ]
                ),
            ],
            calendar: calendar
        )

        let packet = HealthEvidencePacket.make(
            from: state, at: day(15, hour: 12), calendar: calendar
        )
        #expect(
            packet.hrvMilliseconds != 58,
            "58 是昨天的读数。多源日没有单一真值，宁可不给，也不能把陈的当今天的证据"
        )
        #expect(
            packet.hrvMethod != .sdnn || packet.hrvMilliseconds == nil,
            "口径不能跟着那条被回落进来的旧记录走"
        )
    }

    @Test("单源日照常给出今天的 HRV 与口径")
    func evidencePacketStillReportsSingleSourceDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func day(_ d: Int, hour: Int = 8) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 8, day: d, hour: hour))!
        }
        var state = AsterState.production
        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: day(15),
                    hrvObservations: [
                        HRVObservation(
                            value: 65, method: .sdnn,
                            source: HealthSourceID.appleHealth, observedAt: day(15, hour: 7)
                        ),
                    ]
                ),
            ],
            calendar: calendar
        )
        let packet = HealthEvidencePacket.make(
            from: state, at: day(15, hour: 12), calendar: calendar
        )
        #expect(packet.hrvMilliseconds == 65)
        #expect(packet.hrvMethod == .sdnn)
    }
}
