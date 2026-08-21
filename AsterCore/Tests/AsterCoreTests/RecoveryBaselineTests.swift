import Foundation
import Testing
@testable import AsterCore

@Suite("Recovery score against a personal baseline", .pinnedChinese)
struct RecoveryBaselineTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }()

    private let today: Date

    init() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        today = calendar.date(
            from: DateComponents(year: 2026, month: 8, day: 6)
        ) ?? Date()
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: -offset, to: today) ?? today
    }

    /// HRV 基线活在对数尺度上。测试关心的是「中位数对应哪个毫秒读数」，
    /// 换算回来再比——exp(log(x)) 差着最后一位，不能直接和整数比相等。
    private func hrvCenterMilliseconds(_ baseline: RecoveryBaseline) -> Double? {
        baseline.hrv.map { exp($0.center) }
    }

    /// 一个 HRV 常年 35 毫秒、静息心率常年 62 的人。数值围绕中位数小幅抖动，
    /// 这样 MAD 才不为零，`robustZ` 才算得出来。
    private func steadyHistory(days: Int = 10) -> [DailyHealthRecord] {
        // 三组的中位数分别是 35 / 62 / 435，取整数是为了让「正好落在中位数上」
        // 这件事在断言里写得出来。
        let hrv = [30, 35, 40, 33, 38, 35, 32, 37, 35, 36]
        let rhr = [58, 62, 66, 60, 64, 62, 59, 65, 62, 63]
        let sleep = [430, 435, 420, 440, 435, 450, 430, 440, 435, 445]
        return (0..<days).map { index in
            DailyHealthRecord(
                date: day(days - index),
                sleepMinutes: sleep[index % sleep.count],
                hrvMilliseconds: hrv[index % hrv.count],
                hrvMethod: .sdnn,
                restingHeartRate: rhr[index % rhr.count]
            )
        }
    }

    @Test("sitting on your own median scores 一般, not 低")
    func ownMedianScoresFair() {
        // 这是换口径的全部理由。旧算法把 35 毫秒线性映射成 25 分，
        // 于是一个 HRV 天生就低的人，无论今天状态多好，永远是「低」。
        let baseline = RecoveryBaseline.make(
            history: steadyHistory(),
            excluding: today,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 435,
                hrvMilliseconds: 35,
                hrvMethod: .sdnn,
                restingHeartRate: 62,
                steps: 6_000
            ),
            baseline: baseline
        )
        #expect(assessment.score == 55)
        #expect(assessment.level == .fair)
        #expect(assessment.level?.title == "一般")
        #expect(assessment.usesPersonalBaseline)

        let old = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 435,
                hrvMilliseconds: 35,
                hrvMethod: .sdnn,
                restingHeartRate: 62,
                steps: 6_000
            )
        )
        #expect(old.contributions.first { $0.kind == .hrv }?.score == 25)
    }

    @Test("resting heart rate runs the other way: lower than usual scores higher")
    func restingHeartRateIsInverted() {
        let baseline = RecoveryBaseline.make(
            history: steadyHistory(),
            excluding: today,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        func score(restingHeartRate: Int) -> Int? {
            DailyHealthRecord.recoveryAssessment(
                for: LiveHealthSummary(
                    sleepMinutes: nil,
                    hrvMilliseconds: nil,
                    restingHeartRate: restingHeartRate,
                    steps: nil
                ),
                baseline: baseline
            )
            .contributions
            .first { $0.kind == .restingHeartRate }?
            .score
        }
        let low = score(restingHeartRate: 58)
        let median = score(restingHeartRate: 62)
        let high = score(restingHeartRate: 66)
        #expect(median == 55)
        #expect((low ?? 0) > 55)
        #expect((high ?? 100) < 55)
    }

    @Test("HRV runs the usual way: higher than usual scores higher")
    func hrvFollowsTheReading() {
        let baseline = RecoveryBaseline.make(
            history: steadyHistory(),
            excluding: today,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        func score(hrv: Int) -> Int? {
            DailyHealthRecord.recoveryAssessment(
                for: LiveHealthSummary(
                    sleepMinutes: nil,
                    hrvMilliseconds: hrv,
                    hrvMethod: .sdnn,
                    restingHeartRate: nil,
                    steps: nil
                ),
                baseline: baseline
            )
            .contributions
            .first { $0.kind == .hrv }?
            .score
        }
        #expect(score(hrv: 35) == 55)
        #expect((score(hrv: 41) ?? 0) > 55)
        #expect((score(hrv: 29) ?? 100) < 55)
    }

    @Test("catch-up sleep is capped, not rewarded as best-ever recovery")
    func sleepUpsideIsCapped() {
        let baseline = RecoveryBaseline.make(
            history: steadyHistory(),
            excluding: today,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        func score(sleepMinutes: Int) -> Int? {
            DailyHealthRecord.recoveryAssessment(
                for: LiveHealthSummary(
                    sleepMinutes: sleepMinutes,
                    hrvMilliseconds: nil,
                    restingHeartRate: nil,
                    steps: nil
                ),
                baseline: baseline
            )
            .contributions
            .first { $0.kind == .sleep }?
            .score
        }
        let capped = Int(
            (
                RecoveryBaseline.centerScore
                    + RecoveryBaseline.sleepUpsideCapInRobustZ
                    * RecoveryBaseline.scorePerRobustZ
            ).rounded()
        )
        // 睡满 12 小时不该算成状态最佳的一天——那多半是在还债。
        #expect(score(sleepMinutes: 720) == capped)
        #expect(score(sleepMinutes: 600) == capped)
        // 少睡照常扣分，不封顶。
        #expect((score(sleepMinutes: 300) ?? 100) < 55)
    }

    @Test("without enough history it falls back and says so")
    func fallsBackBelowTheMinimum() {
        let short = Array(steadyHistory().suffix(RecoveryBaseline.minimumDays - 1))
        let baseline = RecoveryBaseline.make(
            history: short,
            excluding: today,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 435,
                hrvMilliseconds: 35,
                hrvMethod: .sdnn,
                restingHeartRate: 62,
                steps: nil
            ),
            baseline: baseline
        )
        #expect(!assessment.usesPersonalBaseline)
        #expect(assessment.contributions.allSatisfy { !$0.usesPersonalBaseline })
        // 同一个分数在两种口径下含义不同，说明里必须写明用的是哪一种。
        #expect(
            assessment.contributions.allSatisfy {
                $0.explanation.contains("通用区间") || $0.explanation.contains("本产品自定")
            }
        )
    }

    @Test("today's own reading is kept out of the baseline it is judged against")
    func todayIsExcludedFromItsOwnBaseline() {
        // 基线短的时候这件事最要命：只有三天历史时，今天那条占样本的四分之一，
        // 让它进自己的基线等于把偏离往零的方向拉。历史长了中位数本来就抗单点，
        // 所以这里刻意用最短的那种情况。
        let history = [
            DailyHealthRecord(date: day(3), hrvMilliseconds: 34, hrvMethod: .sdnn),
            DailyHealthRecord(date: day(2), hrvMilliseconds: 35, hrvMethod: .sdnn),
            DailyHealthRecord(date: day(1), hrvMilliseconds: 36, hrvMethod: .sdnn),
            DailyHealthRecord(date: today, hrvMilliseconds: 50, hrvMethod: .sdnn),
        ]
        let excluded = RecoveryBaseline.make(
            history: history,
            excluding: today,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        let contaminated = RecoveryBaseline.make(
            history: history,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        #expect(abs((hrvCenterMilliseconds(excluded) ?? 0) - 35) < 0.001)
        #expect(excluded.dayCount == 3)
        // 让今天那条 50 进来，中位数就被它拉高了——这正是要防的。
        // 换算回毫秒是 35 和 36 的几何平均 √(35×36)≈35.50，不是算术平均，
        // 差别来自取对数本身。
        #expect(abs((hrvCenterMilliseconds(contaminated) ?? 0) - 35.496) < 0.01)
        #expect(contaminated.dayCount == 4)
    }

    @Test("the four tiers line up with the boundaries the copy promises")
    func tierBoundaries() {
        #expect(RecoveryLevel(score: 100) == .excellent)
        #expect(RecoveryLevel(score: 85) == .excellent)
        #expect(RecoveryLevel(score: 84) == .good)
        #expect(RecoveryLevel(score: 65) == .good)
        #expect(RecoveryLevel(score: 64) == .fair)
        #expect(RecoveryLevel(score: 35) == .fair)
        #expect(RecoveryLevel(score: 34) == .low)
        #expect(RecoveryLevel(score: 0) == .low)
        #expect(RecoveryLevel.allCases.map(\.title) == ["低", "一般", "良好", "优"])
        // 基线正中间必须落在「一般」，否则和「处于个人常规范围」这句话对不上。
        #expect(RecoveryLevel(score: Int(RecoveryBaseline.centerScore)) == .fair)
    }

    @Test("a constant reading has no variability to judge against, so it falls back")
    func zeroVariabilityFallsBack() {
        // 十天 HRV 一模一样时 MAD 为 0，robustZ 无从计算。这时给个凭空的
        // 55 分比退回固定区间更糟——那等于假装比过了。
        let flat = (0..<10).map {
            DailyHealthRecord(date: day(10 - $0), hrvMilliseconds: 50, hrvMethod: .sdnn)
        }
        let baseline = RecoveryBaseline.make(
            history: flat,
            excluding: today,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        #expect(baseline.hrv != nil)
        #expect(
            RecoveryBaseline.score(50, against: baseline.hrv, higherIsBetter: true) == nil
        )
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                    sleepMinutes: nil,
                    hrvMilliseconds: 50,
                    hrvMethod: .sdnn,
                    restingHeartRate: nil,
                steps: nil
            ),
            baseline: baseline
        )
        #expect(assessment.contributions.first?.usesPersonalBaseline == false)
    }

    @Test("recomputing history judges each day by the baseline it had at the time")
    func recomputingHistoryUsesThePastOnly() {
        var state = AsterState.preview
        var history = steadyHistory()
        // 最后一天 HRV 塌下去。回算时它必须按前面那段基线判，
        // 而不是让它自己参与自己的基线。
        history.append(
            DailyHealthRecord(
                date: today,
                sleepMinutes: 435,
                hrvMilliseconds: 22,
                hrvMethod: .sdnn,
                restingHeartRate: 62,
                recoveryScore: 88
            )
        )
        state.healthHistory = history

        let changed = state.recomputeRecoveryScores()
        #expect(changed > 0)

        let last = state.healthHistory.last
        #expect(last?.recoveryScore != 88)
        #expect((last?.recoveryScore ?? 100) < 55)
        // 首页那个大数字不在 healthHistory 里，得跟着一起走。
        #expect(state.recovery.score == last?.recoveryScore)
        #expect(state.recovery.status == RecoveryLevel(score: state.recovery.score).title)

        // 最前面几天没有足够的前置历史，退回人群区间——不该因此变成 nil。
        #expect(state.healthHistory.first?.recoveryScore != nil)

        // 幂等：同一份数据再跑一次不该有任何改动。
        var again = state
        #expect(again.recomputeRecoveryScores() == 0)
    }

    @Test("state's live assessment uses the history it already has")
    func stateWiresTheBaselineThrough() {
        var state = AsterState.preview
        state.healthHistory = steadyHistory() + [
            DailyHealthRecord(
                date: today,
                sleepMinutes: 435,
                hrvMilliseconds: 35,
                hrvMethod: .sdnn,
                restingHeartRate: 62
            ),
        ]
        let assessment = state.recoveryAssessment
        #expect(assessment.usesPersonalBaseline)
        #expect(assessment.level == .fair)
        #expect(assessment.contributions.allSatisfy { $0.baselineDayCount >= 3 })
    }

    @Test("mixed HRV methods never share one personal baseline")
    func mixedHRVMethodsAreExcludedFromTheBaseline() {
        let history = [
            DailyHealthRecord(date: day(6), hrvMilliseconds: 10, hrvMethod: .sdnn),
            DailyHealthRecord(date: day(5), hrvMilliseconds: 20, hrvMethod: .sdnn),
            DailyHealthRecord(date: day(4), hrvMilliseconds: 30, hrvMethod: .sdnn),
            DailyHealthRecord(date: day(3), hrvMilliseconds: 1_000, hrvMethod: .rmssd),
            DailyHealthRecord(date: day(2), hrvMilliseconds: 1_000, hrvMethod: .rmssd),
            DailyHealthRecord(date: day(1), hrvMilliseconds: 1_000, hrvMethod: .rmssd),
        ]

        let baseline = RecoveryBaseline.make(
            history: history,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )

        #expect(baseline.hrv?.sampleCount == 3)
        // 只有三条 SDNN 进来了，那三条 1000 ms 的 RMSSD 一条都没混进去。
        #expect(abs((hrvCenterMilliseconds(baseline) ?? 0) - 20) < 0.001)
    }

    // MARK: - Task 1：基线按 (口径, 来源) 隔离

    /// T4 的规则表白纸黑字写着「同口径换来源 → 基线按 method + source
    /// 分开并重新学习」，但取值入口只按 method 过滤，来源照混不误。
    /// 这条测试就是把文档和代码之间那道缝焊上。
    @Test("同口径换来源就重新学基线")
    func sourceSwitchDoesNotReuseTheOldDevice() {
        let band = (1...5).map { offset in
            DailyHealthRecord(
                date: day(offset),
                hrvObservations: [
                    HRVObservation(
                        value: 40 + offset,
                        method: .rmssd,
                        source: HealthSourceID.band,
                        observedAt: day(offset)
                    ),
                ]
            )
        }

        let switched = RecoveryBaseline.make(
            history: band,
            calendar: calendar,
            matchingHRVMethod: .rmssd,
            matchingHRVSource: HealthSourceID.googleFitbit
        )
        let sameSource = RecoveryBaseline.make(
            history: band,
            calendar: calendar,
            matchingHRVMethod: .rmssd,
            matchingHRVSource: HealthSourceID.band
        )

        #expect(switched.hrv == nil, "换了来源就没有可延续的 HRV 基线")
        #expect(sameSource.hrv?.sampleCount == 5)
    }

    /// 旧档只有兼容投影、没有观测。加了来源参数之后不能把它们一并判死——
    /// 那等于升级一次 App 就把所有人的基线清零。
    @Test("来源未知（nil）时退回只按口径，旧档基线不被清零")
    func unknownSourceFallsBackToMethodOnly() {
        let legacy = (1...5).map { offset in
            DailyHealthRecord(
                date: day(offset),
                hrvMilliseconds: 40 + offset,
                hrvMethod: .rmssd
            )
        }
        let baseline = RecoveryBaseline.make(
            history: legacy,
            calendar: calendar,
            matchingHRVMethod: .rmssd,
            matchingHRVSource: nil
        )
        #expect(baseline.hrv?.sampleCount == 5)
    }

    /// 多源日的兼容投影是 nil。基线若从投影取值，整个多源日会被丢掉——
    /// 而那恰恰是三源用户的每一天。
    @Test("多源日的观测仍进得了各自来源的基线")
    func multiSourceDaysStillFeedTheirOwnBaselines() {
        let history = (1...5).map { offset in
            DailyHealthRecord(
                date: day(offset),
                hrvObservations: [
                    HRVObservation(
                        value: 40 + offset, method: .rmssd,
                        source: HealthSourceID.band, observedAt: day(offset)
                    ),
                    HRVObservation(
                        value: 60 + offset, method: .sdnn,
                        source: HealthSourceID.appleHealth, observedAt: day(offset)
                    ),
                ]
            )
        }
        // 每天都是多源日：投影挑手表那条（这里没有 Fitbit，臂带优先于
        // Apple Health），但基线仍按来源+口径分轨——这条测的就是分轨。
        #expect(history.allSatisfy { $0.hrvMilliseconds != nil })
        #expect(history.allSatisfy { $0.hrvMethod == .rmssd })

        let band = RecoveryBaseline.make(
            history: history, calendar: calendar,
            matchingHRVMethod: .rmssd, matchingHRVSource: HealthSourceID.band
        )
        let apple = RecoveryBaseline.make(
            history: history, calendar: calendar,
            matchingHRVMethod: .sdnn, matchingHRVSource: HealthSourceID.appleHealth
        )
        #expect(band.hrv?.sampleCount == 5)
        #expect(apple.hrv?.sampleCount == 5)
        #expect(band.hrv?.center != apple.hrv?.center)
    }
}

