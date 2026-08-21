import Foundation
import Testing
@testable import AsterCore

@Suite("Training impulse")
struct TrainingImpulseTests {
    private static let start = Date(timeIntervalSince1970: 1_786_115_200)

    /// 恒定心率、每 10 秒一个样本，持续 `minutes` 分钟。
    private static func steady(
        bpm: Double, minutes: Int, step: TimeInterval = 10
    ) -> [WorkoutHeartRateSample] {
        stride(from: 0.0, through: Double(minutes) * 60, by: step).map {
            WorkoutHeartRateSample(
                timestamp: start.addingTimeInterval($0),
                beatsPerMinute: bpm,
                source: .externalSensor
            )
        }
    }

    // MARK: - 公式正确性

    @Test("恒定心率下与 Banister 闭式解一致")
    func matchesClosedForm() throws {
        let result = try #require(TrainingImpulse.compute(
            samples: Self.steady(bpm: 150, minutes: 60),
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .male
        ))
        // ratio = (150-60)/(190-60) = 0.6923
        let ratio = 90.0 / 130.0
        let expected = 60 * ratio * 0.64 * exp(1.92 * ratio)
        #expect(abs(result.trimp - expected) < 0.05)
    }

    @Test("性别系数：女性 1.67，同样输入低于男性")
    func sexCoefficient() throws {
        let male = try #require(TrainingImpulse.compute(
            samples: Self.steady(bpm: 150, minutes: 30),
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .male))
        let female = try #require(TrainingImpulse.compute(
            samples: Self.steady(bpm: 150, minutes: 30),
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .female))
        #expect(female.trimp < male.trimp)
        #expect(TrainingImpulse.sexCoefficient(.unspecified) == 1.92)
    }

    /// 这条是「逐样本积分」存在的全部理由。
    @Test("间歇训练的负荷高于同均值的匀速训练")
    func intervalsBeatSteadyStateAtEqualMeanHeartRate() throws {
        let steady = try #require(TrainingImpulse.compute(
            samples: Self.steady(bpm: 150, minutes: 60),
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .male))
        // 30 分钟 120 + 30 分钟 180，平均同样是 150。
        let intervals = Self.steady(bpm: 120, minutes: 30)
            + Self.steady(bpm: 180, minutes: 30).map {
                WorkoutHeartRateSample(
                    timestamp: $0.timestamp.addingTimeInterval(30 * 60),
                    beatsPerMinute: $0.beatsPerMinute, source: $0.source
                )
            }
        let result = try #require(TrainingImpulse.compute(
            samples: intervals,
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .male))
        #expect(result.trimp > steady.trimp)
    }

    @Test("时长翻倍，负荷翻倍")
    func scalesWithDuration() throws {
        let short = try #require(TrainingImpulse.compute(
            samples: Self.steady(bpm: 150, minutes: 30),
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .male))
        let long = try #require(TrainingImpulse.compute(
            samples: Self.steady(bpm: 150, minutes: 60),
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .male))
        #expect(abs(long.trimp / short.trimp - 2.0) < 0.05)
    }

    @Test("心率越高涨得越快：不是线性")
    func growsFasterThanLinearInIntensity() throws {
        func trimp(_ bpm: Double) throws -> Double {
            try #require(TrainingImpulse.compute(
                samples: Self.steady(bpm: bpm, minutes: 30),
                restingHeartRate: 60, maximumHeartRate: 190,
                biologicalSex: .male)).trimp
        }
        let low = try trimp(95)     // ratio 0.269
        let mid = try trimp(125)    // ratio 0.5
        let high = try trimp(155)   // ratio 0.731
        #expect(high - mid > mid - low)
    }

    // MARK: - 算不出来 ≠ 0

    @Test("算不出来时返回 nil，不是 0", arguments: [
        (60, 190, "样本不足"),
        (200, 190, "最大心率不高于静息"),
    ])
    func returnsNilNotZero(_ testCase: (resting: Int, maximum: Int, name: String)) {
        let samples = testCase.name == "样本不足"
            ? Array(Self.steady(bpm: 150, minutes: 10).prefix(1))
            : Self.steady(bpm: 150, minutes: 10)
        #expect(TrainingImpulse.compute(
            samples: samples,
            restingHeartRate: testCase.resting,
            maximumHeartRate: testCase.maximum,
            biologicalSex: .male
        ) == nil)
    }

    @Test("全程低于静息心率：给 nil 并打标，不给负数")
    func belowRestingNeverGoesNegative() {
        #expect(TrainingImpulse.compute(
            samples: Self.steady(bpm: 50, minutes: 30),
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .male
        ) == nil)
    }

    @Test("超过最大心率的样本被夹住，不让一次误读主导整段")
    func clampsAboveMaximum() throws {
        let atMax = try #require(TrainingImpulse.compute(
            samples: Self.steady(bpm: 190, minutes: 20),
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .male))
        let absurd = try #require(TrainingImpulse.compute(
            samples: Self.steady(bpm: 400, minutes: 20),
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .male))
        #expect(abs(atMax.trimp - absurd.trimp) < 0.001)
    }

    // MARK: - 质量标注

    @Test("心率掉线：空档按上限截断并打标")
    func flagsHeartRateGaps() throws {
        let samples = [
            WorkoutHeartRateSample(timestamp: Self.start, beatsPerMinute: 150, source: .externalSensor),
            // 中间丢了 20 分钟信号
            WorkoutHeartRateSample(timestamp: Self.start.addingTimeInterval(1200), beatsPerMinute: 150, source: .externalSensor),
        ]
        let result = try #require(TrainingImpulse.compute(
            samples: samples,
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .male))
        #expect(result.qualityFlags.contains(.heartRateGaps))
        // 20 分钟的空档只按 60 秒计入，不当成「一直保持 150」。
        #expect(result.coveredMinutes == 1)
    }

    @Test("最大心率是推的就要标出来")
    func flagsEstimatedMaximum() throws {
        let result = try #require(TrainingImpulse.compute(
            samples: Self.steady(bpm: 150, minutes: 10),
            restingHeartRate: 60, maximumHeartRate: 190,
            isMaximumHeartRateEstimated: true, biologicalSex: .male))
        #expect(result.qualityFlags.contains(.estimatedMaximumHeartRate))
    }

    @Test("结果带算法版本戳——换算法后旧记录不可比")
    func carriesAlgorithmVersion() throws {
        let result = try #require(TrainingImpulse.compute(
            samples: Self.steady(bpm: 150, minutes: 10),
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .male))
        #expect(result.algorithmVersion == "banister-trimp.v1")
    }

    // MARK: - 最大心率推断

    @Test("Tanaka 公式：208 − 0.7 × 年龄")
    func tanakaFormula() {
        #expect(TrainingImpulse.estimatedMaximumHeartRate(age: 40) == 180)
        #expect(TrainingImpulse.estimatedMaximumHeartRate(age: 0) == nil)
        #expect(TrainingImpulse.estimatedMaximumHeartRate(age: 130) == nil)
    }

    @Test("实测优先，但低于公式值时不采信——否则所有负荷虚高")
    func maximumHeartRatePrefersHigherOfObservedAndFormula() throws {
        // 40 岁公式值 180。实测 195 > 180，用实测。
        let measured = try #require(
            TrainingImpulse.maximumHeartRate(observedPeaks: [180, 195], age: 40))
        #expect(measured.value == 195)
        #expect(measured.isEstimated == false)

        // 从没练到过高强度：实测 150 < 180，用公式并标记为推断。
        let estimated = try #require(
            TrainingImpulse.maximumHeartRate(observedPeaks: [140, 150], age: 40))
        #expect(estimated.value == 180)
        #expect(estimated.isEstimated == true)

        #expect(TrainingImpulse.maximumHeartRate(observedPeaks: [], age: nil) == nil)
    }

    // MARK: - 归一化刻度

    @Test("阈值心率练满 1 小时 = 100 分")
    func normalizationAnchorsAtOneHourThreshold() throws {
        let oneHour = try #require(TrainingImpulse.compute(
            samples: Self.steady(bpm: 165, minutes: 60),
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .male))
        let score = try #require(TrainingImpulse.normalize(
            trimp: oneHour.trimp, thresholdHeartRate: 165,
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .male))
        #expect(abs(score - 100) < 0.5)
    }

    @Test("阈值心率没配置时不猜")
    func normalizationRefusesWithoutThreshold() {
        #expect(TrainingImpulse.normalize(
            trimp: 100, thresholdHeartRate: 50,
            restingHeartRate: 60, maximumHeartRate: 190, biologicalSex: .male
        ) == nil)
    }
}

