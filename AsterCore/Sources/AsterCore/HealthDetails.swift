import Foundation

public enum HealthDataOrigin: String, Codable, Equatable, Sendable {
    case live
    case local
    case demo
    case unavailable
}

public enum SleepStageKind: String, CaseIterable, Codable, Hashable, Sendable {
    case awake
    case core
    case deep
    case rem

    public var title: String {
        switch self {
        case .awake: L("sleep.stage.awake")
        case .core: L("sleep.stage.core")
        case .deep: L("sleep.stage.deep")
        case .rem: L("sleep.stage.rem")
        }
    }
}

public struct SleepStageSegment: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let stage: SleepStageKind
    public let start: Date
    public let end: Date

    public init(
        id: UUID = UUID(),
        stage: SleepStageKind,
        start: Date,
        end: Date
    ) {
        self.id = id
        self.stage = stage
        self.start = start
        self.end = max(start, end)
    }

    public var minutes: Int {
        max(0, Int(end.timeIntervalSince(start) / 60))
    }
}

/// One row of the sleep score breakdown: an earned/maximum pair plus the
/// observation it was derived from, so the score answers "why" on its face.
/// A negative `maximumScore` marks a penalty row (earned is the deduction).
public struct SleepScoreComponent: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let observedValue: String
    public let earnedScore: Int
    public let maximumScore: Int
    public let explanation: String

    public init(
        id: String,
        title: String,
        observedValue: String,
        earnedScore: Int,
        maximumScore: Int,
        explanation: String
    ) {
        self.id = id
        self.title = title
        self.observedValue = observedValue
        self.earnedScore = earnedScore
        self.maximumScore = maximumScore
        self.explanation = explanation
    }

    public var isPenalty: Bool {
        maximumScore < 0
    }
}

public struct SleepDetailSnapshot: Codable, Equatable, Sendable {
    public let bedtime: Date?
    public let wakeTime: Date?
    public let stageMinutes: [SleepStageKind: Int]
    public let reportedAsleepMinutes: Int?
    public let segments: [SleepStageSegment]
    public let qualityScore: Int
    public let source: String
    public let isLive: Bool

    public init(
        bedtime: Date?,
        wakeTime: Date?,
        stageMinutes: [SleepStageKind: Int],
        reportedAsleepMinutes: Int? = nil,
        segments: [SleepStageSegment],
        qualityScore: Int,
        source: String,
        isLive: Bool
    ) {
        self.bedtime = bedtime
        self.wakeTime = wakeTime
        self.stageMinutes = stageMinutes
        self.reportedAsleepMinutes = reportedAsleepMinutes
        self.segments = segments
        self.qualityScore = min(max(qualityScore, 0), 100)
        self.source = source
        self.isLive = isLive
    }

    /// LuckRing currently provides only provisional stage fragments, not a complete night.
    public var isPartial: Bool { source == HealthSourceID.band }

    public var asleepMinutes: Int {
        if let reportedAsleepMinutes {
            return max(0, reportedAsleepMinutes)
        }
        return [.core, .deep, .rem].reduce(0) {
            $0 + (stageMinutes[$1] ?? 0)
        }
    }

    public var timeInBedMinutes: Int {
        max(stageMinutes.values.reduce(0, +), asleepMinutes)
    }

    public var hasStageBreakdown: Bool {
        !segments.isEmpty || stageMinutes.values.contains { $0 > 0 }
    }

    public static func make(
        segments: [SleepStageSegment],
        source: String,
        isLive: Bool
    ) -> SleepDetailSnapshot {
        let valid = segments
            .filter { $0.minutes > 0 }
            .sorted { $0.start < $1.start }
        // 先把重叠压掉再累加。同一夜常被多个来源各写一份（整段 + 分期 +
        // 别的 App），直接相加会把一夜算成好几夜——线上出现过 27 小时 35 分。
        let totals = SleepSegmentMerge.stageMinutes(valid)
        let asleep = [.core, .deep, .rem].reduce(0) {
            $0 + (totals[$1] ?? 0)
        }
        // The score is the exact sum of the scorecard rows, so the ring and
        // the per-row breakdown can never disagree by a rounding step.
        let components = stageScoreComponents(
            asleepMinutes: asleep,
            restorativeMinutes: (totals[.deep] ?? 0) + (totals[.rem] ?? 0),
            awakeMinutes: totals[.awake] ?? 0
        )
        let score = max(
            0,
            min(100, components.map(\.earnedScore).reduce(0, +))
        )
        return SleepDetailSnapshot(
            bedtime: valid.first?.start,
            wakeTime: valid.last?.end,
            stageMinutes: totals,
            reportedAsleepMinutes: nil,
            segments: valid,
            qualityScore: score,
            source: source,
            isLive: isLive
        )
    }

