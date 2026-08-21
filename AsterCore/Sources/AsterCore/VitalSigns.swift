import Foundation

/// 生理指标看板。
///
/// 这一页原来只渲染一条手腕温度曲线。腕温只有戴 Apple Watch 睡觉的人
/// 才有，于是 iPhone-only 用户和只用 Fitbit 的用户打开「生理指标」就是
/// 一张空页——尽管同一份 state 里躺着静息心率、HRV、睡眠呼吸率，
/// Google Health 那边还可能有血氧、体脂、血糖。这里把这些读数收敛成
/// 一组统一的行数据：有值就显示值和它与个人基线的偏离，没值就说明是
/// 哪条链路没给数据，而不是留白。
public struct VitalTrend: Equatable, Sendable {
    public enum Direction: String, Equatable, Sendable {
        case above
        case below
        case steady
    }

    public let direction: Direction
    /// 面向用户的一句话，例如「比近期基线高 4 次/分」。
    public let summary: String

    public init(direction: Direction, summary: String) {
        self.direction = direction
        self.summary = summary
    }
}

public struct VitalReading: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    /// 已格式化的读数；nil 表示这一项当前没有数据。
    public let value: String?
    public let unit: String?
    /// 数据来自哪条链路（Apple 健康 / Google Health / 本机记录）。
    public let source: String
    public let observedAt: Date?
    public let trend: VitalTrend?
    /// 有值时说明取数口径，没值时说明为什么没有。
    public let note: String

    public init(
        id: String,
        title: String,
        value: String?,
        unit: String?,
        source: String,
        observedAt: Date?,
        trend: VitalTrend?,
        note: String
    ) {
        self.id = id
        self.title = title
        self.value = value
        self.unit = unit
        self.source = source
        self.observedAt = observedAt
        self.trend = trend
        self.note = note
    }

    public var isAvailable: Bool { value != nil }

    public var displayValue: String {
        guard let value else { return "—" }
        guard let unit, !unit.isEmpty else { return value }
        return "\(value) \(unit)"
    }
}

public enum VitalSignsBoard {
    /// 基线至少需要这么多历史样本才敢说「偏高/偏低」，和运动指导里
    /// 的隔夜偏离判断保持同一门槛。
    private static let minimumBaselineSamples = 3
    private static let baselineWindow = 14

    public static func readings(from state: AsterState) -> [VitalReading] {
        let history = state.healthHistory.sorted { $0.date < $1.date }
        var readings: [VitalReading] = [
            restingHeartRate(history: history, state: state),
            heartRateVariability(history: history, state: state),
            respiratoryRate(history: history, state: state),
        ]
        readings.append(contentsOf: googleVitals(state: state))
        if let weight = weightReading(state: state) {
            readings.append(weight)
        }
        // 体脂率和腰围没有任何可穿戴设备会自动写入：体脂秤只有连了
        // Google Health 才有，腰围永远只能靠皮尺。用户自己填的那条读数
        // 在这里和自动同步的读数并列，并且更新时压过陈旧的同步值。
        if let bodyFat = manualBodyFatReading(state: state) {
            if let index = readings.firstIndex(where: { $0.id == "body-fat" }) {
                if supersedes(bodyFat, readings[index]) {
                    readings[index] = bodyFat
                }
            } else {
                readings.append(bodyFat)
            }
        }
        if let waist = waistReading(state: state) {
            readings.append(waist)
        }
        return readings
    }

    /// 手填读数只有在同步读数缺值、或者比同步读数更新时才替换它。
    private static func supersedes(
        _ candidate: VitalReading,
        _ existing: VitalReading
    ) -> Bool {
        guard existing.isAvailable else { return true }
        guard let existingAt = existing.observedAt else { return true }
        guard let candidateAt = candidate.observedAt else { return false }
        return candidateAt > existingAt
    }

    /// 首页「生理指标」卡片过去显示 36.7°，既没说单位含义也代表不了
    /// 整页内容。改成有值项数后，卡片和页面说的是同一件事。
    public static func availableCount(from state: AsterState) -> Int {
        readings(from: state).filter(\.isAvailable).count
    }

    // MARK: - Apple 健康侧的四项

