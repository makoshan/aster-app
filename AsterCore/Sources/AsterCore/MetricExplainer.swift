import Foundation

/// 指标释义：这是什么、怎么测出来的、星律怎么取这个数、怎么进入恢复分。
///
/// 恢复分把睡眠、HRV、静息心率压成一个 0–100 的数字，界面上很容易被当成
/// 体检指标读。这里把几件事分开说清楚：设备侧的测量原理（含它测不准的
/// 地方）、本机的取数口径、换算成分数的公式，以及每项参考区间在文献里
/// 究竟站得住多少。自定阈值一律标成自定，不借医学标准的名义。
public enum MetricTopic: String, CaseIterable, Identifiable, Codable, Sendable {
    case recovery
    case sleep
    case hrv
    case restingHeartRate
    case steps
    /// 可比性本身。它不是一个"指标"，是读数的属性——但用户第一次在首页
    /// 看到"多来源"而不是一个数字时，需要有个地方讲清为什么。
    ///
    /// 多源、口径、覆盖率、基线来源一致性都收在这一条里，**不各立门户**：
    /// 它们是同一件事的四个侧面，拆成四个 topic 只会让人以为要学四样东西。
    case activeEnergy
    case comparability

    public var id: String { rawValue }

    public init(_ kind: MetricKind) {
        switch kind {
        case .sleep: self = .sleep
        case .hrv: self = .hrv
        case .restingHeartRate: self = .restingHeartRate
        case .steps: self = .steps
        case .activeEnergy: self = .activeEnergy
        }
    }
}

/// 参考区间的依据强度。分三档而不是笼统写「仅供参考」，是因为这三项的
/// 底气差别很大：睡眠时长有共识文件，静息心率只有方向性证据，HRV 的
/// 换算端点完全是产品自己定的。
public enum MetricEvidenceStrength: String, Codable, Equatable, Sendable {
    /// 有公开的共识声明或指南支撑该参考区间。
    case consensus
    /// 方向性（越高/越低越好）有研究支撑，但具体阈值没有。
    case directional
    /// 端点与算法完全由产品自定，未经外部验证。
    case productDefined

    public var title: String {
        L("evidence.\(rawValue).title")
    }
}

public struct MetricDefinition: Identifiable, Equatable, Sendable {
    public let topic: MetricTopic
    public let title: String
    /// 观测值的真实单位；和分数的 0–100 不是一回事。
    public let unit: String
    /// 这个指标本身是什么。
    public let whatItIs: String
    /// 设备侧的测量技术与它的已知误差来源。
    public let howMeasured: String
    /// 星律读的是哪个数据类型、哪个时间窗、取最新还是求和。
    public let appPipeline: String
    /// 换算成恢复分贡献分的公式。
    public let scoreRule: String
    public let evidence: MetricEvidenceStrength
    /// 依据强度的具体出处与局限。
    public let evidenceDetail: String
    /// 什么会让它变化。为空表示这一项还没写释义，界面不显示空标题。
    public let influences: [BiomarkerInfluence]
    /// 想让这项好转，能做什么。为空表示这一项没有可操作建议。
    public let improvements: [MetricImprovement]

    public var id: MetricTopic { topic }

    public init(
        topic: MetricTopic,
        title: String,
        unit: String,
        whatItIs: String,
        howMeasured: String,
        appPipeline: String,
        scoreRule: String,
        evidence: MetricEvidenceStrength,
        evidenceDetail: String,
        influences: [BiomarkerInfluence] = [],
        improvements: [MetricImprovement] = []
    ) {
        self.topic = topic
        self.title = title
        self.unit = unit
        self.whatItIs = whatItIs
        self.howMeasured = howMeasured
        self.appPipeline = appPipeline
        self.scoreRule = scoreRule
        self.evidence = evidence
        self.evidenceDetail = evidenceDetail
        self.influences = influences
        self.improvements = improvements
    }
}