    public static func summary(
        asleepMinutes: Int,
        source: String,
        isLive: Bool,
        wakeTime: Date? = nil,
        bedtime: Date? = nil
    ) -> SleepDetailSnapshot {
        let cleanMinutes = max(0, asleepMinutes)
        let completion = Int(
            min(Double(cleanMinutes) / 480, 1) * 100
        )
        return SleepDetailSnapshot(
            bedtime: bedtime,
            wakeTime: wakeTime,
            stageMinutes: [:],
            reportedAsleepMinutes: cleanMinutes,
            segments: [],
            qualityScore: completion,
            source: source,
            isLive: isLive
        )
    }

    /// CareX-style scorecard rows for the quality score. With stage data the
    /// rows are 时长/75 + 修复占比/25 − 夜间清醒扣分；their sum is exactly
    /// `qualityScore`. Duration-only sources get a single completion row, and
    /// no data at all yields an empty array — the UI degrades instead of
    /// inventing a precise-looking breakdown.
    public var scoreBreakdown: [SleepScoreComponent] {
        guard source != HealthSourceID.band else { return [] }
        if hasStageBreakdown {
            return Self.stageScoreComponents(
                asleepMinutes: asleepMinutes,
                restorativeMinutes: (stageMinutes[.deep] ?? 0) + (stageMinutes[.rem] ?? 0),
                awakeMinutes: stageMinutes[.awake] ?? 0
            )
        }
        guard asleepMinutes > 0 else { return [] }
        return [
            SleepScoreComponent(
                id: "duration",
                title: L("sleep.score.durationCompletion"),
                observedValue: Self.hourLabel(minutes: asleepMinutes),
                earnedScore: qualityScore,
                maximumScore: 100,
                explanation: L("sleep.score.durationOnlyExplanation")
            ),
        ]
    }

    public static func stageScoreComponents(
        asleepMinutes: Int,
        restorativeMinutes: Int,
        awakeMinutes: Int
    ) -> [SleepScoreComponent] {
        let restorativeShare = asleepMinutes > 0
            ? Double(restorativeMinutes) / Double(asleepMinutes)
            : 0
        let duration = Int((min(Double(asleepMinutes) / 480, 1) * 75).rounded())
        let restoration = asleepMinutes > 0
            ? Int((min(restorativeShare / 0.40, 1) * 25).rounded())
            : 0
        let penalty = Int((min(Double(awakeMinutes) / 60, 1) * 10).rounded())
        return [
            SleepScoreComponent(
                id: "duration",
                title: L("sleep.score.sleepDuration"),
                observedValue: hourLabel(minutes: asleepMinutes),
                earnedScore: duration,
                maximumScore: 75,
                explanation: L("sleep.score.durationExplanation")
            ),
            SleepScoreComponent(
                id: "restoration",
                title: L("sleep.score.restoration"),
                observedValue: L(
                    "sleep.score.restorationObserved",
                    "\(restorativeMinutes)",
                    "\(Int((restorativeShare * 100).rounded()))"
                ),
                earnedScore: restoration,
                maximumScore: 25,
                explanation: L("sleep.score.restorationExplanation")
            ),
            SleepScoreComponent(
                id: "awake",
                title: L("sleep.score.awake"),
                observedValue: L("sleep.score.awakeObserved", "\(awakeMinutes)"),
                earnedScore: -penalty,
                maximumScore: -10,
                explanation: L("sleep.score.awakeExplanation")
            ),
        ]
    }

    private static func hourLabel(minutes: Int) -> String {
        let remainder = minutes % 60
        return remainder == 0
            ? L("sleep.duration.hours", "\(minutes / 60)")
            : L("sleep.duration.hoursMinutes", "\(minutes / 60)", "\(remainder)")
    }

    public static var preview: SleepDetailSnapshot {
        let end = Date()
        let start = end.addingTimeInterval(-7.5 * 3_600)
        return make(
            segments: [
                SleepStageSegment(
                    stage: .core,
                    start: start,
                    end: start.addingTimeInterval(3.6 * 3_600)
                ),
                SleepStageSegment(
                    stage: .deep,
                    start: start.addingTimeInterval(3.6 * 3_600),
                    end: start.addingTimeInterval(4.9 * 3_600)
                ),
                SleepStageSegment(
                    stage: .rem,
                    start: start.addingTimeInterval(4.9 * 3_600),
                    end: start.addingTimeInterval(6.8 * 3_600)
                ),
                SleepStageSegment(
                    stage: .awake,
                    start: start.addingTimeInterval(6.8 * 3_600),
                    end: start.addingTimeInterval(7.1 * 3_600)
                ),
            ],
            source: L("health.source.demo"),
            isLive: false
        )
    }
}

/// Only what actually changes a reference range. Stored on device with the
/// rest of the encrypted state and never sent anywhere by default.
public enum BiologicalSex: String, CaseIterable, Codable, Sendable {
    case unspecified
    case female
    case male

    public var title: String {
        switch self {
        case .unspecified: L("core.biologicalSex.unspecified")
        case .female: L("core.biologicalSex.female")
        case .male: L("core.biologicalSex.male")
        }
    }
}