    private static func restingHeartRate(
        history: [DailyHealthRecord],
        state: AsterState
    ) -> VitalReading {
        let latest = history.last(where: { $0.restingHeartRate != nil })
        if let record = latest, let value = record.restingHeartRate {
            return VitalReading(
                id: "resting-heart-rate",
                title: L("vital.title.restingHeartRate"),
                value: "\(value)",
                unit: L("vital.unit.bpm"),
                source: sourceLabel(record, state: state),
                observedAt: record.date,
                trend: trend(
                    latest: Double(value),
                    baseline: baseline(history, upTo: record.date) {
                        $0.restingHeartRate.map(Double.init)
                    },
                    unit: L("vital.unit.bpm"),
                    significantRelativeDelta: 0.05,
                    formatter: { "\(Int($0.rounded()))" }
                ),
                note: L("vital.note.restingHeartRate")
            )
        }
        return googleFallback(
            state: state,
            ids: ["daily-resting-heart-rate", "heart-rate"],
            id: "resting-heart-rate",
            title: L("vital.title.restingHeartRate"),
            missingNote: L("vital.note.restingHeartRateMissing")
        )
    }

    private static func heartRateVariability(
        history: [DailyHealthRecord],
        state: AsterState
    ) -> VitalReading {
        // 找「最近一条有 HRV 信息的日子」，不是「最近一条有单值的日子」：
        // 多源日的兼容投影是 nil，按单值找会跳过今天、把昨天的数字端上来。
        let latest = history.last {
            !$0.hrvObservations.isEmpty || $0.hrvMilliseconds != nil
        }
        // 多源日先走下面那一支：投影现在也给值（挑一条），但那一天不能画
        // 跨口径趋势，note 也要写清一共几条。判据是观测条数，不是投影有没有值。
        if let record = latest,
            record.hrvObservations.count > 1,
            let picked = DailyHealthRecord.projectedObservation(of: record.hrvObservations) {
            // 多源日：只留一条，优先手表那条（产品规则），
            // 和首页那格共用 `DailyHealthRecord.projectedObservation`。
            // 不同口径仍不合成不平均，note 里当天有几条、什么口径一个不少；
            // 趋势不画——跨口径连线正是 T1 拒绝的事。
            return VitalReading(
                id: "hrv",
                title: hrvTitle(nil),
                value: "\(picked.value)",
                unit: L("vital.unit.milliseconds"),
                source: sourceLabel(record, state: state),
                observedAt: record.date,
                trend: nil,
                note: L(
                    "metric.hrv.multiSource.detail",
                    "\(record.hrvObservations.count)",
                    AsterState.methodSummary(record.hrvObservations)
                )
            )
        }
        if let record = latest, let value = record.hrvMilliseconds {
            return VitalReading(
                id: "hrv",
                title: hrvTitle(record.hrvMethod),
                value: "\(value)",
                unit: L("vital.unit.milliseconds"),
                source: sourceLabel(record, state: state),
                observedAt: record.date,
                trend: trend(
                    latest: Double(value),
                    // 基线走唯一的裁决口：混了 RMSSD 和 SDNN 的「比基线低
                    // 56 ms」是范畴错误，标题标对了也救不回来。
                    baseline: DailyHealthRecord.comparableHRVValues(
                        in: history.filter { $0.date < record.date }.suffix(baselineWindow),
                        matching: record.hrvMethod,
                        source: record.projectedHRVSource
                    ).map(Double.init),
                    unit: L("vital.unit.milliseconds"),
                    significantRelativeDelta: 0.10,
                    formatter: { "\(Int($0.rounded()))" }
                ),
                note: L("vital.note.hrv")
            )
        }
        return googleFallback(
            state: state,
            ids: ["daily-heart-rate-variability", "heart-rate-variability"],
            id: "hrv",
            title: L("vital.title.hrv"),
            missingNote: L("vital.note.hrvMissing")
        )
    }

