import Foundation
import Testing
@testable import AsterCore

private func metric(
    id: String,
    title: String,
    category: String = "健康指标",
    status: GoogleHealthMetricStatus = .available,
    displayValue: String?,
    numericValue: Double?,
    unit: String? = nil
) -> GoogleHealthMetricSummary {
    GoogleHealthMetricSummary(
        id: id,
        title: title,
        category: category,
        status: status,
        displayValue: displayValue,
        numericValue: numericValue,
        unit: unit,
        period: "今天",
        source: "测试",
        observedAt: Date(timeIntervalSince1970: 1_700_000_000),
        detail: nil,
        error: nil
    )
}

@Suite("Health narrative copy")
struct HealthNarrativeTests {
    @Test("in-range oxygen saturation reads as reassuring reference-range copy")
    func oxygenInRange() {
        let spo2 = metric(id: "daily-oxygen-saturation", title: "每日血氧", displayValue: "97%", numericValue: 97)
        let assessment = HealthNarrative.assessment(for: spo2)
        #expect(assessment.tone == .inRange)
        #expect(assessment.text.contains("95%"))
        #expect(assessment.text.contains("97%"))
    }

    @Test("readings with no reference range are never labelled as in range")
    func rangeSummaryExcludesUncomparedReadings() {
        // 1 千卡的日消耗和 1 分钟的活动都没有通用参考范围可比；过去只要没有
        // 异常项就整组盖上「都在常见范围内」，等于替这些读数背书。
        let metrics = [
            metric(
                id: "active-energy-burned",
                title: "活动消耗",
                category: "活动与体能",
                displayValue: "1 千卡",
                numericValue: 1
            ),
            metric(
                id: "active-minutes",
                title: "活动分钟",
                category: "活动与体能",
                displayValue: "1 分钟",
                numericValue: 1
            ),
        ]
        let summary = HealthNarrative.rangeSummary(for: metrics)
        #expect(summary?.text == "暂无通用参考范围")
        #expect(summary?.needsAttention == false)
    }

    @Test("range summary counts only the readings actually compared")
    func rangeSummaryCountsComparedReadings() {
        let mixed = [
            metric(id: "daily-oxygen-saturation", title: "每日血氧", displayValue: "97%", numericValue: 97),
            metric(id: "distance", title: "距离", displayValue: "1.2 公里", numericValue: 1.2),
        ]
        // 「1/2 项在常见范围内」读起来像另一项有问题；其实另一项只是
        // 没有参考范围。徽章只对「有范围的那部分」下结论。
        #expect(HealthNarrative.rangeSummary(for: mixed)?.text == "有参考范围的 1 项都正常")

        let allInRange = [
            metric(id: "daily-oxygen-saturation", title: "每日血氧", displayValue: "97%", numericValue: 97),
            metric(id: "daily-respiratory-rate", title: "每日呼吸率", displayValue: "14.0 次/分", numericValue: 14),
        ]
        #expect(HealthNarrative.rangeSummary(for: allInRange)?.text == "2 项都在常见范围内")

        let flagged = [
            metric(id: "blood-glucose", title: "血糖", displayValue: "7.5 mmol/L", numericValue: 7.5),
            metric(id: "daily-oxygen-saturation", title: "每日血氧", displayValue: "97%", numericValue: 97),
        ]
        let flaggedSummary = HealthNarrative.rangeSummary(for: flagged)
        #expect(flaggedSummary?.text == "1 项需要留意")
        #expect(flaggedSummary?.needsAttention == true)

        #expect(HealthNarrative.rangeSummary(for: []) == nil)
    }

    @Test("out-of-range blood glucose is flagged without diagnosing")
    func glucoseAttention() {
        let glucose = metric(id: "blood-glucose", title: "血糖", displayValue: "7.5 mmol/L", numericValue: 7.5)
        let assessment = HealthNarrative.assessment(for: glucose)
        #expect(assessment.tone == .attention)
        #expect(assessment.text.contains("空腹"))
    }

    @Test("weight copy folds in BMI when height is also synced")
    func weightUsesBMI() {
        let context = [
            metric(id: "weight", title: "体重", displayValue: "68.3 千克", numericValue: 68.3),
            metric(id: "height", title: "身高", displayValue: "169 厘米", numericValue: 169),
        ]
        let assessment = HealthNarrative.assessment(for: context[0], context: context)
        #expect(assessment.tone == .inRange)
        #expect(assessment.text.contains("BMI"))
        #expect(assessment.text.contains("23.9"))
    }