public enum PhenoAgeBiomarker: String, CaseIterable, Codable, Identifiable, Sendable {
    case albumin
    case creatinine
    case glucose
    case cReactiveProtein
    case lymphocytePercentage
    case meanCellVolume
    case redCellDistributionWidth
    case alkalinePhosphatase
    case whiteBloodCellCount

    public var id: String { rawValue }

    public var title: String {
        L("phenoAge.biomarker.\(rawValue)")
    }

    public var unit: String {
        switch self {
        case .albumin: "g/L"
        case .creatinine: "μmol/L"
        case .glucose: "mmol/L"
        case .cReactiveProtein: "mg/L"
        case .lymphocytePercentage, .redCellDistributionWidth: "%"
        case .meanCellVolume: "fL"
        case .alkalinePhosphatase: "U/L"
        case .whiteBloodCellCount: "×10⁹/L"
        }
    }
}

public struct PhenoAgeInputs: Codable, Equatable, Sendable {
    public private(set) var values: [PhenoAgeBiomarker: Double]

    public init(values: [PhenoAgeBiomarker: Double] = [:]) {
        self.values = values.filter { $0.value.isFinite && $0.value > 0 }
    }

    public subscript(_ biomarker: PhenoAgeBiomarker) -> Double? {
        get { values[biomarker] }
        set {
            values[biomarker] = newValue.flatMap {
                $0.isFinite && $0 > 0 ? $0 : nil
            }
        }
    }

    public var missingBiomarkers: [PhenoAgeBiomarker] {
        PhenoAgeBiomarker.allCases.filter { values[$0] == nil }
    }
}

/// PhenoAge 的算法身份与版本。
///
/// 存在的理由是承诺 2 的第三种情形：**数字变了，先说清是身体变了、设备变了，
/// 还是算法变了**。同样九个数、同一个"PhenoAge"名字，两个实现能差出 3 岁——
/// 没有版本号，用户只会以为其中一个错了。恢复分早就有 `RecoveryAlgorithm`
/// 这套东西，PhenoAge 这条线一直缺。
///
/// 改动纪律与概念注册表一致：**改了计算含义就必须 +1**，哪怕只是取整方式。
public enum PhenoAgeAlgorithm {
    public static let id = "levine-2018-phenoage"
    /// v1：初版，实际年龄取整年。
    /// v2：实际年龄改为按到下一个生日的实际天数取小数——整年会让结果在
    ///     生日当天跳约 0.9 岁，身体没变只是过了个生日。
    public static let version = 2
    /// 人读的标签，如 `levine-2018-phenoage-v2`。进 provenance 时用它。
    public static var label: String { "\(id)-v\(version)" }

    /// 从用户上次看到的版本升上来，中间跨过了哪几个版本。
    /// 界面据此逐条说明改了什么，而不是笼统说一句"算法更新了"。
    public static func changes(since seen: Int) -> [Int] {
        guard seen < version else { return [] }
        return Array((seen + 1)...version)
    }
}

public enum PhenoAgeCalculator {
    /// Levine et al. (2018) phenotypic-age equation. Input units are exposed
    /// next to every field; partial panels deliberately return no result.
    /// 年龄收 `Double` 而不是整年：整年会让 PhenoAge 在生日当天跳约 0.9 岁，
    /// 身体没变，只是过了个生日。方程里的 age 项本来就是连续的。
    public static func calculate(
        chronologicalAge age: Double,
        inputs: PhenoAgeInputs
    ) -> Double? {
        guard (18.0...120.0).contains(age), inputs.missingBiomarkers.isEmpty else {
            return nil
        }
        guard
            let albumin = inputs[.albumin],
            let creatinine = inputs[.creatinine],
            let glucose = inputs[.glucose],
            let crp = inputs[.cReactiveProtein],
            let lymphocytes = inputs[.lymphocytePercentage],
            let mcv = inputs[.meanCellVolume],
            let rdw = inputs[.redCellDistributionWidth],
            let alkalinePhosphatase = inputs[.alkalinePhosphatase],
            let wbc = inputs[.whiteBloodCellCount]
        else {
            return nil
        }

        let linearPredictor = -19.907
            - 0.0336 * albumin
            + 0.0095 * creatinine
            + 0.1953 * glucose
            + 0.0954 * log(crp)
            - 0.0120 * lymphocytes
            + 0.0268 * mcv
            + 0.3306 * rdw
            + 0.00188 * alkalinePhosphatase
            + 0.0554 * wbc
            + 0.0804 * age
        let gamma = 0.0076927
        let mortality = 1 - exp(
            -exp(linearPredictor) * (exp(120 * gamma) - 1) / gamma
        )
        guard mortality > 0, mortality < 1 else { return nil }
        return 141.50225
            + log(-0.00553 * log(1 - mortality)) / 0.090165
    }
}