    /// 口径写在标题里，但只写这条记录自己带的那个。
    ///
    /// 原来标题是硬编码的「HRV（SDNN）」，臂带的 RMSSD 也顶着 SDNN 的名字——
    /// 正是 Oura 那次事故的形状：数值对、标签错，下游全盘接受。口径未知时
    /// 只说「HRV」，不猜一个标上去。
    private static func hrvTitle(_ method: HRVMeasurementMethod?) -> String {
        guard let method else { return L("vital.title.hrv") }
        return L("vital.title.hrvMethod", method.rawValue.uppercased())
    }

    private static func respiratoryRate(
        history: [DailyHealthRecord],
        state: AsterState
    ) -> VitalReading {
        let latest = history.last(where: { $0.respiratoryRate != nil })
        if let record = latest, let value = record.respiratoryRate {
            return VitalReading(
                id: "respiratory-rate",
                title: L("vital.title.respiratoryRate"),
                value: oneDecimal(value),
                unit: L("vital.unit.bpm"),
                source: sourceLabel(record, state: state),
                observedAt: record.date,
                trend: trend(
                    latest: value,
                    baseline: baseline(history, upTo: record.date, \.respiratoryRate),
                    unit: L("vital.unit.bpm"),
                    significantRelativeDelta: 0.10,
                    formatter: oneDecimal
                ),
                note: L("vital.note.respiratoryRate")
            )
        }
        return googleFallback(
            state: state,
            ids: ["daily-respiratory-rate", "respiratory-rate-sleep-summary"],
            id: "respiratory-rate",
            title: L("vital.title.respiratoryRate"),
            missingNote: L("vital.note.respiratoryRateMissing")
        )
    }

    // MARK: - Google Health 侧

    /// Google Health 连上以后这些项才存在于 state 里。没连过就整项不显示，
    /// 而不是摆一排「未授权」——那只是在替一个用户没选择的服务占位。
    private static let googleVitalIDs: [(id: String, fallbacks: [String], titleKey: String, noteKey: String)] = [
        (
            "oxygen-saturation",
            ["daily-oxygen-saturation", "oxygen-saturation"],
            "vital.title.oxygenSaturation",
            "vital.note.oxygenSaturation"
        ),
        (
            "body-fat",
            ["body-fat"],
            "vital.title.bodyFat",
            "vital.note.bodyFat"
        ),
        (
            "blood-glucose",
            ["blood-glucose"],
            "vital.title.bloodGlucose",
            "vital.note.bloodGlucose"
        ),
    ]

    private static func googleVitals(state: AsterState) -> [VitalReading] {
        googleVitalIDs.compactMap { entry in
            guard let metric = firstGoogleMetric(state: state, ids: entry.fallbacks) else {
                return nil
            }
            return VitalReading(
                id: entry.id,
                title: L(entry.titleKey),
                value: metric.hasConcreteValue ? metric.formattedValue : nil,
                unit: nil,
                source: metric.source ?? "Google Health",
                observedAt: metric.observedAt,
                trend: nil,
                note: metric.hasConcreteValue
                    ? L(entry.noteKey)
                    : metric.statusExplanation
            )
        }
    }

    private static func googleFallback(
        state: AsterState,
        ids: [String],
        id: String,
        title: String,
        missingNote: String
    ) -> VitalReading {
        guard
            let metric = firstGoogleMetric(state: state, ids: ids),
            metric.hasConcreteValue
        else {
            return VitalReading(
                id: id,
                title: title,
                value: nil,
                unit: nil,
                source: L("vital.source.none"),
                observedAt: nil,
                trend: nil,
                note: missingNote
            )
        }
        return VitalReading(
            id: id,
            title: title,
            value: metric.formattedValue,
            unit: nil,
            source: metric.source ?? "Google Health",
            observedAt: metric.observedAt,
            trend: nil,
            note: L("vital.note.googleDaily")
        )
    }

    private static func firstGoogleMetric(
        state: AsterState,
        ids: [String]
    ) -> GoogleHealthMetricSummary? {
        for id in ids {
            if let metric = state.googleHealthMetrics.first(where: { $0.id == id }) {
                return metric
            }
        }
        return nil
    }

    // MARK: - 本机记录