/// 一条改进建议：做什么 + 这条建议的依据有多硬。
///
/// 和 `BiomarkerInfluence` 分开，是因为两者回答的问题不同：影响因素说的是
/// 「什么会让这个数变」（包括佩戴方式这类只会失真、无从改善的），建议说的是
/// 「你能做什么」。把只会让读数失真的因素混进建议里，等于让用户去「改善」
/// 一个测量误差。
///
/// 三条纪律，和释义那边同源：
/// 1. **不读用户当前的值。** 这里没有「你的 HRV 偏低，所以……」——那需要
///    个体化判断，App 不具备。
/// 2. **不写剂量与疗程。** 不给「每天补 400 mg 镁」这种；那是医嘱。
/// 3. **逐条标依据强度。** 「规律有氧能降静息心率」和「睡前少看手机」不是
///    同一种确定程度，不标出来读者会一视同仁。
public struct MetricImprovement: Identifiable, Equatable, Sendable {
    public let id: String
    public let evidence: MetricEvidenceStrength

    public init(id: String, evidence: MetricEvidenceStrength) {
        self.id = id
        self.evidence = evidence
    }

    public func text(for topic: MetricTopic) -> String {
        L("metricTopic.\(topic.rawValue).improve.\(id)")
    }
}

public enum MetricExplainer {
    // 只按主题查，不再重载一个吃 MetricKind 的版本：两个枚举的 case 同名，
    // 重载会让 `definition(for: .hrv)` 这种写法直接歧义到编译不过。
    // 调用方从 MetricKind 出发时先写 MetricTopic(kind)。
    public static var all: [MetricDefinition] {
        MetricTopic.allCases.map(definition(for:))
    }

    /// 释义文案全部按主题 id 查表；这里只留「哪一项的依据有多硬」这个判断，
    /// 因为那是数据不是文案——换语言不该换掉证据强度。
    public static func definition(for topic: MetricTopic) -> MetricDefinition {
        MetricDefinition(
            topic: topic,
            title: L("metricTopic.\(topic.rawValue).title"),
            unit: L("metricTopic.\(topic.rawValue).unit"),
            whatItIs: L("metricTopic.\(topic.rawValue).whatItIs"),
            howMeasured: L("metricTopic.\(topic.rawValue).howMeasured"),
            appPipeline: L("metricTopic.\(topic.rawValue).appPipeline"),
            scoreRule: L("metricTopic.\(topic.rawValue).scoreRule"),
            evidence: evidence(for: topic),
            evidenceDetail: L("metricTopic.\(topic.rawValue).evidenceDetail"),
            influences: influences(for: topic),
            improvements: improvements(for: topic)
        )
    }