public struct BiologicalAgeFactor: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    /// Standard score against the same-age, same-sex reference range, signed
    /// so that positive always means "younger than the norm". Keeping the
    /// oriented z around lets the UI show a bar without re-deriving direction.
    public let favorableZ: Double
    /// Years this factor moved the estimate: positive ages you, negative takes
    /// years off. The factors sum to `deltaYears`, so a row that reads +1.2
    /// really is 1.2 of the years shown at the top.
    public let impactYears: Double
    /// The reading and the norm it was compared against, e.g. "52 次/分 ·
    /// 同龄常模 63". Shown verbatim so the number is checkable, not magic.
    public let detail: String

    public init(
        id: String,
        title: String,
        favorableZ: Double = 0,
        impactYears: Double,
        detail: String = ""
    ) {
        self.id = id
        self.title = title
        self.favorableZ = favorableZ
        self.impactYears = impactYears
        self.detail = detail
    }

    /// Estimates persist inside the encrypted state blob, and a state written
    /// by an older build has no `favorableZ`/`detail`. Decoding must not throw
    /// there — the whole app state hangs off the same container.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        favorableZ = try container.decodeIfPresent(Double.self, forKey: .favorableZ) ?? 0
        impactYears = try container.decode(Double.self, forKey: .impactYears)
        detail = try container.decodeIfPresent(String.self, forKey: .detail) ?? ""
    }
}

public struct BiologicalAgeEstimate: Codable, Equatable, Sendable {
    public let chronologicalAge: Int
    public let estimatedAge: Double
    /// Half-width of the plausible range, in years. Two markers cannot pin an
    /// age to a tenth of a year, and printing "34.2" without this next to it
    /// is the single most misleading thing this screen could do.
    public let marginYears: Double
    /// Share of the full marker weight that was actually available, 0–1.
    public let confidence: Double
    public let factors: [BiologicalAgeFactor]
    /// One line naming the method, so the number is attributable.
    public let method: String
    public let disclaimer: String

    public init(
        chronologicalAge: Int,
        estimatedAge: Double,
        marginYears: Double = 8,
        confidence: Double,
        factors: [BiologicalAgeFactor],
        method: String = BiologicalAgeEstimator.methodSummary,
        disclaimer: String
    ) {
        self.chronologicalAge = chronologicalAge
        self.estimatedAge = estimatedAge
        self.marginYears = marginYears
        self.confidence = confidence
        self.factors = factors
        self.method = method
        self.disclaimer = disclaimer
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        chronologicalAge = try container.decode(Int.self, forKey: .chronologicalAge)
        estimatedAge = try container.decode(Double.self, forKey: .estimatedAge)
        marginYears = try container.decodeIfPresent(Double.self, forKey: .marginYears) ?? 8
        confidence = try container.decode(Double.self, forKey: .confidence)
        factors = try container.decode([BiologicalAgeFactor].self, forKey: .factors)
        method = try container.decodeIfPresent(String.self, forKey: .method)
            ?? BiologicalAgeEstimator.methodSummary
        disclaimer = try container.decode(String.self, forKey: .disclaimer)
    }

    /// A single metric can swing from one noisy reading, so a concrete body
    /// age is only shown after at least two independent signals are present.
    public var isDisplayable: Bool {
        factors.count >= 2
    }

    public var completeness: Double {
        confidence
    }

    public var deltaYears: Double {
        estimatedAge - Double(chronologicalAge)
    }

    /// 加速度计／可穿戴数据推年龄的绝对误差下限。
    ///
    /// 已核实的公开数字都落在 14–19 年这一档：Rahman & Adjeroh 2019 自己最优
    /// 的 ConvLSTM 是 RMSE 15.74 年（MAE 12.6），同一张表里给 Pyrkov 的 1D CNN
    /// 记的是 18.81 年；另有综述把 Pyrkov 的 CNN 记作 14.0 年。取最小的 14
    /// 当下限，是刻意偏保守——真实误差只会更大，不会更小。
    ///
    /// 注意这里**不**主张「这类模型无法在个体层面排序死亡风险」。那是
    /// Pyrkov 那篇 "too much of a good thing?" 的论点，但 Rahman & Adjeroh
    /// 2019 明确反驳过：“improved CA estimation may not always lead to a
    /// deterioration in BA estimation”。这个争论没有定论，所以别拿它当
    /// 产品决策的依据；这里只依赖那个没有争议的事实——误差有十几年。
    ///
    /// `marginYears` 回答的是另一个问题：「这几项指标彼此吻合吗」（满配 ±2.5）。
    /// 它不回答「这个岁数离真实年龄有多远」。上屏的区间必须由后者主导，
    /// 否则一个 ±2.5 的误差条会让这个数字看起来比任何文献支持的都精确。
    public static let literatureRMSEYears: Double = 14

    /// 上屏用的区间半宽：内部一致性与文献误差取大者。
    public var displayMarginYears: Double {
        max(marginYears, Self.literatureRMSEYears)
    }