    @Test("BMI is nil when height is missing")
    func bmiNeedsBothReadings() {
        let onlyWeight = [metric(id: "weight", title: "体重", displayValue: "68.3 千克", numericValue: 68.3)]
        #expect(HealthNarrative.bodyMassIndex(in: onlyWeight) == nil)
    }

    @Test("narrative never claims a trend for single readings")
    func noTrendLanguage() {
        let samples = [
            metric(id: "steps", title: "步数", category: "活动与体能", displayValue: "8,426 步", numericValue: 8_426),
            metric(id: "daily-resting-heart-rate", title: "每日静息心率", displayValue: "54 次/分", numericValue: 54),
            metric(id: "hydration-log", title: "饮水记录", category: "营养", displayValue: "1,650 毫升", numericValue: 1_650),
        ]
        for sample in samples {
            let text = HealthNarrative.assessment(for: sample, context: samples).text
            #expect(!text.contains("较昨日"))
            #expect(!text.contains("趋势"))
            #expect(!text.contains("上升"))
            #expect(!text.contains("下降"))
        }
        #expect(!HealthNarrative.snapshotDisclaimer.contains("较昨日"))
    }

    @Test("digests group by category in fixed order and skip unavailable metrics")
    func digestGrouping() {
        let metrics = [
            metric(id: "steps", title: "步数", category: "活动与体能", displayValue: "8,426 步", numericValue: 8_426),
            metric(id: "daily-oxygen-saturation", title: "每日血氧", displayValue: "97%", numericValue: 97),
            metric(id: "hydration-log", title: "饮水记录", category: "营养", displayValue: "1,650 毫升", numericValue: 1_650),
            metric(id: "weight", title: "体重", status: .permissionRequired, displayValue: nil, numericValue: nil),
        ]
        let digests = HealthNarrative.digests(from: metrics)
        #expect(digests.map(\.title) == ["健康指标", "活动与体能", "营养"])
        #expect(digests.allSatisfy { !$0.lead.isEmpty })
        #expect(!digests.flatMap(\.metrics).contains { $0.id == "weight" })
    }

    @Test("activity lead weaves steps and minutes into one sentence")
    func activityLead() {
        let metrics = [
            metric(id: "steps", title: "步数", category: "活动与体能", displayValue: "8,426 步", numericValue: 8_426),
            metric(id: "active-minutes", title: "活动分钟", category: "活动与体能", displayValue: "74 分钟", numericValue: 74),
        ]
        let digest = HealthNarrative.digests(from: metrics).first
        #expect(digest?.lead.contains("8,426 步") == true)
        #expect(digest?.lead.contains("74 分钟") == true)
    }

    @Test("coverage footnote is prose, and nil when nothing is missing")
    func coverageFootnote() {
        let clean = GoogleHealthCoverage(
            catalogTotal: 10, modelMapped: 10, authorizedTypes: 10,
            availableTypes: 10, emptyTypes: 0, failedTypes: 0, permissionRequiredTypes: 0
        )
        #expect(HealthNarrative.coverageFootnote(for: clean) == nil)

        let partial = GoogleHealthCoverage(
            catalogTotal: 10, modelMapped: 10, authorizedTypes: 8,
            availableTypes: 5, emptyTypes: 3, failedTypes: 1, permissionRequiredTypes: 2
        )
        let footnote = HealthNarrative.coverageFootnote(for: partial)
        #expect(footnote?.contains("3 项暂时没有新样本") == true)
        #expect(footnote?.contains("1 项这次没有读到") == true)
        #expect(footnote?.contains("2 项还需要授权") == true)
    }

    @Test("every mock-account metric gets a non-empty sentence")
    func mockAccountFullCoverage() {
        let state = AsterState.mockAccount(for: Date(timeIntervalSince1970: 1_700_000_000))
        let metrics = state.availableGoogleHealthMetrics
        #expect(!metrics.isEmpty)
        for item in metrics {
            let text = HealthNarrative.assessment(for: item, context: metrics).text
            #expect(text.count > 5)
        }
        #expect(!HealthNarrative.digests(from: metrics).isEmpty)
    }
}