/// v3 的两处改动：HRV 在对数尺度上比基线，三项加权而非等权平均。
@Suite("Recovery v3: weighted composition and log-scale HRV", .pinnedChinese)
struct RecoveryCompositionTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }()

    private let today: Date

    init() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        today = calendar.date(
            from: DateComponents(year: 2026, month: 8, day: 6)
        ) ?? Date()
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: -offset, to: today) ?? today
    }

    /// 一个 HRV 常年 35 毫秒的人，历史长到基线可信。
    private func steadyHistory(days: Int = 12) -> [DailyHealthRecord] {
        let hrv = [30, 35, 40, 33, 38, 35, 32, 37, 35, 36]
        let rhr = [58, 62, 66, 60, 64, 62, 59, 65, 62, 63]
        let sleep = [430, 435, 420, 440, 435, 450, 430, 440, 435, 445]
        return (0..<days).map { index in
            DailyHealthRecord(
                date: day(days - index),
                sleepMinutes: sleep[index % sleep.count],
                hrvMilliseconds: hrv[index % hrv.count],
                hrvMethod: .sdnn,
                restingHeartRate: rhr[index % rhr.count]
            )
        }
    }

    // MARK: - 加权合成

    /// 走人群区间路径（无基线），因为那条路上每项的分数是可以手推的，
    /// 断言里才写得出确切的期望值。
    ///
    /// 人群区间：睡眠 420–540 分钟满分，短于 420 每 3 分钟扣 1 分；
    /// HRV(SDNN) 20–80 ms 线性映射；静息心率 40–90 bpm 反向线性映射。
    @Test(
        "weighted, not averaged: HRV moves the total more than sleep does",
        arguments: [
            // (睡眠分钟, HRV ms, 静息心率, 三项各自分数, 加权总分, 等权总分)
            (480, 20, 90, "100/0/0", 20, 33),
            (480, 80, 40, "100/100/100", 100, 100),
            (300, 80, 65, "60/100/50", 77, 70),
            (480, 20, 65, "100/0/50", 35, 50),
        ]
    )
    func weightedComposition(
        sleepMinutes: Int,
        hrv: Int,
        restingHeartRate: Int,
        componentScores: String,
        expectedWeighted: Int,
        equalWeightWouldBe: Int
    ) {
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: sleepMinutes,
                hrvMilliseconds: hrv,
                hrvMethod: .sdnn,
                restingHeartRate: restingHeartRate,
                steps: 6_000
            )
        )
        #expect(assessment.score == expectedWeighted)
        // 同时钉住「这确实和等权不同」，否则权重改成 1/3 这条测试照样过。
        if expectedWeighted != equalWeightWouldBe {
            #expect(assessment.score != equalWeightWouldBe)
        }
        // 每项分数也钉住，这样总分错了能一眼看出是权重错还是分项错。
        let actual = [MetricKind.sleep, .hrv, .restingHeartRate]
            .compactMap { kind in
                assessment.contributions.first { $0.kind == kind }?.score
            }
            .map(String.init)
            .joined(separator: "/")
        #expect(actual == componentScores)
    }

    @Test("the parts add up to the whole")
    func contributionsSumToScore() {
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 300,
                hrvMilliseconds: 80,
                hrvMethod: .sdnn,
                restingHeartRate: 65,
                steps: 6_000
            )
        )
        let summed = assessment.contributions.reduce(0.0) { $0 + $1.contribution }
        #expect(abs(summed - Double(assessment.score ?? 0)) < 0.5)
        // 权重是归一化过的：三项齐时相加得 1。
        let weights = assessment.contributions.reduce(0.0) { $0 + $1.weight }
        #expect(abs(weights - 1.0) < 0.0001)
    }

    @Test("a missing metric renormalises the rest instead of docking the total")
    func missingMetricRenormalises() {
        // 只有睡眠和静息心率：0.20 和 0.30 分掉整个 100 分，
        // 于是静息心率占 0.6、睡眠占 0.4。
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 480,
                hrvMilliseconds: nil,
                restingHeartRate: 90,
                steps: 6_000
            )
        )
        #expect(assessment.contributions.count == 2)
        #expect(assessment.score == 40)
        let sleep = assessment.contributions.first { $0.kind == .sleep }
        let rhr = assessment.contributions.first { $0.kind == .restingHeartRate }
        #expect(abs((sleep?.weight ?? 0) - 0.4) < 0.0001)
        #expect(abs((rhr?.weight ?? 0) - 0.6) < 0.0001)
    }

    @Test("one metric alone is not a recovery score")
    func singleMetricScoresNothing() {
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 480,
                hrvMilliseconds: nil,
                restingHeartRate: nil,
                steps: 6_000
            )
        )
        #expect(assessment.score == nil)
        #expect(assessment.confidence == .unavailable)
    }

    // MARK: - 对数尺度的 HRV

    /// 取对数要解决的就是这件事：在原始毫秒尺度上，「比平时高 15」和
    /// 「比平时低 15」看起来对称，但 HRV 分布右偏——同一个人偶尔冒一条
    /// 特别高的读数很常见，掉到同样距离的低位却罕见得多，是更强的信号。
    ///
    /// 对数尺度把它摆正：基线 35 时，掉到 20 的偏离幅度大于升到 50。
    @Test("a drop below baseline weighs more than an equal-sized rise above it")
    func logScaleMakesDropsWeighMore() {
        let baseline = RecoveryBaseline.make(
            history: steadyHistory(),
            excluding: today,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        func hrvScore(_ milliseconds: Int) -> Int {
            let assessment = DailyHealthRecord.recoveryAssessment(
                for: LiveHealthSummary(
                    sleepMinutes: 435,
                    hrvMilliseconds: milliseconds,
                    hrvMethod: .sdnn,
                    restingHeartRate: 62,
                    steps: 6_000
                ),
                baseline: baseline
            )
            return assessment.contributions.first { $0.kind == .hrv }?.score ?? -1
        }

        let center = RecoveryBaseline.centerScore  // 55
        let up = Double(hrvScore(50)) - center     // 比基线 35 高 15
        let down = center - Double(hrvScore(20))   // 比基线 35 低 15

        #expect(up > 0)
        #expect(down > 0)
        // 下行的幅度更大，这正是取对数带来的修正。
        #expect(down > up)
    }

    @Test("sitting exactly on the log-scale median still scores 一般")
    func medianStillScoresFair() {
        // 对数是单调变换，中位数的对数就是对数的中位数——正好落在基线上
        // 的那一天不受影响，仍然是 55。这条钉住的是「v3 没有平移分数」。
        let baseline = RecoveryBaseline.make(
            history: steadyHistory(),
            excluding: today,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 435,
                hrvMilliseconds: 35,
                hrvMethod: .sdnn,
                restingHeartRate: 62,
                steps: 6_000
            ),
            baseline: baseline
        )
        #expect(assessment.contributions.first { $0.kind == .hrv }?.score == 55)
        #expect(assessment.score == 55)
    }

    @Test("a non-positive HRV reading has no logarithm and stays out")
    func nonPositiveHRVIsRejected() {
        #expect(RecoveryBaseline.hrvBaselineValue(0) == nil)
        #expect(RecoveryBaseline.hrvBaselineValue(-5) == nil)
        #expect(RecoveryBaseline.hrvScore(0, against: nil) == nil)
    }

    // MARK: - 旗标与置信度

    @Test("no baseline means the population fallback says so")
    func populationFallbackIsFlagged() {
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 435,
                hrvMilliseconds: 35,
                hrvMethod: .sdnn,
                restingHeartRate: 62,
                steps: 6_000
            )
        )
        #expect(assessment.flags.contains(.populationFallback))
        // 三项都在，但全是人群区间凑的——凭据数量够，质量不够。
        #expect(assessment.availableEvidenceCount == assessment.expectedEvidenceCount)
        #expect(assessment.confidence == .medium)
    }

    @Test("a baseline shorter than a week is used but flagged")
    func shortBaselineIsFlagged() {
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 435,
                hrvMilliseconds: 35,
                hrvMethod: .sdnn,
                restingHeartRate: 62,
                steps: 6_000
            ),
            baseline: RecoveryBaseline.make(
                history: Array(steadyHistory(days: 4)),
                excluding: today,
                calendar: calendar,
                matchingHRVMethod: .sdnn
            )
        )
        #expect(assessment.flags.contains(.shortBaseline))
        #expect(assessment.confidence == .medium)
    }

    @Test("a full trusted baseline earns high confidence and no quality flags")
    func trustedBaselineEarnsHighConfidence() {
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 435,
                hrvMilliseconds: 35,
                hrvMethod: .sdnn,
                restingHeartRate: 62,
                steps: 6_000
            ),
            baseline: RecoveryBaseline.make(
                history: steadyHistory(),
                excluding: today,
                calendar: calendar,
                matchingHRVMethod: .sdnn
            )
        )
        #expect(!assessment.flags.contains { $0.affectsConfidence })
        #expect(assessment.confidence == .high)
    }

    /// 文献共识：比基线高 5 bpm 是过度训练/患病的强信号。
    /// 它进解释，不压置信度——身体确实有话说，不是数据有问题。
    @Test("resting heart rate 5 bpm over baseline is flagged but keeps confidence")
    func elevatedRestingHeartRateIsPhysiologyNotNoise() {
        let baseline = RecoveryBaseline.make(
            history: steadyHistory(),
            excluding: today,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 435,
                hrvMilliseconds: 35,
                hrvMethod: .sdnn,
                // 基线中位数 62，+5 正好触线
                restingHeartRate: 67,
                steps: 6_000
            ),
            baseline: baseline
        )
        #expect(assessment.flags.contains(.restingHeartRateElevated))
        #expect(!RecoveryFlag.restingHeartRateElevated.affectsConfidence)
        #expect(assessment.confidence == .high)
    }

    @Test("an HRV reading with no known method is flagged, not silently dropped")
    func unknownHRVMethodIsFlagged() {
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 435,
                hrvMilliseconds: 35,
                hrvMethod: nil,
                restingHeartRate: 62,
                steps: 6_000
            )
        )
        #expect(!assessment.contributions.contains { $0.kind == .hrv })
        #expect(assessment.flags.contains(.hrvMethodUnknown))
    }
}