    /// The estimate as a range. This is the honest form of the number and the
    /// one the detail screen leads with.
    public var lowerBoundYears: Double {
        max(estimatedAge - displayMarginYears, 18)
    }

    public var upperBoundYears: Double {
        min(estimatedAge + displayMarginYears, 100)
    }

    /// True when the whole plausible range sits below chronological age — the
    /// only case where "younger than your age" survives the error bars.
    public var isConfidentlyYounger: Bool {
        upperBoundYears < Double(chronologicalAge)
    }

    public var isConfidentlyOlder: Bool {
        lowerBoundYears > Double(chronologicalAge)
    }

    public var missingFactorTitles: [String] {
        let available = Set(factors.map(\.id))
        return BiologicalAgeEstimator.markers.compactMap { marker in
            available.contains(marker.id) ? nil : marker.title
        }
    }
}

/// 身体年龄估算。
///
/// 旧版本是四项手写加减分（`(RHR − 65) / 5` 之类），阈值拍脑袋、四项等权、
/// 睡眠项还只加不减，于是任何人只要睡得不是正好 7.5 小时就被系统性判老。
/// 这一版换成常模参照的标准分：每项指标先跟「同年龄、同生理性别」的参考
/// 均值比，换成 z 分，再按证据强度加权换算成年数。这是 Klemera–Doubal
/// (2006) 与 PhenoAge (Levine 2018) 那一系「把指标对年龄回归、再反解年龄」
/// 的简化版——它们的开源实现见 BioAge R 包（Kwon & Belsky, GeroScience 2021）。
///
/// 两点必须说清楚：
/// 1. 那一系方法用的是血检指标，我们用的是可穿戴指标，二者不等价。可穿戴
///    路线的文献（Pyrkov 2018、Rahman & Adjeroh 2019，均为 NHANES 加速度计
///    数据）报告的 RMSE 是 14–16 岁——所以这里必须输出置信区间，绝不能只给
///    一个精确到小数点后一位的数。
/// 2. 下面的常模系数是按公开人群数据取的近似值，不是我们自己拟合的。它们
///    集中在这一个地方，将来换成真实拟合结果只需要改这些常数。
public enum BiologicalAgeEstimator {
    public static let methodSummary = L("bodyAge.methodSummary")

    /// 一项参与计算的指标。
    public struct Marker: Sendable {
        public let id: String
        public let title: String
        /// 权重按与全因死亡率关联的证据强度排：心肺耐力最强，步数最弱。
        public let weight: Double
        /// 1 个标准差折算多少年。刻意取得比原始回归斜率保守——VO₂max 的
        /// 真实斜率约每年 0.4 ml/kg/min，1 SD 名义上接近 19 年，直接照搬会
        /// 让一次测量误差变成十几岁的跳动。
        public let yearsPerStandardDeviation: Double
    }

    public static let markers: [Marker] = [
        Marker(id: "vo2", title: L("bodyAge.marker.vo2"), weight: 0.34, yearsPerStandardDeviation: 9),
        Marker(id: "hrv", title: L("bodyAge.marker.hrv"), weight: 0.22, yearsPerStandardDeviation: 5),
        Marker(id: "rhr", title: L("bodyAge.marker.rhr"), weight: 0.22, yearsPerStandardDeviation: 4),
        Marker(id: "sleep", title: L("bodyAge.marker.sleep"), weight: 0.11, yearsPerStandardDeviation: 3),
        Marker(id: "steps", title: L("bodyAge.marker.steps"), weight: 0.11, yearsPerStandardDeviation: 3),
    ]

    /// 总偏移的上限。超过这个幅度的「年轻／衰老」不是这几项指标能支撑的。
    public static let maximumOffsetYears: Double = 12