    /// 什么会让这个指标变化。和血液指标那边同一条纪律：只陈述因素与方向，
    /// 每条标依据强度，不读用户当前的值，不给个人建议。
    ///
    /// 设备指标里 `distorts` 的分量比血液指标更重——佩戴方式、取窗口径、
    /// 多设备重复计数造成的差异，看起来和身体变化一模一样，不单独说清楚
    /// 就会被当成身体变了。
    static func influences(for topic: MetricTopic) -> [BiomarkerInfluence] {
        switch topic {
        case .recovery:
            [
                BiomarkerInfluence(id: "shortSleep", direction: .lowers, evidence: .productDefined),
                BiomarkerInfluence(id: "lowerHRV", direction: .lowers, evidence: .productDefined),
                BiomarkerInfluence(id: "elevatedRestingHeartRate", direction: .lowers, evidence: .productDefined),
                BiomarkerInfluence(id: "missingInputs", direction: .distorts, evidence: .productDefined),
                BiomarkerInfluence(id: "sourceChange", direction: .distorts, evidence: .productDefined),
            ]
        case .sleep:
            [
                BiomarkerInfluence(id: "notWorn", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "stagingAccuracy", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "alcohol", direction: .lowers, evidence: .directional),
                BiomarkerInfluence(id: "caffeine", direction: .lowers, evidence: .directional),
                BiomarkerInfluence(id: "napFragmentation", direction: .distorts, evidence: .directional),
            ]
        case .hrv:
            [
                BiomarkerInfluence(id: "methodMismatch", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "opticalArtifact", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "breathingAndPosture", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "alcohol", direction: .lowers, evidence: .directional),
                BiomarkerInfluence(id: "acuteTrainingLoad", direction: .lowers, evidence: .directional),
                BiomarkerInfluence(id: "illnessAndSleepDebt", direction: .lowers, evidence: .directional),
            ]
        case .restingHeartRate:
            [
                BiomarkerInfluence(id: "measurementWindow", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "aerobicFitness", direction: .lowers, evidence: .directional),
                BiomarkerInfluence(id: "illnessFever", direction: .raises, evidence: .consensus),
                BiomarkerInfluence(id: "alcohol", direction: .raises, evidence: .directional),
                BiomarkerInfluence(id: "heatAndHydration", direction: .raises, evidence: .directional),
            ]
        case .steps:
            [
                BiomarkerInfluence(id: "wearLocation", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "armStationary", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "multipleDevices", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "deviceDifference", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "slowGait", direction: .distorts, evidence: .directional),
            ]
        // 可比性不是一个会「变化」的指标，它是读数的属性——整页都在讲
        // 什么会让两个数不可比，再列一遍就是重复。
        case .activeEnergy:
            [
                BiomarkerInfluence(id: "moreMovement", direction: .raises, evidence: .consensus),
                BiomarkerInfluence(id: "higherBodyMass", direction: .raises, evidence: .consensus),
                // 这一条是设备差异不是身体变化，必须单列——换表那天数字会跳。
                BiomarkerInfluence(id: "estimationModel", direction: .distorts, evidence: .productDefined),
                BiomarkerInfluence(id: "notWorn", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "sourceChange", direction: .distorts, evidence: .productDefined),
            ]
        case .comparability:
            []
        }
    }

    /// 每项能做什么。只列生活方式动作，不含剂量、不含疗程、不读用户的值。
    ///
    /// 可比性那一条是特例：它不是「身体能改善」的指标，但「让两天的读数可比」
    /// 恰恰全是可操作的——固定同一块表、固定佩戴方式、固定测量时段。
    static func improvements(for topic: MetricTopic) -> [MetricImprovement] {
        switch topic {
        case .recovery:
            [
                MetricImprovement(id: "sleepRegularity", evidence: .consensus),
                MetricImprovement(id: "loadBalance", evidence: .directional),
                MetricImprovement(id: "alcohol", evidence: .directional),
                MetricImprovement(id: "completeInputs", evidence: .productDefined),
            ]
        case .sleep:
            [
                MetricImprovement(id: "fixedWakeTime", evidence: .consensus),
                MetricImprovement(id: "lightExposure", evidence: .consensus),
                MetricImprovement(id: "caffeineCutoff", evidence: .directional),
                MetricImprovement(id: "alcohol", evidence: .directional),
                MetricImprovement(id: "coolDarkRoom", evidence: .directional),
            ]
        case .hrv:
            [
                MetricImprovement(id: "sleepFirst", evidence: .directional),
                MetricImprovement(id: "aerobicBase", evidence: .directional),
                MetricImprovement(id: "alcohol", evidence: .directional),
                MetricImprovement(id: "slowBreathing", evidence: .directional),
                MetricImprovement(id: "sameConditions", evidence: .consensus),
            ]
        case .restingHeartRate:
            [
                MetricImprovement(id: "aerobicBase", evidence: .consensus),
                MetricImprovement(id: "hydration", evidence: .directional),
                MetricImprovement(id: "alcohol", evidence: .directional),
                MetricImprovement(id: "recoveryDays", evidence: .directional),
            ]
        case .steps:
            [
                MetricImprovement(id: "breakUpSitting", evidence: .consensus),
                MetricImprovement(id: "walkCommute", evidence: .directional),
                MetricImprovement(id: "carryPhone", evidence: .productDefined),
            ]
        case .activeEnergy:
            [
                MetricImprovement(id: "dailyMovement", evidence: .consensus),
                MetricImprovement(id: "breakUpSitting", evidence: .directional),
                MetricImprovement(id: "wearConsistently", evidence: .productDefined),
            ]
        case .comparability:
            [
                MetricImprovement(id: "oneDevice", evidence: .consensus),
                MetricImprovement(id: "sameWear", evidence: .consensus),
                MetricImprovement(id: "sameWindow", evidence: .consensus),
            ]
        }
    }