/// 多日趋势旗：只提示，不改分。
@Suite("Recovery: multi-day HRV decline is a flag, never a score change", .pinnedChinese)
struct RecoveryDeclineFlagTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }()

    private let today: Date

    init() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        today = calendar.date(
            from: DateComponents(year: 2026, month: 8, day: 6)
        ) ?? Date()
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: -offset, to: today) ?? today
    }

    /// 前 10 天稳定在 35 附近，最后 `trailing` 条按给定值收尾。
    /// 收尾那几条既进基线，也是「昨天」的来源。
    private func history(trailing: [Int]) -> [DailyHealthRecord] {
        let steady = [30, 35, 40, 33, 38, 35, 32, 37, 35, 36]
        // 睡眠和静息心率也要有波动：读数恒定时 MAD 为 0，那两项会退回人群
        // 区间并点亮 `.populationFallback`，把置信度压成「中」——那样这个
        // fixture 就测不了「生理旗不压置信度」这件事了。
        let sleep = [430, 435, 420, 440, 435, 450, 430, 440, 435, 445]
        let rhr = [58, 62, 66, 60, 64, 62, 59, 65, 62, 63]
        let values = steady + trailing
        return values.enumerated().map { index, hrv in
            DailyHealthRecord(
                date: day(values.count - index),
                sleepMinutes: sleep[index % sleep.count],
                hrvMilliseconds: hrv,
                hrvMethod: .sdnn,
                restingHeartRate: rhr[index % rhr.count]
            )
        }
    }

    private func assess(todayHRV: Int, trailing: [Int]) -> RecoveryAssessment {
        let baseline = RecoveryBaseline.make(
            history: history(trailing: trailing),
            excluding: today,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        return DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 435,
                hrvMilliseconds: todayHRV,
                hrvMethod: .sdnn,
                restingHeartRate: 62,
                steps: 6_000
            ),
            baseline: baseline
        )
    }

    @Test(
        "two consecutive low days raise the flag; one alone does not",
        arguments: [
            // (今天 HRV, 昨天 HRV, 该不该点旗)
            (22, 22, true),    // 连着两天深跌
            (22, 35, false),   // 今天跌，昨天正常 → 抖动，不是趋势
            (35, 22, false),   // 昨天跌，今天回来了 → 已经恢复
            (35, 35, false),   // 都正常
            (50, 22, false),   // 今天反弹得更高
        ]
    )
    func consecutiveDeclineRaisesFlag(
        todayHRV: Int,
        yesterdayHRV: Int,
        expected: Bool
    ) {
        let assessment = assess(todayHRV: todayHRV, trailing: [yesterdayHRV])
        #expect(assessment.flags.contains(.hrvDecliningMultiDay) == expected)
    }

    /// 这条是 B 方案的全部意义：旗亮不亮，分数一模一样。
    @Test("raising the flag does not move the score by a single point")
    func flagNeverMovesTheScore() {
        // 同样的今天读数（22），只有「昨天」不同：一个连跌，一个是孤立的一天。
        let declining = assess(todayHRV: 22, trailing: [22])
        let isolated = assess(todayHRV: 22, trailing: [35])

        #expect(declining.flags.contains(.hrvDecliningMultiDay))
        #expect(!isolated.flags.contains(.hrvDecliningMultiDay))

        // 基线本身会因为收尾那条读数不同而略有差别，所以不能直接比总分。
        // 要钉的是：给定同一条基线，点不点旗对分数没有任何影响。
        let baseline = RecoveryBaseline.make(
            history: history(trailing: [22]),
            excluding: today,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        func score(_ hrv: Int) -> Int? {
            DailyHealthRecord.recoveryAssessment(
                for: LiveHealthSummary(
                    sleepMinutes: 435,
                    hrvMilliseconds: hrv,
                    hrvMethod: .sdnn,
                    restingHeartRate: 62,
                    steps: 6_000
                ),
                baseline: baseline
            )
            .contributions.first { $0.kind == .hrv }?.score
        }
        // 同一条基线下，HRV 分只由今天这一条读数决定——和昨天低不低无关。
        #expect(score(22) == RecoveryBaseline.hrvScore(22, against: baseline.hrv))
        #expect(score(35) == RecoveryBaseline.hrvScore(35, against: baseline.hrv))
    }

    @Test("a physiology flag never costs confidence")
    func declineDoesNotCostConfidence() {
        let assessment = assess(todayHRV: 22, trailing: [22])
        #expect(assessment.flags.contains(.hrvDecliningMultiDay))
        #expect(!RecoveryFlag.hrvDecliningMultiDay.affectsConfidence)
        #expect(assessment.confidence == .high)
    }

    @Test("without yesterday's reading there is no trend to report")
    func noPriorReadingNoFlag() {
        let baseline = RecoveryBaseline.make(
            history: [],
            excluding: today,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        #expect(baseline.recentHRVBaselineValues.isEmpty)
        #expect(baseline.hrv == nil)
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 435,
                hrvMilliseconds: 22,
                hrvMethod: .sdnn,
                restingHeartRate: 62,
                steps: 6_000
            ),
            baseline: baseline
        )
        #expect(!assessment.flags.contains(.hrvDecliningMultiDay))
    }

    /// 基线读数完全一致时没有波动可参照，`robustZ` 算不出来——那时不点旗，
    /// 而不是当作「跌了」。
    @Test("a flat baseline has no variation to fall below")
    func flatBaselineRaisesNothing() {
        let flat = (0..<8).map { index in
            DailyHealthRecord(
                date: day(8 - index),
                sleepMinutes: 435,
                hrvMilliseconds: 40,
                hrvMethod: .sdnn,
                restingHeartRate: 62
            )
        }
        let baseline = RecoveryBaseline.make(
            history: flat,
            excluding: today,
            calendar: calendar,
            matchingHRVMethod: .sdnn
        )
        #expect(baseline.hrv?.scale == 0)
        let declining = RecoveryBaseline.isHRVDeclining(
            today: 10,
            recent: baseline.recentHRVBaselineValues,
            against: try! #require(baseline.hrv)
        )
        #expect(!declining)
    }
}