    private static func weightReading(state: AsterState) -> VitalReading? {
        guard let measurement = state.bodyMeasurements.last else {
            return nil
        }
        let bmi = measurement.bodyMassIndex.map {
            L("vital.bmiSuffix", oneDecimal($0))
        } ?? ""
        return VitalReading(
            id: "weight",
            title: L("vital.title.weight"),
            value: oneDecimal(measurement.weightKilograms),
            unit: L("vital.unit.kilograms"),
            source: L("vital.source.local"),
            observedAt: measurement.timestamp,
            trend: nil,
            note: L("vital.note.weight", bmi)
        )
    }

    private static func manualBodyFatReading(
        state: AsterState
    ) -> VitalReading? {
        guard
            let measurement = state.bodyMeasurements.last(where: {
                $0.bodyFatPercentage != nil
            }),
            let percentage = measurement.bodyFatPercentage
        else { return nil }
        return VitalReading(
            id: "body-fat",
            title: L("vital.title.bodyFat"),
            value: oneDecimal(percentage),
            unit: L("vital.unit.percent"),
            source: L("vital.source.manual"),
            observedAt: measurement.timestamp,
            trend: trend(
                latest: percentage,
                baseline: state.bodyMeasurements
                    .filter { $0.timestamp < measurement.timestamp }
                    .suffix(baselineWindow)
                    .compactMap(\.bodyFatPercentage),
                unit: "%",
                significantAbsoluteDelta: 1,
                formatter: oneDecimal
            ),
            note: L("vital.note.bodyFatManual")
        )
    }

    private static func waistReading(state: AsterState) -> VitalReading? {
        guard
            let measurement = state.bodyMeasurements.last(where: {
                $0.waistCentimeters != nil
            }),
            let waist = measurement.waistCentimeters
        else { return nil }
        let ratio = measurement.waistToHeightRatio.map {
            L("vital.waistRatio", twoDecimals($0))
        } ?? ""
        return VitalReading(
            id: "waist",
            title: L("vital.title.waist"),
            value: oneDecimal(waist),
            unit: L("vital.unit.centimeters"),
            source: L("vital.source.manual"),
            observedAt: measurement.timestamp,
            trend: trend(
                latest: waist,
                baseline: state.bodyMeasurements
                    .filter { $0.timestamp < measurement.timestamp }
                    .suffix(baselineWindow)
                    .compactMap(\.waistCentimeters),
                unit: "cm",
                significantAbsoluteDelta: 1,
                formatter: oneDecimal
            ),
            note: L("vital.note.waist", ratio)
        )
    }

    // MARK: - 基线与趋势

    private static func sourceLabel(
        _ record: DailyHealthRecord,
        state: AsterState
    ) -> String {
        if !record.sources.isEmpty {
            return record.sources.joined(separator: " · ")
        }
        switch state.healthDetails.origin {
        case .live: return L("vital.source.live")
        case .local: return L("vital.source.local")
        case .demo: return L("vital.source.demo")
        case .unavailable: return L("vital.source.none")
        }
    }

    private static func baseline(
        _ history: [DailyHealthRecord],
        upTo date: Date,
        _ value: (DailyHealthRecord) -> Double?
    ) -> [Double] {
        history
            .filter { $0.date < date }
            .suffix(baselineWindow)
            .compactMap(value)
    }

    private static func trend(
        latest: Double,
        baseline: [Double],
        unit: String,
        significantRelativeDelta: Double? = nil,
        significantAbsoluteDelta: Double? = nil,
        formatter: (Double) -> String
    ) -> VitalTrend? {
        guard baseline.count >= minimumBaselineSamples else { return nil }
        let mean = baseline.reduce(0, +) / Double(baseline.count)
        guard mean > 0 else { return nil }
        let delta = latest - mean
        let threshold = significantAbsoluteDelta
            ?? (significantRelativeDelta.map { mean * $0 } ?? 0)
        guard abs(delta) > threshold else {
            return VitalTrend(
                direction: .steady,
                summary: L("vital.trend.near", formatter(mean), unit)
            )
        }
        return VitalTrend(
            direction: delta > 0 ? .above : .below,
            summary: delta > 0
                ? L("vital.trend.above", formatter(abs(delta)), unit)
                : L("vital.trend.below", formatter(abs(delta)), unit)
        )
    }

    private static func oneDecimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }

    private static func twoDecimals(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)))
    }
}