    private static func evidence(for topic: MetricTopic) -> MetricEvidenceStrength {
        switch topic {
        case .recovery: .productDefined
        case .sleep: .consensus
        case .hrv: .productDefined
        case .restingHeartRate: .directional
        case .steps: .directional
        // 活动消耗是设备按心率和动作推的估算值，不是实测能量——
        // 方向性证据，不是共识区间。
        case .activeEnergy: .directional
        // 规则来自统计量定义与已记录事故，不是某条参考区间——
        // 但阈值（比如"换来源就重学"）是产品自定的，如实归到自定档。
        case .comparability: .productDefined
        }
    }
}

/// 「你现在这个数是高还是低」。
///
/// 释义卡回答「这是什么」，这里回答「那我这个数怎么样」——用户看完曲线后
/// 真正想知道的那一句。三条纪律决定了它长这样：
///
/// 1. **只和自己比。** 参照永远是这个人自己最近 `RecoveryBaseline.windowDays`
///    天的稳健中位数，不是人群
///    区间。HRV 的个体差异大到和别人比绝对值没有意义（释义里也是这么写的），
///    静息心率同理。
/// 2. **口径不同不比。** HRV 的基线只收同口径同来源的历史，跨口径的「比基线
///    低 12 ms」是范畴错误。这一条直接复用 `Comparability` 那条唯一裁决口。
/// 3. **攒够天数才说。** 不足 `RecoveryBaseline.minimumDays` 天就如实说还差
///    几天，不拿两天的数据宣布高低。
public enum MetricStanding: Equatable, Sendable {
    /// 今天没有这一项的读数。
    case noReading
    /// 还没攒够能比的天数；带上还差几天。
    case needsMoreDays(Int)
    /// 高于/低于/接近个人基线，`percent` 是相对基线的百分比（已取绝对值）。
    case above(percent: Int, baselineDays: Int)
    case near(baselineDays: Int)
    case below(percent: Int, baselineDays: Int)

    /// 差多少才算「不是日常波动」。10% 与体征页那条趋势线同一个门槛——
    /// 两处对同一个数说不同的话，比都不说更糟。
    public static let significantRelativeDelta = 0.10

    public var summary: String {
        switch self {
        case .noReading:
            L("metricStanding.noReading")
        case let .needsMoreDays(days):
            L("metricStanding.needsMoreDays", days)
        case let .above(percent, days):
            L("metricStanding.above", percent, days)
        case let .near(days):
            L("metricStanding.near", days)
        case let .below(percent, days):
            L("metricStanding.below", percent, days)
        }
    }
}

public extension MetricExplainer {
    /// 这个人自己的「常规范围」：近 `RecoveryBaseline.windowDays` 天稳健中位数 ±10%。
    ///
    /// 10% 就是 `MetricStanding.significantRelativeDelta`——趋势图上的带子
    /// 和文字裁决必须是同一个门槛：点落在带外，文字才说「高于/低于基线」。
    /// 攒不够 `RecoveryBaseline.minimumDays` 天不给，不拿两天的数据画区间。
    struct PersonalBand: Equatable, Sendable {
        public let range: ClosedRange<Double>
        public let baselineDays: Int
    }

    /// 恢复分不给：它是三项换算出来的分，档位色已经承担了「范围」的职责。
    static func personalBand(
        for topic: MetricTopic,
        history: [DailyHealthRecord]
    ) -> PersonalBand? {
        personalBand(baseline: baseline(for: topic, history: history))
    }