    public static func estimate(
        chronologicalAge: Int,
        sex: BiologicalSex = .unspecified,
        restingHeartRate: Int? = nil,
        hrvMilliseconds: Int? = nil,
        sleepMinutes: Int? = nil,
        steps: Int? = nil,
        vo2Max: Double? = nil
    ) -> BiologicalAgeEstimate {
        var scored: [(marker: Marker, z: Double, detail: String)] = []

        if let vo2Max, vo2Max > 0 {
            let norm = vo2MaxNorm(age: chronologicalAge, sex: sex)
            scored.append((
                marker(id: "vo2"),
                clampZ((vo2Max - norm.mean) / norm.standardDeviation),
                L(
                    "bodyAge.detail.vo2",
                    round1(vo2Max).formattedOneDecimal,
                    round1(norm.mean).formattedOneDecimal
                )
            ))
        }
        if let hrvMilliseconds {
            let norm = hrvNorm(age: chronologicalAge)
            scored.append((
                marker(id: "hrv"),
                clampZ((Double(hrvMilliseconds) - norm.mean) / norm.standardDeviation),
                L("bodyAge.detail.hrv", "\(hrvMilliseconds)", "\(Int(norm.mean.rounded()))")
            ))
        }
        if let restingHeartRate {
            let norm = restingHeartRateNorm(sex: sex)
            // 静息心率是「越低越年轻」，方向和上面两项相反。
            scored.append((
                marker(id: "rhr"),
                clampZ((norm.mean - Double(restingHeartRate)) / norm.standardDeviation),
                L("bodyAge.detail.rhr", "\(restingHeartRate)", "\(Int(norm.mean.rounded()))")
            ))
        }
        if let sleepMinutes {
            let hours = Double(sleepMinutes) / 60
            scored.append((
                marker(id: "sleep"),
                sleepZ(hours: hours),
                L("bodyAge.detail.sleep", round1(hours).formattedOneDecimal)
            ))
        }
        if let steps {
            let norm = stepsNorm(age: chronologicalAge)
            scored.append((
                marker(id: "steps"),
                clampZ((Double(steps) - norm.mean) / norm.standardDeviation),
                L("bodyAge.detail.steps", "\(steps)", "\(Int(norm.mean.rounded()))")
            ))
        }

        let totalWeight = scored.reduce(0) { $0 + $1.marker.weight }
        let factors = scored.map { item -> BiologicalAgeFactor in
            // 权重按「实际拿到的指标」归一化，所以只有一项数据时它也不会被
            // 稀释成几乎没有影响——但整体幅度会被下面的 margin 打上问号。
            let share = totalWeight > 0 ? item.marker.weight / totalWeight : 0
            return BiologicalAgeFactor(
                id: item.marker.id,
                title: item.marker.title,
                favorableZ: round1(item.z),
                impactYears: round1(
                    -item.z * item.marker.yearsPerStandardDeviation * share
                ),
                detail: item.detail
            )
        }

        let offset = min(
            max(factors.map(\.impactYears).reduce(0, +), -maximumOffsetYears),
            maximumOffsetYears
        )
        let age = factors.isEmpty
            ? Double(chronologicalAge)
            : min(max(Double(chronologicalAge) + offset, 18), 100)
        let coverage = min(totalWeight, 1)

        return BiologicalAgeEstimate(
            chronologicalAge: chronologicalAge,
            estimatedAge: round1(age),
            // 满配约 ±2.5 岁，只有一项时接近 ±9 岁。即便满配也远小于可穿戴
            // 文献报告的 RMSE：这里的区间描述的是「这几项指标内部的一致性」，
            // 不是对真实生理年龄的绝对误差。
            marginYears: factors.isEmpty
                ? 0
                : ((2.5 + 7.5 * (1 - coverage)) * 2).rounded() / 2,
            confidence: round2(coverage),
            factors: factors,
            method: methodSummary,
            disclaimer: L("bodyAge.disclaimer")
        )
    }

    // MARK: - 常模

    public struct Norm: Sendable {
        public let mean: Double
        public let standardDeviation: Double

        public init(mean: Double, standardDeviation: Double) {
            self.mean = mean
            self.standardDeviation = standardDeviation
        }
    }

    /// VO₂max 随年龄下降约每年 0.4（男）/ 0.35（女）ml/kg/min，截距按
    /// HUNT 队列（Nes 等）非运动 VO₂max 模型的量级取。
    public static func vo2MaxNorm(age: Int, sex: BiologicalSex) -> Norm {
        let years = Double(min(max(age, 18), 90))
        return switch sex {
        case .male:
            Norm(mean: max(55 - 0.40 * years, 18), standardDeviation: 7.5)
        case .female:
            Norm(mean: max(46 - 0.35 * years, 15), standardDeviation: 6.5)
        case .unspecified:
            Norm(mean: max(50.5 - 0.375 * years, 16.5), standardDeviation: 7)
        }
    }

    /// 隔夜 SDNN 随年龄下降。个体间离散很大，所以标准差给得宽——这正是
    /// HRV 单独一项不该主导结果的原因。
    public static func hrvNorm(age: Int) -> Norm {
        let years = Double(min(max(age, 18), 90))
        return Norm(mean: max(62 - 0.45 * years, 18), standardDeviation: 16)
    }

    /// 静息心率几乎不随年龄变化，所以这里不带年龄项——只按生理性别分。
    public static func restingHeartRateNorm(sex: BiologicalSex) -> Norm {
        switch sex {
        case .male: Norm(mean: 62, standardDeviation: 8)
        case .female: Norm(mean: 65, standardDeviation: 8)
        case .unspecified: Norm(mean: 63.5, standardDeviation: 8)
        }
    }

    public static func stepsNorm(age: Int) -> Norm {
        let years = Double(min(max(age, 18), 90))
        return Norm(
            mean: min(max(10_500 - 60 * years, 4_000), 10_500),
            standardDeviation: 3_000
        )
    }