/// 活动消耗两条通道（Apple 中转 / Google 直连）读的是同一批数据的两个副本，
/// 合并规则必须与「谁先跑」无关。
@Suite("Active energy merge")
struct ActiveEnergyMergeTests {
    private let calendar = Calendar(identifier: .gregorian)
    private func day(_ d: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 8, day: d))!
    }

    private func record(_ kcal: Int?, source: String) -> DailyHealthRecord {
        DailyHealthRecord(
            date: day(1), activeEnergyKilocalories: kcal, sources: [source]
        )
    }

    private func merged(_ order: [DailyHealthRecord]) -> DailyHealthRecord? {
        var state = AsterState.production
        for record in order {
            state.mergeHealthHistory([record], calendar: calendar, asOf: day(1))
        }
        return state.healthHistory.first
    }

    @Test("取两条通道里较大的那个——累计值单调递增，落后的一定更小")
    func takesTheLargerValue() throws {
        let result = try #require(merged([
            record(300, source: "Apple Health"),
            record(420, source: "Google Health"),
        ]))
        #expect(result.activeEnergyKilocalories == 420)
    }

    /// 这条是这次改动的全部理由：原来用 `incoming ?? record`，
    /// 换个刷新顺序结果就变。
    @Test("与 Apple / Google 谁先跑无关")
    func orderDoesNotMatter() throws {
        let appleFirst = try #require(merged([
            record(300, source: "Apple Health"),
            record(420, source: "Google Health"),
        ]))
        let googleFirst = try #require(merged([
            record(420, source: "Google Health"),
            record(300, source: "Apple Health"),
        ]))
        #expect(appleFirst.activeEnergyKilocalories == googleFirst.activeEnergyKilocalories)
    }

    @Test("一条通道没数时保留另一条，不因为 nil 把已有值抹掉")
    func nilNeverErasesAnExistingValue() throws {
        let result = try #require(merged([
            record(380, source: "Google Health"),
            record(nil, source: "Apple Health"),
        ]))
        #expect(result.activeEnergyKilocalories == 380)
    }

    @Test("两条通道都赢过时，来源都留在 sources 里——回头才查得出口径差多少")
    func bothSourcesAreRecorded() throws {
        let result = try #require(merged([
            record(300, source: "Apple Health"),
            record(420, source: "Google Health"),
        ]))
        #expect(result.sources.contains("Apple Health"))
        #expect(result.sources.contains("Google Health"))
    }
}