    /// 没进 `MetricTopic` 释义体系的指标（呼吸率、VO2max、夜间最低心率）
    /// 也画同一种带：调用方按自己的口径抽出「今天之前」的数值序列。
    static func personalBand(previousValues: [Double]) -> PersonalBand? {
        personalBand(
            baseline: RobustBaseline(
                values: Array(previousValues.suffix(RecoveryBaseline.windowDays))
            )
        )
    }

    private static func personalBand(baseline: RobustBaseline?) -> PersonalBand? {
        guard
            let baseline,
            baseline.sampleCount >= RecoveryBaseline.minimumDays,
            baseline.center > 0
        else { return nil }
        let halfWidth = baseline.center * MetricStanding.significantRelativeDelta
        return PersonalBand(
            range: (baseline.center - halfWidth)...(baseline.center + halfWidth),
            baselineDays: baseline.sampleCount
        )
    }

    /// 算出这个人今天这一项相对自己的位置。
    ///
    /// 恢复分和可比性不给：前者本身就是三项换算出来的分（说明卡里逐项都写了），
    /// 后者不是一个有高低的数。
    static func standing(
        for topic: MetricTopic,
        history: [DailyHealthRecord],
        calendar: Calendar = .autoupdatingCurrent
    ) -> MetricStanding? {
        guard let today = history.last else { return .noReading }

        let latest: Double?
        switch topic {
        case .hrv:
            latest = today.hrvMilliseconds.map(Double.init)
        case .restingHeartRate:
            latest = today.restingHeartRate.map(Double.init)
        case .sleep:
            latest = today.sleepMinutes.map(Double.init)
        case .steps:
            latest = today.steps.map(Double.init)
        case .activeEnergy:
            latest = today.activeEnergyKilocalories.map(Double.init)
        case .recovery, .comparability:
            return nil
        }
        let baseline = baseline(for: topic, history: history)

        guard let latest else { return .noReading }
        guard let baseline, baseline.sampleCount >= RecoveryBaseline.minimumDays else {
            let have = baseline?.sampleCount ?? 0
            return .needsMoreDays(max(RecoveryBaseline.minimumDays - have, 1))
        }
        guard baseline.center > 0 else { return .needsMoreDays(RecoveryBaseline.minimumDays) }

        let delta = latest - baseline.center
        let ratio = delta / baseline.center
        guard abs(ratio) > MetricStanding.significantRelativeDelta else {
            return .near(baselineDays: baseline.sampleCount)
        }
        let percent = Int((abs(ratio) * 100).rounded())
        return delta > 0
            ? .above(percent: percent, baselineDays: baseline.sampleCount)
            : .below(percent: percent, baselineDays: baseline.sampleCount)
    }

    /// `standing` 与 `personalBand` 共用的基线：今天之前至多 `RecoveryBaseline.windowDays` 天。
    /// HRV 只收和今天同口径同来源的历史——跨口径的带子和跨口径的
    /// 「低 12%」是同一个范畴错误。
    private static func baseline(
        for topic: MetricTopic,
        history: [DailyHealthRecord]
    ) -> RobustBaseline? {
        guard let today = history.last else { return nil }
        let previous = Array(history.dropLast().suffix(RecoveryBaseline.windowDays))

        switch topic {
        case .hrv:
            return RobustBaseline(
                values: DailyHealthRecord.comparableHRVValues(
                    in: previous,
                    matching: today.hrvMethod,
                    source: today.projectedHRVSource
                ).map(Double.init)
            )
        case .restingHeartRate:
            return RobustBaseline(values: previous.compactMap { $0.restingHeartRate.map(Double.init) })
        case .sleep:
            return RobustBaseline(values: previous.compactMap { $0.sleepMinutes.map(Double.init) })
        case .steps:
            return RobustBaseline(values: previous.compactMap { $0.steps.map(Double.init) })
        case .activeEnergy:
            return RobustBaseline(
                values: previous.compactMap { $0.activeEnergyKilocalories.map(Double.init) }
            )
        case .recovery, .comparability:
            return nil
        }
    }
}