    /// 睡眠是唯一的双侧指标：太少和太多都不好，但落在区间内要给正分，
    /// 而不是像旧版那样「最好也只是不扣分」。偏短罚得比偏长重。
    public static func sleepZ(hours: Double) -> Double {
        if hours < 7 {
            clampZ(hours - 7)
        } else if hours > 8.5 {
            clampZ((8.5 - hours) / 1.5)
        } else {
            0.4
        }
    }

    // MARK: - 小工具

    private static func marker(id: String) -> Marker {
        markers.first { $0.id == id } ?? markers[0]
    }

    /// ±2.5 之外的读数多半是设备噪声或录入错误，不该被当成真实的极端体质。
    public static func clampZ(_ value: Double) -> Double {
        min(max(value, -2.5), 2.5)
    }

    private static func round1(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    private static func round2(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }
}

extension Double {
    fileprivate var formattedOneDecimal: String {
        String(format: "%.1f", self)
    }
}

public struct MealRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let title: String
    public let calories: Int
    public let proteinGrams: Double?
    public let carbohydrateGrams: Double?
    public let fatGrams: Double?
    public let visibleGroups: [MealFoodGroup]?

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        title: String,
        calories: Int,
        proteinGrams: Double? = nil,
        carbohydrateGrams: Double? = nil,
        fatGrams: Double? = nil,
        visibleGroups: [MealFoodGroup]? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.title = title
        self.calories = max(0, calories)
        self.proteinGrams = proteinGrams.map { max(0, $0) }
        self.carbohydrateGrams = carbohydrateGrams.map { max(0, $0) }
        self.fatGrams = fatGrams.map { max(0, $0) }
        self.visibleGroups = visibleGroups
    }
}

public struct NutritionSummary: Codable, Equatable, Sendable {
    public let calories: Int
    public let calorieGoal: Int
    public let proteinGrams: Double
    public let carbohydrateGrams: Double
    public let fatGrams: Double
    public let mealCount: Int

    public var hasCompleteMacroData: Bool {
        proteinGrams > 0 || carbohydrateGrams > 0 || fatGrams > 0
    }

    public var goalProgress: Double {
        guard calorieGoal > 0 else { return 0 }
        return min(max(Double(calories) / Double(calorieGoal), 0), 2)
    }

    public static func make(
        records: [MealRecord],
        calorieGoal: Int
    ) -> NutritionSummary {
        NutritionSummary(
            calories: records.map(\.calories).reduce(0, +),
            calorieGoal: max(0, calorieGoal),
            proteinGrams: records.compactMap(\.proteinGrams).reduce(0, +),
            carbohydrateGrams: records.compactMap(\.carbohydrateGrams).reduce(0, +),
            fatGrams: records.compactMap(\.fatGrams).reduce(0, +),
            mealCount: records.count
        )
    }
}

public struct BodyMeasurement: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let weightKilograms: Double
    public let heightCentimeters: Double?
    /// Body fat percentage. Smart scales write this to Google Health, but a
    /// gym InBody printout or a caliper reading has nowhere else to live, so
    /// the user can type it in.
    public let bodyFatPercentage: Double?
    /// Waist circumference in centimeters. No wearable measures it, and it
    /// tracks visceral fat better than BMI does, so it is entry-only.
    public let waistCentimeters: Double?

    public var bodyMassIndex: Double? {
        guard let heightCentimeters, heightCentimeters > 0 else { return nil }
        let heightMeters = heightCentimeters / 100
        return weightKilograms / (heightMeters * heightMeters)
    }

    /// Waist-to-height ratio. The 0.5 line ("keep your waist under half your
    /// height") is the reason to collect waist at all — it separates two
    /// people who share a BMI but not a body shape.
    public var waistToHeightRatio: Double? {
        guard
            let waistCentimeters,
            let heightCentimeters,
            heightCentimeters > 0
        else { return nil }
        return waistCentimeters / heightCentimeters
    }

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        weightKilograms: Double,
        heightCentimeters: Double? = nil,
        bodyFatPercentage: Double? = nil,
        waistCentimeters: Double? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.weightKilograms = min(max(weightKilograms, 20), 400)
        self.heightCentimeters = heightCentimeters
        self.bodyFatPercentage = bodyFatPercentage.map { min(max($0, 3), 70) }
        self.waistCentimeters = waistCentimeters.map { min(max($0, 40), 200) }
    }
}

/// 身体年龄趋势上的一点。单日估算的噪声比真实变化大得多，所以这条曲线
/// 上的每个点都是 7 天滚动窗口的中位数结果，而不是当天读数。
public struct BiologicalAgePoint: Identifiable, Codable, Equatable, Sendable {
    public let date: Date
    public let estimatedAge: Double
    public let chronologicalAge: Int

    public var id: Date { date }

    public var deltaYears: Double {
        estimatedAge - Double(chronologicalAge)
    }

    public init(date: Date, estimatedAge: Double, chronologicalAge: Int) {
        self.date = date
        self.estimatedAge = estimatedAge
        self.chronologicalAge = chronologicalAge
    }
}

