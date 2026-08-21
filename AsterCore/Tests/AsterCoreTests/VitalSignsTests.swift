import Foundation
import Testing
@testable import AsterCore

@Suite("Vital signs board")
struct VitalSignsTests {
    private func state(with records: [DailyHealthRecord]) -> AsterState {
        var state = AsterState.production
        state.healthHistory = records.sorted { $0.date < $1.date }
        return state
    }

    private func day(_ offset: Int, from now: Date) -> Date {
        now.addingTimeInterval(Double(offset) * 86_400)
    }

    @Test("没有腕温也能显示心率、HRV 与呼吸率")
    func readsVitalsWithoutWristTemperature() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let state = state(with: [
            DailyHealthRecord(
                date: day(-1, from: now),
                hrvMilliseconds: 58,
                hrvMethod: .sdnn,
                restingHeartRate: 54,
                respiratoryRate: 14.2,
                sources: ["Apple Health"]
            ),
        ])
        let readings = VitalSignsBoard.readings(from: state)

        // 这一页原来只画腕温，没戴表睡觉就整页空白。
        #expect(VitalSignsBoard.availableCount(from: state) == 3)
        #expect(readings.first { $0.id == "resting-heart-rate" }?.value == "54")
        #expect(readings.first { $0.id == "hrv" }?.value == "58")
        #expect(readings.first { $0.id == "respiratory-rate" }?.isAvailable == true)
        #expect(readings.first { $0.id == "resting-heart-rate" }?.source == "Apple Health")
    }

    @Test("没有数据的行仍然出现，并说明缺的是哪条链路")
    func missingReadingsExplainThemselves() {
        let readings = VitalSignsBoard.readings(from: .production)

        #expect(VitalSignsBoard.availableCount(from: .production) == 0)
        // 直接隐藏会让用户以为 App 根本不读这一项。
        #expect(readings.contains { $0.id == "hrv" && !$0.isAvailable })
        for reading in readings where !reading.isAvailable {
            #expect(reading.value == nil)
            #expect(reading.displayValue == "—")
            #expect(!reading.note.isEmpty)
        }
    }

    /// 多源日的兼容投影是 nil。按「最后一条有单值的记录」去找，会直接跳过
    /// 今天、把昨天的数字端到用户面前——比缺失更糟，因为它看起来是对的。
    @Test("多源日不回落到昨天的读数")
    func multiSourceDayDoesNotShowYesterdaysNumber() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let state = state(with: [
            DailyHealthRecord(
                date: day(-1, from: now),
                hrvObservations: [
                    HRVObservation(
                        value: 58,
                        method: .sdnn,
                        source: HealthSourceID.appleHealth,
                        observedAt: day(-1, from: now)
                    ),
                ],
                sources: ["Apple Health"]
            ),
            DailyHealthRecord(
                date: now,
                hrvObservations: [
                    HRVObservation(
                        value: 61,
                        method: .sdnn,
                        source: HealthSourceID.appleHealth,
                        observedAt: now
                    ),
                    HRVObservation(
                        value: 44,
                        method: .rmssd,
                        source: HealthSourceID.band,
                        observedAt: now
                    ),
                ],
                sources: ["Apple Health", "蓝牙心率带"]
            ),
        ])
        let hrv = try #require(
            VitalSignsBoard.readings(from: state).first { $0.id == "hrv" }
        )

        #expect(hrv.value != "58")
        #expect(hrv.observedAt == now)
        // 产品规则：多源日只留一条，优先手表那条——这里
        // 没有 Fitbit，臂带排在 Apple Health 前面（臂带是直接测量，
        // Apple Health 只是个可能转存同一块表的库），所以是 44。
        #expect(hrv.value == "44")
        #expect(hrv.note.contains("RMSSD"))
        #expect(hrv.note.contains("SDNN"))
        // 当天没有单一口径，标题就不许声称任何口径。
        #expect(!hrv.title.contains("SDNN"))
    }

    /// Oura 把 RMSSD 存成 SDNN 那次事故的形状：数值对、标签错，下游全盘接受。
    @Test("口径标题跟着这条记录的真实 method 走")
    func titleFollowsTheRecordsActualMethod() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let band = state(with: [
            DailyHealthRecord(
                date: now,
                hrvObservations: [
                    HRVObservation(
                        value: 44,
                        method: .rmssd,
                        source: HealthSourceID.band,
                        observedAt: now
                    ),
                ],
                sources: ["蓝牙心率带"]
            ),
        ])
        let rmssd = try #require(
            VitalSignsBoard.readings(from: band).first { $0.id == "hrv" }
        )
        #expect(rmssd.value == "44")
        #expect(rmssd.title.contains("RMSSD"))
        #expect(!rmssd.title.contains("SDNN"))

        // 旧存档只有单值、没有口径：不猜一个标上去。
        let legacy = state(with: [
            DailyHealthRecord(date: now, hrvMilliseconds: 58, sources: ["Apple Health"]),
        ])
        let unknown = try #require(
            VitalSignsBoard.readings(from: legacy).first { $0.id == "hrv" }
        )
        #expect(unknown.value == "58")
        #expect(!unknown.title.contains("SDNN"))
        #expect(!unknown.title.contains("RMSSD"))
    }

    /// 标题对了、趋势却拿 SDNN 的历史去比今天的 RMSSD，还是同一个范畴错误。
    @Test("HRV 基线只收同口径同来源的历史")
    func hrvBaselineStaysWithinOneMethod() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let mixed = state(with: (0...5).reversed().map { offset in
            DailyHealthRecord(
                date: day(-offset, from: now),
                hrvObservations: [
                    HRVObservation(
                        value: offset == 0 ? 44 : 100,
                        method: offset == 0 ? .rmssd : .sdnn,
                        source: HealthSourceID.band,
                        observedAt: day(-offset, from: now)
                    ),
                ],
                sources: ["蓝牙心率带"]
            )
        })
        // 历史全是 SDNN，今天是 RMSSD：没有可比基线，就没有趋势可说。
        #expect(
            VitalSignsBoard.readings(from: mixed).first { $0.id == "hrv" }?.trend == nil
        )
    }

    @Test("样本够多才和个人基线比较")
    func trendNeedsEnoughBaselineSamples() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sparse = state(with: [
            DailyHealthRecord(date: day(-2, from: now), restingHeartRate: 52),
            DailyHealthRecord(date: day(-1, from: now), restingHeartRate: 62),
        ])
        #expect(
            VitalSignsBoard.readings(from: sparse)
                .first { $0.id == "resting-heart-rate" }?.trend == nil
        )

        let dense = state(with: (1...5).map { offset in
            DailyHealthRecord(
                date: day(-offset, from: now),
                restingHeartRate: offset == 1 ? 62 : 52
            )
        })
        let trend = VitalSignsBoard.readings(from: dense)
            .first { $0.id == "resting-heart-rate" }?.trend
        #expect(trend?.direction == .above)
        #expect(trend?.summary.contains("10") == true)
    }

    @Test("波动落在阈值内时说「接近基线」而不是编造方向")
    func smallDeviationsReadAsSteady() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let state = state(with: (1...5).map { offset in
            DailyHealthRecord(
                date: day(-offset, from: now),
                restingHeartRate: offset == 1 ? 53 : 52
            )
        })
        let trend = VitalSignsBoard.readings(from: state)
            .first { $0.id == "resting-heart-rate" }?.trend
        #expect(trend?.direction == .steady)
    }

    @Test("没连 Google Health 就不显示血氧、体脂这类占位行")
    func googleOnlyVitalsStayHiddenUntilConnected() {
        let readings = VitalSignsBoard.readings(from: .production)
        #expect(!readings.contains { $0.id == "oxygen-saturation" })
        #expect(!readings.contains { $0.id == "body-fat" })

        var connected = AsterState.production
        connected.googleHealthMetrics = [
            GoogleHealthMetricSummary(
                id: "daily-oxygen-saturation",
                title: "每日血氧",
                category: "健康指标",
                status: .available,
                displayValue: "97%",
                numericValue: 97,
                unit: "%",
                period: "今日",
                source: "Fitbit",
                observedAt: Date(timeIntervalSince1970: 1_800_000_000),
                detail: nil,
                error: nil
            ),
        ]
        let withGoogle = VitalSignsBoard.readings(from: connected)
        #expect(withGoogle.first { $0.id == "oxygen-saturation" }?.value == "97%")
    }

    @Test("手填的体脂率和腰围不需要连任何设备就能显示")
    func manualBodyCompositionShowsWithoutAnyIntegration() throws {
        var state = AsterState.production
        try state.addBodyMeasurement(
            weightKilograms: 62.5,
            heightCentimeters: 170,
            bodyFatPercentage: 22.4,
            waistCentimeters: 78,
            at: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let readings = VitalSignsBoard.readings(from: state)

        let fat = try #require(readings.first { $0.id == "body-fat" })
        #expect(fat.displayValue == "22.4 %")
        #expect(fat.source == "手动填写")

        let waist = try #require(readings.first { $0.id == "waist" })
        #expect(waist.displayValue == "78.0 cm")
        // 腰高比 78/170 ≈ 0.46，正是收腰围这项数据的理由。
        #expect(waist.note.contains("0.46"))
    }

    @Test("更新的手填体脂率压过陈旧的 Google 同步值")
    func manualBodyFatSupersedesStaleGoogleReading() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var state = AsterState.production
        state.googleHealthMetrics = [
            GoogleHealthMetricSummary(
                id: "body-fat",
                title: "体脂率",
                category: "健康指标",
                status: .available,
                displayValue: "25%",
                numericValue: 25,
                unit: "%",
                period: "今日",
                source: "Fitbit",
                observedAt: day(-3, from: now),
                detail: nil,
                error: nil
            ),
        ]
        try state.addBodyMeasurement(
            weightKilograms: 62.5,
            bodyFatPercentage: 22.4,
            at: now
        )
        let readings = VitalSignsBoard.readings(from: state)

        #expect(readings.filter { $0.id == "body-fat" }.count == 1)
        #expect(readings.first { $0.id == "body-fat" }?.value == "22.4")

        // 反过来，同步值更新时手填的旧值不该盖住它。
        var staleManual = state
        staleManual.googleHealthMetrics[0] = GoogleHealthMetricSummary(
            id: "body-fat",
            title: "体脂率",
            category: "健康指标",
            status: .available,
            displayValue: "25%",
            numericValue: 25,
            unit: "%",
            period: "今日",
            source: "Fitbit",
            observedAt: day(1, from: now),
            detail: nil,
            error: nil
        )
        #expect(
            VitalSignsBoard.readings(from: staleManual)
                .first { $0.id == "body-fat" }?.value == "25%"
        )
    }
}