/// 常量改了，说明文案不许留着旧数字。
///
/// 这一轮把 `windowDays` 从 14 拉到 28，翻出五处文案把 14 抄在里面——
/// 代码改完它们就成了假话，而没有任何东西会报警。加这条测试就是为了
/// 下次不用靠人记得：文案里的天数必须和常量对得上。
@Suite("Recovery copy never contradicts the constants", .pinnedChinese)
struct RecoveryCopyConsistencyTests {
    /// 说明文里提到基线天数的所有 key。新增这类文案时往表里加一行。
    private static let keysMentioningWindow = [
        "metricTopic.recovery.whatItIs",
        "metricTopic.hrv.appPipeline",
        "metricTopic.hrv.scoreRule",
        "metricTopic.recovery.influence.shortSleep",
    ]

    @Test(
        "every sentence that quotes the baseline window quotes the current one",
        arguments: keysMentioningWindow
    )
    func copyQuotesCurrentWindow(key: String) {
        let window = RecoveryBaseline.windowDays
        for language in AppLanguage.allCases {
            let copy = L(key, language: language)
            #expect(copy != key, "\(key) 在 \(language) 表里没有定义")
            // 提到天数就必须是当前这个。不提天数的语言版本不强求。
            let mentionsSomeWindow = copy.contains("天") || copy.lowercased().contains("day")
            guard mentionsSomeWindow else { continue }
            #expect(
                copy.contains("\(window)"),
                "\(key)（\(language)）说了基线天数，但不是当前的 \(window)：\(copy)"
            )
        }
    }

    /// 分数换算的两个常量也写进了文案，同样不许漂。
    @Test("the scoring constants in the copy match the code")
    func scoringConstantsMatch() {
        for language in AppLanguage.allCases {
            let rule = L("metricTopic.recovery.scoreRule", language: language)
            #expect(rule.contains("\(Int(RecoveryBaseline.centerScore))"))
            #expect(rule.contains("\(Int(RecoveryBaseline.scorePerRobustZ))"))
        }
    }

    /// 权重是这一轮新写进文案的，改了权重必须同步改文案。
    @Test("the weights quoted in the copy match RecoveryWeight")
    func weightsMatch() {
        for language in AppLanguage.allCases {
            let pipeline = L("metricTopic.recovery.appPipeline", language: language)
            for weight in [
                RecoveryWeight.hrv,
                RecoveryWeight.restingHeartRate,
                RecoveryWeight.sleep,
            ] {
                #expect(
                    pipeline.contains(String(format: "%.2f", weight)),
                    "权重 \(weight) 没有出现在 \(language) 的 appPipeline 文案里"
                )
            }
        }
    }
}