public struct HealthDetailsSnapshot: Codable, Equatable, Sendable {
    public var sleep: SleepDetailSnapshot
    public var biologicalAge: BiologicalAgeEstimate?
    /// 最近 90 天的身体年龄曲线。空数组表示历史还不够长。
    public var bodyAgeTrend: [BiologicalAgePoint]
    public var origin: HealthDataOrigin

    public init(
        sleep: SleepDetailSnapshot,
        biologicalAge: BiologicalAgeEstimate?,
        bodyAgeTrend: [BiologicalAgePoint] = [],
        origin: HealthDataOrigin
    ) {
        self.sleep = sleep
        self.biologicalAge = biologicalAge
        self.bodyAgeTrend = bodyAgeTrend
        self.origin = origin
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sleep = try container.decode(SleepDetailSnapshot.self, forKey: .sleep)
        biologicalAge = try container.decodeIfPresent(
            BiologicalAgeEstimate.self,
            forKey: .biologicalAge
        )
        bodyAgeTrend = try container.decodeIfPresent(
            [BiologicalAgePoint].self,
            forKey: .bodyAgeTrend
        ) ?? []
        origin = try container.decode(HealthDataOrigin.self, forKey: .origin)
    }

    public static var preview: HealthDetailsSnapshot {
        HealthDetailsSnapshot(
            sleep: .preview,
            biologicalAge: BiologicalAgeEstimator.estimate(
                chronologicalAge: 40,
                sex: .unspecified,
                restingHeartRate: 54,
                hrvMilliseconds: 62,
                sleepMinutes: 408,
                steps: 8_426,
                vo2Max: 46.8
            ),
            bodyAgeTrend: (0..<12).map { index in
                let weeksAgo = 11 - index
                return BiologicalAgePoint(
                    date: Calendar.current.date(
                        byAdding: .day,
                        value: -weeksAgo * 7,
                        to: Date()
                    ) ?? Date(),
                    estimatedAge: 38.4 - Double(index) * 0.18
                        + [0.0, 0.3, -0.2, 0.1, 0.4, -0.3, 0.2, 0.0, -0.1, 0.3, -0.2, 0.1][index],
                    chronologicalAge: 40
                )
            },
            origin: .demo
        )
    }

    public static var unavailable: HealthDetailsSnapshot {
        HealthDetailsSnapshot(
            sleep: SleepDetailSnapshot(
                bedtime: nil,
                wakeTime: nil,
                stageMinutes: [:],
                segments: [],
                qualityScore: 0,
                source: L("health.source.unauthorized"),
                isLive: false
            ),
            biologicalAge: nil,
            origin: .unavailable
        )
    }
}

extension AsterState {
    /// Only public-source deep/light labels are projected. Start/movement markers remain raw.
    /// The latest night is selected by wake day; another source's same-night sleep wins.
    mutating func applyBandSleep(_ snapshot: BandHealthSnapshot, calendar: Calendar) {
        let eligible = snapshot.records.compactMap { record -> (Date, Date, SleepStageKind)? in
            guard case let .sleep(start, end, raw) = record else { return nil }
            let stage: SleepStageKind
            switch raw {
            case 2: stage = .deep
            case 3: stage = .core
            default: return nil
            }
            return (start, end, stage)
        }
        guard let latestEnd = eligible.map({ $0.1 }).max() else { return }
        let wakeDay = calendar.startOfDay(for: latestEnd)
        let night = eligible.filter {
            // Night window ends at noon on the wake day, preventing multi-night concatenation.
            $0.1 > wakeDay.addingTimeInterval(-12 * 3600) && $0.1 <= wakeDay.addingTimeInterval(12 * 3600)
        }.sorted { $0.0 < $1.0 }
        guard !night.isEmpty else { return }
        var previousEnd: Date?
        for interval in night {
            guard previousEnd == nil || interval.0 >= previousEnd! else { return }
            previousEnd = interval.1
        }
        let current = healthDetails.sleep
        if let wake = current.wakeTime, current.source != HealthSourceID.band,
           wake >= wakeDay.addingTimeInterval(-12 * 3600) { return }
        if let wake = current.wakeTime, wake > latestEnd { return }
        // Preserve existing segment IDs across identical replays.
        let segments = night.map { start, end, stage in
            current.segments.first { $0.start == start && $0.end == end && $0.stage == stage }
                ?? SleepStageSegment(stage: stage, start: start, end: end)
        }
        let totals = Dictionary(grouping: segments, by: \.stage).mapValues { $0.reduce(0) { $0 + $1.minutes } }
        healthDetails.sleep = SleepDetailSnapshot(bedtime: segments.first?.start, wakeTime: segments.last?.end,
            stageMinutes: totals, segments: segments, qualityScore: 0, source: HealthSourceID.band, isLive: true)
        healthDetails.origin = .live
        // Deep/light fragments do not establish a whole night's duration. Keep them out
        // of DailyHealthRecord sleep totals and recovery scoring until device confirmation.
    }
}
