import CryptoKit
import Foundation

public struct GoogleHealthRefreshPolicy: Equatable, Sendable {
    public let successInterval: TimeInterval
    public let retryInterval: TimeInterval

    public init(
        successInterval: TimeInterval = 60 * 60,
        retryInterval: TimeInterval = 15 * 60
    ) {
        self.successInterval = successInterval
        self.retryInterval = retryInterval
    }

    public func shouldRefresh(
        lastSuccessfulAt: Date?,
        lastAttemptAt: Date?,
        now: Date
    ) -> Bool {
        if let lastAttemptAt,
           now.timeIntervalSince(lastAttemptAt) < retryInterval
        {
            return false
        }

        guard let lastSuccessfulAt else {
            return true
        }
        return now.timeIntervalSince(lastSuccessfulAt) >= successInterval
    }
}

public enum GoogleHealthDateDecoder {
    public static func decode(_ decoder: Decoder) throws -> Date {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        if let date = parse(value) {
            return date
        }
        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription:
                "Expected RFC 3339 date-time or Google Health civil date."
        )
    }

    /// Google's protobuf Timestamp encoding emits fractional seconds whenever
    /// nanos are non-zero, so every RFC 3339 consumer must accept both forms.
    public static func parse(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [
            .withInternetDateTime,
            .withFractionalSeconds,
        ]
        if let date = fractional.date(from: value) {
            return date
        }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let date = standard.date(from: value) {
            return date
        }

        if value.range(
            of: #"^\d{4}-\d{2}-\d{2}$"#,
            options: .regularExpression
        ) != nil {
            let civil = DateFormatter()
            civil.calendar = Calendar(identifier: .gregorian)
            civil.locale = Locale(identifier: "en_US_POSIX")
            civil.timeZone = TimeZone(secondsFromGMT: 0)
            civil.dateFormat = "yyyy-MM-dd"
            civil.isLenient = false
            if let date = civil.date(from: value) {
                return date
            }
        }

        return nil
    }
}

public struct HealthDataOriginSample: Equatable, Sendable {
    public let sourceName: String
    public let bundleIdentifier: String
    public let metricName: String
    public let observedAt: Date

    public init(
        sourceName: String,
        bundleIdentifier: String,
        metricName: String,
        observedAt: Date
    ) {
        self.sourceName = sourceName
        self.bundleIdentifier = bundleIdentifier
        self.metricName = metricName
        self.observedAt = observedAt
    }
}

public struct HealthDataOriginSnapshot: Equatable, Sendable {
    public let sourceNames: [String]
    public let fitbitSourceNames: [String]
    public let fitbitMetricNames: [String]
    public let latestFitbitSampleAt: Date?

    public var includesGoogleHealthSync: Bool {
        !fitbitSourceNames.isEmpty
    }

    public static func make(samples: [HealthDataOriginSample]) -> Self {
        let fitbitSamples = samples.filter(Self.isFitbitWriter)
        return Self(
            sourceNames: Array(Set(samples.map(\.sourceName))).sorted(),
            fitbitSourceNames: Array(Set(fitbitSamples.map(\.sourceName))).sorted(),
            fitbitMetricNames: Array(Set(fitbitSamples.map(\.metricName))).sorted(),
            latestFitbitSampleAt: fitbitSamples.map(\.observedAt).max()
        )
    }

    private static func isFitbitWriter(_ sample: HealthDataOriginSample) -> Bool {
        let name = sample.sourceName.lowercased()
        let bundleID = sample.bundleIdentifier.lowercased()
        return name.contains("fitbit") ||
            name.contains("google health") ||
            bundleID.contains("fitbit") ||
            (bundleID.contains("google") && bundleID.contains("health"))
    }
}

/// HRV 的统计口径。Apple HealthKit 读的是 SDNN，Android Health Connect 的
/// HRV 是 RMSSD——单位都是毫秒，但衡量的统计量不同，数值不可互比。
/// 来源没有给出可核实口径时保持 nil，不按来源名称去猜。
public enum HRVMeasurementMethod: String, Codable, Equatable, Sendable {
    case sdnn
    case rmssd
}

public struct LiveHealthSummary: Codable, Equatable, Sendable {
    public let sleepMinutes: Int?
    public let hrvMilliseconds: Int?
    public let hrvMethod: HRVMeasurementMethod?
    /// 这条 HRV 的真实观测时刻（样本时间或聚合窗口终点）。来源给不出就是
    /// nil——那时不造 `HRVObservation`，缺失如实缺失，不拿同步时间冒充。
    public let hrvObservedAt: Date?
    /// 这条 HRV 对应的原始信封 ID。只有信封真的落了盘才有值。
    public let hrvRawEnvelopeID: String?
    public let restingHeartRate: Int?
    public let steps: Int?
    /// 活动消耗（千卡，不含基础代谢）。估算值。
    public let activeEnergyKilocalories: Int?
    public let respiratoryRate: Double?
    /// ml/kg/min。身体年龄里权重最高的一项，但只有戴表跑步/快走的人才有，
    /// 所以它是可选的，缺了就按剩下的指标重新归一化。
    public let vo2Max: Double?

    public var hasData: Bool {
        sleepMinutes != nil || hrvMilliseconds != nil ||
            restingHeartRate != nil || steps != nil ||
            activeEnergyKilocalories != nil || respiratoryRate != nil || vo2Max != nil
    }

    public init(
        sleepMinutes: Int?,
        hrvMilliseconds: Int?,
        hrvMethod: HRVMeasurementMethod? = nil,
        hrvObservedAt: Date? = nil,
        hrvRawEnvelopeID: String? = nil,
        restingHeartRate: Int?,
        steps: Int?,
        activeEnergyKilocalories: Int? = nil,
        respiratoryRate: Double? = nil,
        vo2Max: Double? = nil
    ) {
        self.sleepMinutes = sleepMinutes
        self.hrvMilliseconds = hrvMilliseconds
        self.hrvMethod = hrvMilliseconds == nil ? nil : hrvMethod
        self.hrvObservedAt = hrvMilliseconds == nil ? nil : hrvObservedAt
        self.hrvRawEnvelopeID = hrvMilliseconds == nil ? nil : hrvRawEnvelopeID
        self.restingHeartRate = restingHeartRate
        self.steps = steps
        self.activeEnergyKilocalories = activeEnergyKilocalories
        self.respiratoryRate = respiratoryRate
        self.vo2Max = vo2Max
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sleepMinutes = try container.decodeIfPresent(Int.self, forKey: .sleepMinutes)
        hrvMilliseconds = try container.decodeIfPresent(Int.self, forKey: .hrvMilliseconds)
        hrvMethod = try container.decodeIfPresent(HRVMeasurementMethod.self, forKey: .hrvMethod)
        hrvObservedAt = try container.decodeIfPresent(Date.self, forKey: .hrvObservedAt)
        hrvRawEnvelopeID = try container.decodeIfPresent(
            String.self,
            forKey: .hrvRawEnvelopeID
        )
        restingHeartRate = try container.decodeIfPresent(Int.self, forKey: .restingHeartRate)
        steps = try container.decodeIfPresent(Int.self, forKey: .steps)
        activeEnergyKilocalories = try container.decodeIfPresent(Int.self, forKey: .activeEnergyKilocalories)
        respiratoryRate = try container.decodeIfPresent(Double.self, forKey: .respiratoryRate)
        vo2Max = try container.decodeIfPresent(Double.self, forKey: .vo2Max)
    }
}

/// 来源的稳定标识。**不是显示名。**
///
/// `HRVObservation.source` 参与三件事：合并键、基线隔离、换源判定。它一旦
/// 跟着界面语言变，切一次语言就等于换了一块表——基线重学、误报"来源已变化"。
/// 臂带那条曾经存的就是界面上那个名字（中文「蓝牙心率带」、
/// 英文「Bluetooth strap」），这个洞是静默的：只有臂带那一源受影响，
/// Apple/Google 因为是英文字面量反而没事。
///
/// 显示交给 `displayName(_:)`。未知 id 原样返回——旧存档里存的是显示名，
/// 它们仍然显示得出来，只是不再享有稳定语义。**不回填、不猜测。**
public enum HealthSourceID {
    public static let appleHealth = "apple-health"
    public static let googleFitbit = "google-fitbit"
    public static let band = "aster-band"

    public static func displayName(_ id: String) -> String {
        switch id {
        case appleHealth: "Apple Health"
        case googleFitbit: GoogleHealthSummary.directSourceName
        case band: L("health.source.band")
        default: id
        }
    }
}

/// 一条 HRV 观测：值 + 口径 + 来源 + 观测时刻，外加质量与原始信封引用。
///
/// 存在的理由是每日单值撑不起"这条 HRV 究竟来自谁"：同一天的
/// Fitbit RMSSD、Apple SDNN、臂带 RMSSD 在旧模型里只能活一条（合并按
/// 「新值 ?? 旧值」覆盖），"同日多源差异解释"在数据层就不成立。
///
/// `observedAt` 只接收来源给出的样本时间或聚合窗口终点，**不许拿同步时间
/// 冒充**——冒充的时间会让"这两个数能不能比"永远得到错误答案。
public struct HRVObservation: Codable, Equatable, Sendable {
    public let value: Int
    public let method: HRVMeasurementMethod
    public let source: String
    public let observedAt: Date
    /// 该观测覆盖了多少目标窗口。来源没给就是 nil，不填 1.0 充数。
    public let coverage: Double?
    /// 指向可重放的原始信封（T3）。Apple HealthKit 恒为 nil——它自己
    /// 就是带 provenance 的持久库，不必再抄一份。
    public let rawEnvelopeID: String?

    public init(
        value: Int,
        method: HRVMeasurementMethod,
        source: String,
        observedAt: Date,
        coverage: Double? = nil,
        rawEnvelopeID: String? = nil
    ) {
        self.value = value
        self.method = method
        self.source = source
        self.observedAt = observedAt
        self.coverage = coverage
        self.rawEnvelopeID = rawEnvelopeID
    }

    /// 合并键。同键视为同一次观测的重复同步（替换），不同键一律并存。
    var mergeKey: String { "\(source)|\(method.rawValue)|\(observedAt.timeIntervalSince1970)" }

    /// 稳定排序：同步顺序不该影响编码结果，否则 golden 与 iCloud 同步都会抖。
    static func sorted(_ observations: [HRVObservation]) -> [HRVObservation] {
        observations.sorted {
            if $0.observedAt != $1.observedAt { return $0.observedAt < $1.observedAt }
            if $0.method.rawValue != $1.method.rawValue {
                return $0.method.rawValue < $1.method.rawValue
            }
            return $0.source < $1.source
        }
    }

    /// 同键替换、异键保留，再稳定排序。
    static func merge(
        _ existing: [HRVObservation],
        with incoming: [HRVObservation]
    ) -> [HRVObservation] {
        var byKey = Dictionary(
            existing.map { ($0.mergeKey, $0) },
            uniquingKeysWith: { _, last in last }
        )
        for observation in incoming {
            byKey[observation.mergeKey] = observation
        }
        return sorted(Array(byKey.values))
    }
}

public struct DailyHealthRecord: Identifiable, Codable, Equatable, Sendable {
    public let date: Date
    public var sleepMinutes: Int?
    /// 睡眠阶段分钟数。只有来源真的返回了分期时才写入——没有分期的日子
    /// 保持 nil 而不是 0，否则趋势图会把「没测到」画成「一分钟深睡都没有」。
    ///
    /// 这三个字段是后加的，旧存档里没有对应的键；`Optional` 的合成
    /// 解码走 `decodeIfPresent`，所以老数据解出来是 nil，不会解码失败。
    public var coreSleepMinutes: Int?
    public var deepSleepMinutes: Int?
    public var remSleepMinutes: Int?
    /// 兼容投影，不是事实本身：有 `hrvObservations` 时它由观测派生
    /// （恰好一条才有值），旧档没有观测时它就是当年存下的那个单值。
    /// 新代码要判断来源请读 `hrvObservations`。
    public var hrvMilliseconds: Int?
    /// 这条 HRV 的统计口径。旧存档没有这个键，解出来是 nil——nil 表示
    /// 口径未知，跨日比较一律不用它，而不是猜一个。
    public var hrvMethod: HRVMeasurementMethod?
    /// 这一天所有来源的 HRV 观测。旧存档解出来是空数组——缺失如实缺失，
    /// 不从单值反推一条来源不明的观测。
    public var hrvObservations: [HRVObservation] = []
    public var restingHeartRate: Int?
    /// 夜间最低心率，详见 `NightlyLowHeartRate`。
    ///
    /// 同样是后加的字段，旧存档和 Google Health 那条路都没有它，
    /// 解出来是 nil，判定会自动少用这一路而不是报错。
    public var nightlyLowHeartRate: Int?
    public var steps: Int?
    /// 活动消耗（千卡，不含基础代谢）。估算值——设备按心率和动作推的，
    /// 不是实测，所以只用来看趋势，不进任何需要精确值的判定。
    public var activeEnergyKilocalories: Int?
    public var respiratoryRate: Double?
    public var vo2Max: Double?
    public var recoveryScore: Int?
    /// 算出上面那个分数的算法版本。旧存档没有这个键，解出来是 nil——
    /// nil 就是 v0，也就是"不知道是哪版算的"，一律当陈旧处理重放一次。
    ///
    /// HealthyPi 那次的教训：版本戳同时覆盖注册表长大和算法变更，
    /// 不用猜哪些行陈旧——问记录自己就行。
    public var recoveryAlgorithmVersion: Int?
    public var sources: [String]

    public var id: Date { date }

    /// 这一天是否拿到过睡眠分期。趋势图用它来区分「没有数据」和「数值为零」。
    public var hasSleepStages: Bool {
        coreSleepMinutes != nil || deepSleepMinutes != nil || remSleepMinutes != nil
    }

    public init(
        date: Date,
        sleepMinutes: Int? = nil,
        coreSleepMinutes: Int? = nil,
        deepSleepMinutes: Int? = nil,
        remSleepMinutes: Int? = nil,
        hrvMilliseconds: Int? = nil,
        hrvMethod: HRVMeasurementMethod? = nil,
        hrvObservations: [HRVObservation] = [],
        restingHeartRate: Int? = nil,
        nightlyLowHeartRate: Int? = nil,
        steps: Int? = nil,
        activeEnergyKilocalories: Int? = nil,
        respiratoryRate: Double? = nil,
        vo2Max: Double? = nil,
        recoveryScore: Int? = nil,
        recoveryAlgorithmVersion: Int? = nil,
        sources: [String] = []
    ) {
        self.date = date
        self.sleepMinutes = sleepMinutes
        self.coreSleepMinutes = coreSleepMinutes
        self.deepSleepMinutes = deepSleepMinutes
        self.remSleepMinutes = remSleepMinutes
        // 有观测就由观测说了算，兼容字段只是它的投影；没有观测才回到旧档那条路。
        let observations = HRVObservation.sorted(hrvObservations)
        if observations.isEmpty {
            self.hrvMilliseconds = hrvMilliseconds
            self.hrvMethod = hrvMilliseconds == nil ? nil : hrvMethod
        } else {
            let projection = Self.compatibilityProjection(of: observations)
            self.hrvMilliseconds = projection?.value
            self.hrvMethod = projection?.method
        }
        self.restingHeartRate = restingHeartRate
        self.nightlyLowHeartRate = nightlyLowHeartRate
        self.activeEnergyKilocalories = activeEnergyKilocalories
        self.steps = steps
        self.respiratoryRate = respiratoryRate
        self.vo2Max = vo2Max
        self.recoveryScore = recoveryScore
        self.recoveryAlgorithmVersion = recoveryScore == nil
            ? nil
            : recoveryAlgorithmVersion
        self.hrvObservations = observations
        self.sources = Array(Set(sources.filter { !$0.isEmpty })).sorted()
    }

    /// 手写解码只为一件事：`hrvObservations` 是后加的**非可选**字段，
    /// 合成解码不会退回属性默认值，旧存档会直接解码失败。其余字段与
    /// 合成版本逐字段一致。
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try c.decode(Date.self, forKey: .date)
        sleepMinutes = try c.decodeIfPresent(Int.self, forKey: .sleepMinutes)
        coreSleepMinutes = try c.decodeIfPresent(Int.self, forKey: .coreSleepMinutes)
        deepSleepMinutes = try c.decodeIfPresent(Int.self, forKey: .deepSleepMinutes)
        remSleepMinutes = try c.decodeIfPresent(Int.self, forKey: .remSleepMinutes)
        hrvMilliseconds = try c.decodeIfPresent(Int.self, forKey: .hrvMilliseconds)
        hrvMethod = try c.decodeIfPresent(HRVMeasurementMethod.self, forKey: .hrvMethod)
        hrvObservations = try c.decodeIfPresent(
            [HRVObservation].self,
            forKey: .hrvObservations
        ) ?? []
        restingHeartRate = try c.decodeIfPresent(Int.self, forKey: .restingHeartRate)
        nightlyLowHeartRate = try c.decodeIfPresent(Int.self, forKey: .nightlyLowHeartRate)
        steps = try c.decodeIfPresent(Int.self, forKey: .steps)
        activeEnergyKilocalories = try c.decodeIfPresent(Int.self, forKey: .activeEnergyKilocalories)
        respiratoryRate = try c.decodeIfPresent(Double.self, forKey: .respiratoryRate)
        vo2Max = try c.decodeIfPresent(Double.self, forKey: .vo2Max)
        recoveryScore = try c.decodeIfPresent(Int.self, forKey: .recoveryScore)
        recoveryAlgorithmVersion = try c.decodeIfPresent(
            Int.self,
            forKey: .recoveryAlgorithmVersion
        )
        sources = try c.decodeIfPresent([String].self, forKey: .sources) ?? []
    }

    /// 写入侧的来源名 → 稳定 id。认不出就返回 nil：宁可不造观测，
    /// 也不把一个会跟着语言变的字符串当成来源身份。
    static func stableSourceID(for writeSource: String) -> String? {
        switch writeSource {
        case "Apple Health": HealthSourceID.appleHealth
        case GoogleHealthSummary.directSourceName: HealthSourceID.googleFitbit
        default: nil
        }
    }

    /// 兼容投影那条观测的来源。旧档没有观测时为 nil——nil 表示"来源未知"，
    /// 取基线时因此退回只按口径，而不是把这一天判成不可比。
    public var projectedHRVSource: String? {
        Self.projectedObservation(of: hrvObservations)?.source
    }

    /// 这一天代表性的那条 HRV 观测。
    ///
    /// 原来多条时返回 nil：不替用户挑赢家，多源的出口是 `Comparability`
    /// 的分轨解释。代价是恢复分那边看到的是「今天没有 HRV」——数据明明有，
    /// 分数却按缺一项算，还写着「缺少：HRV」。
    ///
    /// 产品规则：多条就只留一条，优先手表那条。
    ///
    /// 挑选顺序固定且写在这里，不藏在调用方：Google/Fitbit 手表 → 臂带 →
    /// 其余（同级取最新）。**不是**合成、不是平均——被选中那条的口径跟着
    /// 一起投影出去，跨日基线仍由 `Comparability` 按口径分轨过滤，不会把
    /// SDNN 和 RMSSD 混进同一条基线。
    static let hrvSourcePriority = [
        HealthSourceID.googleFitbit,
        HealthSourceID.band,
        HealthSourceID.appleHealth,
    ]

    static func projectedObservation(
        of observations: [HRVObservation]
    ) -> HRVObservation? {
        guard observations.count > 1 else { return observations.first }
        let sorted = HRVObservation.sorted(observations)
        for source in hrvSourcePriority {
            // 认稳定 id，也认显示名：正常写入侧存的是稳定 id，但更早的
            // 存档里躺着「Google Health / Fitbit」这种人看的名字，
            // 认不出来就会退回「取最新一条」，等于这条裁决对老用户失效。
            let display = HealthSourceID.displayName(source)
            if let match = sorted.last(where: { $0.source == source || $0.source == display }) {
                return match
            }
        }
        // 都不在优先级表里：取最新一条，至少是「今天的」。
        return sorted.last
    }

    static func compatibilityProjection(
        of observations: [HRVObservation]
    ) -> (value: Int, method: HRVMeasurementMethod)? {
        guard let picked = projectedObservation(of: observations) else { return nil }
        return (picked.value, picked.method)
    }

    /// 跨日 HRV 比较的唯一入口：只放行与给定口径完全相同的记录。
    /// 口径未知（nil）时返回空数组——宁可没有基线，也不拿 SDNN 去和
    /// RMSSD 或口径不明的历史比。所有跨日 HRV 聚合都必须走这里。
    public static func comparableHRVValues(
        in records: some Sequence<DailyHealthRecord>,
        matching method: HRVMeasurementMethod?
    ) -> [Int] {
        records.compactMap { record in
            // 判定交给唯一的裁决口 `Comparability`，这里不再自己写 `==`。
            Comparability.verdict(record.hrvMethod, method).allowsSharedBaseline
                ? record.hrvMilliseconds
                : nil
        }
    }

    /// 来源级取值：走**观测**而不是兼容投影。
    ///
    /// 多源日的投影是 nil，从投影取基线等于把三源用户的每一天整天丢掉。
    /// 没有观测的旧档记录自动落回上面那个只按口径的重载。
    public static func comparableHRVValues(
        in records: some Sequence<DailyHealthRecord>,
        matching method: HRVMeasurementMethod?,
        source: String?
    ) -> [Int] {
        records.flatMap { record -> [Int] in
            guard !record.hrvObservations.isEmpty else {
                // 旧档：只有单值，按口径判
                return Comparability.verdict(record.hrvMethod, method).allowsSharedBaseline
                    ? [record.hrvMilliseconds].compactMap { $0 }
                    : []
            }
            return record.hrvObservations.compactMap { observation in
                Comparability.verdict(observation, matching: method, source: source)
                    .allowsSharedBaseline ? observation.value : nil
            }
        }
    }

    public static func recoveryScore(
        for summary: LiveHealthSummary,
        baseline: RecoveryBaseline = .empty
    ) -> Int? {
        recoveryAssessment(for: summary, baseline: baseline).score
    }

    /// 三项各自换算成 0–100 再取等权平均。
    ///
    /// 换算优先按本人基线（见 `RecoveryBaseline`）：站在自己的中位数上是 55 分，
    /// 也就是「一般」。攒够 3 天之前没有基线可比，退回固定人群区间，并在每项的
    /// 说明里写明用的是哪一种——同一个 62 分在两种口径下含义完全不同，
    /// 不标出来就是在骗人。
    public static func recoveryAssessment(
        for summary: LiveHealthSummary,
        baseline: RecoveryBaseline = .empty
    ) -> RecoveryAssessment {
        var contributions: [RecoveryContribution] = []
        if let sleepMinutes = summary.sleepMinutes, sleepMinutes > 0 {
            if let personal = RecoveryBaseline.score(
                Double(sleepMinutes),
                against: baseline.sleepMinutes,
                higherIsBetter: true,
                // 睡得比平时多不是恢复得更好，多半是在补觉。
                upsideCapInRobustZ: RecoveryBaseline.sleepUpsideCapInRobustZ
            ) {
                contributions.append(
                    RecoveryContribution(
                        kind: .sleep,
                        title: L("metricKind.sleep.title"),
                        observedValue: Self.sleepLabel(minutes: sleepMinutes),
                        score: personal,
                        explanation: L("recovery.basis.personal", baseline.dayCount),
                        usesPersonalBaseline: true,
                        baselineDayCount: baseline.dayCount
                    )
                )
            } else {
                // 7–9 h is the common adult reference band and scores full marks.
                // Sleeping short is penalised; sleeping long is not treated as an
                // equivalent deficit, since extra sleep is not a recovery problem
                // the way a shortfall is.
                let score: Double
                let note: String
                if sleepMinutes < 420 {
                    score = max(0, 100 - Double(420 - sleepMinutes) / 3)
                    note = L("recovery.factor.sleep.short")
                } else if sleepMinutes > 540 {
                    score = max(70, 100 - Double(sleepMinutes - 540) / 12)
                    note = L("recovery.factor.sleep.long")
                } else {
                    score = 100
                    note = L("recovery.factor.sleep.normal")
                }
                contributions.append(
                    RecoveryContribution(
                        kind: .sleep,
                        title: L("metricKind.sleep.title"),
                        observedValue: Self.sleepLabel(minutes: sleepMinutes),
                        score: Int(score.rounded()),
                        explanation: note + L("recovery.basis.population.suffix")
                    )
                )
            }
        }
        // 口径未知的 HRV 只能当单次读数展示，不参与恢复判定：固定人群
        // 区间（20–80 ms 映射）是按 SDNN 定的，拿一个不知道是不是 RMSSD
        // 的数去套，结果不是保守，是错。
        if let hrvMilliseconds = summary.hrvMilliseconds,
           let hrvMethod = summary.hrvMethod {
            // 对数尺度：基线存的是 ln(ms)，当日读数由 `hrvScore` 送进同一个空间。
            let personal = RecoveryBaseline.hrvScore(
                Double(hrvMilliseconds),
                against: baseline.hrv
            )
            // 20–80 ms is an SDNN-only fallback. RMSSD becomes scoreable once
            // it has its own same-method baseline; until then it stays a plain
            // reading instead of borrowing a different metric's range.
            if personal != nil || hrvMethod == .sdnn {
                contributions.append(
                    RecoveryContribution(
                        kind: .hrv,
                        title: "HRV",
                        observedValue: L("metric.observed.hrv", "\(hrvMilliseconds)"),
                        score: personal ?? Int(
                            min(
                                max(Double(hrvMilliseconds - 20) / 60 * 100, 0),
                                100
                            ).rounded()
                        ),
                        explanation: personal != nil
                            ? L("recovery.basis.personal", baseline.dayCount)
                                + L("recovery.factor.hrv.caveat")
                            : L("recovery.basis.population.hrv")
                                + L("recovery.factor.hrv.caveat"),
                        usesPersonalBaseline: personal != nil,
                        baselineDayCount: personal != nil ? baseline.dayCount : 0
                    )
                )
            }
        }
        if let restingHeartRate = summary.restingHeartRate {
            // 静息心率反向：比自己平时低才是恢复得好。
            let personal = RecoveryBaseline.score(
                Double(restingHeartRate),
                against: baseline.restingHeartRate,
                higherIsBetter: false
            )
            contributions.append(
                RecoveryContribution(
                    kind: .restingHeartRate,
                    title: L("metricKind.restingHeartRate.title"),
                    observedValue: L("metric.observed.restingHeartRate", "\(restingHeartRate)"),
                    score: personal ?? Int(
                        min(
                            max(Double(90 - restingHeartRate) / 50 * 100, 0),
                            100
                        ).rounded()
                    ),
                    explanation: personal != nil
                        ? L("recovery.basis.personal", baseline.dayCount)
                            + L("recovery.factor.restingHeartRate.caveat")
                        : L("recovery.basis.population.restingHeartRate")
                            + L("recovery.factor.restingHeartRate.caveat"),
                    usesPersonalBaseline: personal != nil,
                    baselineDayCount: personal != nil ? baseline.dayCount : 0
                )
            )
        }

        let evidenceKinds = Set(contributions.map(\.kind))
        let expected: [(MetricKind, String)] = [
            (.sleep, L("metricKind.sleep.title")),
            (.hrv, "HRV"),
            (.restingHeartRate, L("metricKind.restingHeartRate.title")),
        ]

        // 加权而不是等权平均。等权的问题不是「不够准」——没有金标准可言——
        // 而是它在**声称**睡了多久和 HRV 对恢复一样重要，这一点连方向都
        // 跟文献不合。权重见 `RecoveryWeight`。
        //
        // 缺项时按剩余权重重新归一化：只有睡眠和静息心率的那天，两者
        // 按 0.20:0.30 的比例分掉整个 100 分，而不是让总分凭空少一块。
        let weightSum = contributions.reduce(0.0) { $0 + RecoveryWeight.of($1.kind) }
        let score = contributions.count >= 2 && weightSum > 0
            ? Int(
                (
                    contributions.reduce(0.0) {
                        $0 + Double($1.score) * RecoveryWeight.of($1.kind)
                    } / weightSum
                ).rounded()
            )
            : nil

        let weighted = contributions.map { contribution in
            contribution.weighted(
                normalizedWeight: weightSum > 0
                    ? RecoveryWeight.of(contribution.kind) / weightSum
                    : 0
            )
        }

        return RecoveryAssessment(
            score: score,
            contributions: weighted,
            expectedEvidenceCount: expected.count,
            missingEvidenceTitles: expected.compactMap {
                evidenceKinds.contains($0.0) ? nil : $0.1
            },
            flags: flags(
                contributions: weighted,
                summary: summary,
                baseline: baseline
            )
        )
    }

    /// 这一天的分数背后有什么值得说出来的。
    ///
    /// 分成两类：数据质量的旗压置信度（凭据不足算出来的分不该自称高置信），
    /// 生理状态的旗只进解释（身体确实有话说，但分已经算过了，不该再罚一次）。
    /// 见 `RecoveryFlag.affectsConfidence`。
    private static func flags(
        contributions: [RecoveryContribution],
        summary: LiveHealthSummary,
        baseline: RecoveryBaseline
    ) -> [RecoveryFlag] {
        var flags: [RecoveryFlag] = []

        if contributions.contains(where: { !$0.usesPersonalBaseline }) {
            flags.append(.populationFallback)
        }
        if contributions.contains(where: \.usesPersonalBaseline),
           baseline.dayCount < RecoveryBaseline.trustedBaselineDays {
            flags.append(.shortBaseline)
        }
        // HRV 有读数却没进评估：口径不明，或口径已知但既没有同口径基线、
        // 又不是能套人群区间的 SDNN。这一条必须说出来——用户看得见今天的
        // HRV 数字，却不知道它没参与打分。
        if summary.hrvMilliseconds != nil,
           !contributions.contains(where: { $0.kind == .hrv }) {
            flags.append(summary.hrvMethod == nil ? .hrvMethodUnknown : .hrvNotComparable)
        }
        if let restingHeartRate = summary.restingHeartRate,
           let center = baseline.restingHeartRate?.center,
           Double(restingHeartRate) - center >= RecoveryBaseline.restingHeartRateElevatedBPM {
            flags.append(.restingHeartRateElevated)
        }
        // 多日趋势：只看 HRV 连着几天低不低，和上面算分数那段完全不相干。
        if let hrvMilliseconds = summary.hrvMilliseconds,
           let hrvBaseline = baseline.hrv,
           RecoveryBaseline.isHRVDeclining(
               today: Double(hrvMilliseconds),
               recent: baseline.recentHRVBaselineValues,
               against: hrvBaseline
           ) {
            flags.append(.hrvDecliningMultiDay)
        }
        return flags
    }

    private static func sleepLabel(minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        return remainder == 0
            ? L("unit.duration.hoursOnly", hours)
            : L("unit.duration.hoursMinutes", hours, remainder)
    }
}

public enum RecoveryConfidence: String, Codable, Equatable, Sendable {
    case unavailable
    case medium
    case high
}

/// 一次恢复评估里值得说出来的情况。
///
/// 存在的理由是：分数是个数字，数字自己不会说「这是拿人群区间凑的」或者
/// 「你的静息心率今天比平时高 6 下」。没有这一层，界面只能在「显示一个
/// 看起来很确定的分」和「什么都不显示」之间二选一。
///
/// 写盘用 rawValue，展示时再翻译——与 `RecoveryLevel.titleKey` 同一条纪律。
public enum RecoveryFlag: String, Codable, Equatable, Sendable, CaseIterable {
    /// 至少有一项没有个人基线，退回了固定人群区间。
    case populationFallback = "population_fallback"
    /// 有个人基线，但天数还不够让人信它。
    case shortBaseline = "short_baseline"
    /// 今天有 HRV 读数，但口径未知，没参与打分。
    case hrvMethodUnknown = "hrv_method_unknown"
    /// 今天的 HRV 口径已知，但既没有同口径基线、也不是可套人群区间的 SDNN。
    case hrvNotComparable = "hrv_not_comparable"
    /// 静息心率比个人基线高出 `restingHeartRateElevatedBPM` 或更多。
    case restingHeartRateElevated = "resting_heart_rate_elevated"
    /// HRV 连着两天明显低于基线。
    ///
    /// 只提示，不改分。恢复分回答「今天怎么样」，把多日趋势摊进今天的分数
    /// 会让「今天」这个词失去意义——一晚喝酒后 HRV 掉了，分数当天就该掉，
    /// 而不是等第二天才反映一半。
    case hrvDecliningMultiDay = "hrv_declining_multi_day"

    /// 这面旗说的是「凭据不够」还是「身体状态」。
    ///
    /// 只有前者压置信度。静息心率升高是一条真实的生理信号，分数已经算进去了；
    /// 再拿它压置信度等于因为身体不好而说「我不确定你身体不好」。
    public var affectsConfidence: Bool {
        switch self {
        case .populationFallback, .shortBaseline, .hrvMethodUnknown, .hrvNotComparable:
            true
        case .restingHeartRateElevated, .hrvDecliningMultiDay:
            false
        }
    }

    public var titleKey: String { "recovery.flag.\(rawValue).title" }
    public var title: String { L(titleKey) }
}

public struct RecoveryContribution: Codable, Equatable, Sendable {
    public let kind: MetricKind
    public let title: String
    public let observedValue: String
    public let score: Int
    public let explanation: String
    /// 这一项是按本人基线算的，还是退回了固定人群区间。界面要能标出来：
    /// 两种口径下同样的分数含义完全不同。
    public let usesPersonalBaseline: Bool
    public let baselineDayCount: Int
    /// 这一项在**这一天**总分里占的权重，已按当天实际有几项重新归一化过。
    ///
    /// 存归一化后的值而不是 `RecoveryWeight` 里的原始值：读的人关心的是
    /// 「今天这一项占了多少」，而缺 HRV 的那天睡眠占的是 0.4 不是 0.2。
    public let weight: Double

    /// 这一项给总分贡献了多少分。三项的 `contribution` 相加就是总分。
    ///
    /// Mini-Pi 的文案数字应该从这里取——它是算出来的，不是模型找出来的。
    public var contribution: Double {
        Double(score) * weight
    }

    /// 这一项自己的档位，用来在详情页每行右边显示「一般 / 良好」。
    public var level: RecoveryLevel {
        RecoveryLevel(score: score)
    }

    public init(
        kind: MetricKind,
        title: String,
        observedValue: String,
        score: Int,
        explanation: String,
        usesPersonalBaseline: Bool = false,
        baselineDayCount: Int = 0,
        weight: Double = 0
    ) {
        self.kind = kind
        self.title = title
        self.observedValue = observedValue
        self.score = min(max(score, 0), 100)
        self.explanation = explanation
        self.usesPersonalBaseline = usesPersonalBaseline
        self.baselineDayCount = max(0, baselineDayCount)
        self.weight = min(max(weight, 0), 1)
    }

    /// 补上归一化权重。构造这一项时还不知道当天总共有几项，
    /// 权重只能等三项都收齐了再回填。
    func weighted(normalizedWeight: Double) -> RecoveryContribution {
        RecoveryContribution(
            kind: kind,
            title: title,
            observedValue: observedValue,
            score: score,
            explanation: explanation,
            usesPersonalBaseline: usesPersonalBaseline,
            baselineDayCount: baselineDayCount,
            weight: normalizedWeight
        )
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(MetricKind.self, forKey: .kind)
        title = try container.decode(String.self, forKey: .title)
        observedValue = try container.decode(String.self, forKey: .observedValue)
        score = min(max(try container.decode(Int.self, forKey: .score), 0), 100)
        explanation = try container.decode(String.self, forKey: .explanation)
        // 这两个字段是后加的；旧存档里没有，解出来当作「老口径」。
        usesPersonalBaseline = try container.decodeIfPresent(
            Bool.self,
            forKey: .usesPersonalBaseline
        ) ?? false
        baselineDayCount = try container.decodeIfPresent(
            Int.self,
            forKey: .baselineDayCount
        ) ?? 0
        // v3 之前的存档是等权平均算的，没有权重字段。解成 0 而不是补一个
        // 猜的权重：`contribution` 于是是 0，读的人看得出这条来自旧口径，
        // 而不是拿到一个像模像样却对不上总分的数。
        weight = try container.decodeIfPresent(Double.self, forKey: .weight) ?? 0
    }
}

public struct RecoveryAssessment: Codable, Equatable, Sendable {
    public let score: Int?
    public let contributions: [RecoveryContribution]
    public let expectedEvidenceCount: Int
    public let missingEvidenceTitles: [String]
    /// 这一天值得说出来的情况，见 `RecoveryFlag`。
    public let flags: [RecoveryFlag]

    public var availableEvidenceCount: Int {
        contributions.count
    }

    public var completeness: Double {
        guard expectedEvidenceCount > 0 else { return 0 }
        return Double(availableEvidenceCount) / Double(expectedEvidenceCount)
    }

    /// 三项齐 = 高，缺项 = 中；**任何一面数据质量旗都把高压回中**。
    ///
    /// 三项都在但其中两项是拿人群区间凑的，凭据数量上是「齐」，凭据质量上
    /// 不是。旧口径只数个数，于是那种日子照样自称高置信。
    public var confidence: RecoveryConfidence {
        guard score != nil else { return .unavailable }
        guard availableEvidenceCount == expectedEvidenceCount else { return .medium }
        return flags.contains(where: \.affectsConfidence) ? .medium : .high
    }

    /// 总分的档位。截图那一页顶上的「55 一般」就是这两个值。
    public var level: RecoveryLevel? {
        score.map(RecoveryLevel.init(score:))
    }

    /// 三项是否都按本人基线算的。只要还有一项在用人群区间，界面就该说明
    /// 这个分数还没完全个人化，而不是让用户以为它已经懂他了。
    public var usesPersonalBaseline: Bool {
        !contributions.isEmpty && contributions.allSatisfy(\.usesPersonalBaseline)
    }

    public init(
        score: Int?,
        contributions: [RecoveryContribution],
        expectedEvidenceCount: Int,
        missingEvidenceTitles: [String],
        flags: [RecoveryFlag] = []
    ) {
        self.score = score.map { min(max($0, 0), 100) }
        self.contributions = contributions
        self.expectedEvidenceCount = max(0, expectedEvidenceCount)
        self.missingEvidenceTitles = missingEvidenceTitles
        self.flags = flags
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        score = try container.decodeIfPresent(Int.self, forKey: .score)
            .map { min(max($0, 0), 100) }
        contributions = try container.decode(
            [RecoveryContribution].self,
            forKey: .contributions
        )
        expectedEvidenceCount = max(
            0,
            try container.decode(Int.self, forKey: .expectedEvidenceCount)
        )
        missingEvidenceTitles = try container.decode(
            [String].self,
            forKey: .missingEvidenceTitles
        )
        // v3 之前的存档没有这个字段。空数组意味着「没记过」，不是「没问题」；
        // 那些记录的 `confidence` 因此仍按旧口径读，不会被凭空降级。
        flags = try container.decodeIfPresent([RecoveryFlag].self, forKey: .flags) ?? []
    }
}

public enum GoogleHealthMetricStatus: String, Codable, Equatable, Sendable {
    case available
    case empty
    case error
    case permissionRequired = "permission_required"
}

public struct GoogleHealthMetricError: Codable, Equatable, Sendable {
    public let code: String
    public let message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

public enum GoogleHealthAPIErrorParser {
    public static func parse(
        _ data: Data,
        statusCode: Int
    ) -> GoogleHealthMetricError? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any]
        else {
            return nil
        }
        let nested = object["error"] as? [String: Any]
        let details = nested?["details"] as? [[String: Any]]
        let reason = details?.compactMap { $0["reason"] as? String }.first
        let status = nested?["status"] as? String
        let code = reason ?? status ?? "HTTP_\(statusCode)"
        let message = nested?["message"] as? String
            ?? object["error_description"] as? String
            ?? object["error"] as? String
            ?? L("health.google.requestFailed", "\(statusCode)")
        return GoogleHealthMetricError(code: code, message: message)
    }
}

/// Fitbit / Google Health 枚举值 → 文案 key。
///
/// 归一化在同步那一刻把枚举翻成当时语言写进 `displayValue`；换语言后这份
/// 文案不会自己变（英文界面冒出「久坐」就是这么来的）。展示侧拿它反查：
/// 存下来的文案若是任一语言里某个 key 的译文，就按当前语言重译。
let healthEnumLabelKeys: [String: String] = [
    "SEDENTARY": "health.enum.sedentary",
    "LIGHTLY_ACTIVE": "health.enum.lightlyActive",
    "MODERATELY_ACTIVE": "health.enum.moderatelyActive",
    "VERY_ACTIVE": "health.enum.veryActive",
    "LIGHT": "health.enum.light",
    "MODERATE": "health.enum.moderate",
    "VIGOROUS": "health.enum.vigorous",
    "PEAK": "health.enum.peak",
    "NORMAL_SINUS_RHYTHM": "health.enum.normalSinusRhythm",
    "ATRIAL_FIBRILLATION": "health.enum.atrialFibrillation",
    "INCONCLUSIVE": "health.enum.inconclusive",
    "UNREADABLE": "health.enum.unreadable",
    "NOT_ANALYZED": "health.enum.notAnalyzed",
]

/// 存下来的枚举文案 → 当前语言译文；认不出（不是枚举译文）返回 `nil`。
func relocalizedHealthEnumLabel(_ stored: String) -> String? {
    for key in healthEnumLabelKeys.values {
        for language in AppLanguage.allCases
        where L(key, language: language) == stored {
            return L(key)
        }
    }
    return nil
}

public struct GoogleHealthMetricSummary: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let category: String
    public let status: GoogleHealthMetricStatus
    public let displayValue: String?
    public let numericValue: Double?
    public let unit: String?
    public let period: String
    public let source: String?
    public let observedAt: Date?
    public let detail: String?
    public let error: GoogleHealthMetricError?

    public init(
        id: String,
        title: String,
        category: String,
        status: GoogleHealthMetricStatus,
        displayValue: String?,
        numericValue: Double?,
        unit: String?,
        period: String,
        source: String?,
        observedAt: Date?,
        detail: String?,
        error: GoogleHealthMetricError?
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.status = status
        self.displayValue = displayValue
        self.numericValue = numericValue
        self.unit = unit
        self.period = period
        self.source = source
        self.observedAt = observedAt
        self.detail = detail
        self.error = error
    }

    /// 分组身份，而不是分组的显示名。
    ///
    /// `category` 这个字段是要写进本机状态文件的，所以它必须存一个跟语言无关
    /// 的值；显示名每次按当前语言现算。存中文的话，用户换成英文之后历史读数
    /// 的分组标题仍然是中文，而且分组逻辑本身也会失配。
    public var categoryKind: GoogleHealthCategory {
        GoogleHealthCategory(stored: category)
    }

    public var categoryTitle: String {
        categoryKind.title
    }

    public var periodKind: GoogleHealthPeriod {
        GoogleHealthPeriod(stored: period)
    }

    public var periodTitle: String {
        periodKind.title
    }

    /// 读数本身，按当前语言重新格式化。
    ///
    /// `displayValue` 是同步那一刻拼好的字符串（"8,000 步"），跟着写进了状态
    /// 文件。只要还认得出数值和单位，就现拼一份；认不出来（枚举标签、运动名
    /// 称这类本来就不是「数字+单位」的读数）才退回存下来的那份。
    public var formattedValue: String? {
        guard let numericValue else {
            // 枚举标签（「久坐」这类）在同步时按当时语言写死；能认出来就
            // 按当前语言重译，认不出（运动名称等真实数据）原样返回。
            return displayValue.map { relocalizedHealthEnumLabel($0) ?? $0 }
        }
        // 睡眠存的是分钟数，但没人想读「408 分钟」。
        if id == "sleep", numericValue > 0 {
            return GoogleHealthUnit.durationText(minutes: Int(numericValue.rounded()))
        }
        guard let unit, let kind = GoogleHealthUnit(stored: unit) else {
            return displayValue
        }
        return kind(numericValue)
    }

    /// 指标名。目录里有这个 id 就用目录的译名，没有才退回存下来的那份。
    ///
    /// 退回的那份是旧版本写进状态文件的中文——换语言后它不会自己变，但至少
    /// 比空着强。
    public var displayTitle: String {
        if let catalogTitle = GoogleHealthDirectCatalog.dataType(id: id)?.title {
            return catalogTitle
        }
        return title.range(of: "[一-龥]", options: .regularExpression) == nil
            ? title
            : L("health.metric.legacy", id)
    }

    public var isAvailable: Bool {
        status == .available &&
            !(displayValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    /// True when the reading carries an actual value, not just the
    /// "已读取真实记录" placeholder for types we can read but not summarize.
    public var hasConcreteValue: Bool {
        if numericValue != nil { return true }
        guard let displayValue else { return false }
        return displayValue != L("health.value.read")
    }

    public var statusExplanation: String {
        switch status {
        case .available:
            return detail ?? L("health.status.available")
        case .empty:
            return detail ?? L("health.status.empty")
        case .error:
            return error?.message ?? detail ?? L("health.status.error")
        case .permissionRequired:
            return detail ?? L("health.status.permissionRequired")
        }
    }

    public var recoveryActionTitle: String? {
        switch status {
        case .available:
            return nil
        case .empty:
            return L("health.recovery.checkSync")
        case .error:
            return L("health.recovery.retry")
        case .permissionRequired:
            return L("health.recovery.reauthorize")
        }
    }
}

/// 指标分组的稳定身份。
///
/// `rawValue` 会被写进本机状态文件，所以它是个不随语言变的 id；分组的显示名
/// 走 `title`，每次按当前语言查表。
public enum GoogleHealthCategory: String, Codable, CaseIterable, Hashable, Sendable {
    case vitals
    case activity
    case sleep
    case nutrition
    case sensitive
    case other

    public var title: String {
        L("health.category.\(rawValue)")
    }

    /// 首页分组的排列顺序。生理指标排在最前，因为它是唯一有通用参考范围、
    /// 能说「正常/需要留意」的一组。
    public static let displayOrder: [GoogleHealthCategory] = [
        .vitals, .activity, .sleep, .nutrition, .sensitive, .other,
    ]

    /// 旧版本把中文分组名直接存进了状态文件。这里认回来——不认的话，升级之后
    /// 所有历史读数会整批掉进 `.other`，首页分组一夜之间全乱。
    public init(stored value: String) {
        if let known = GoogleHealthCategory(rawValue: value) {
            self = known
            return
        }
        self = switch value {
        case "健康指标": .vitals
        case "活动与体能": .activity
        case "睡眠": .sleep
        case "营养": .nutrition
        case "敏感健康数据": .sensitive
        default: .other
        }
    }
}

/// 读数的单位。
///
/// 和分组、时间范围同理：存 id，显示时才翻译。过去 `unit` 里直接存的是「步」
/// 「千卡」这类中文，而 `displayValue` 是在同步那一刻拼好的完整字符串——两者
/// 都跟着写进了状态文件，换语言不会重译。
public enum GoogleHealthUnit: String, Codable, CaseIterable, Hashable, Sendable {
    case steps
    case kilocalories
    case minutes
    case meters
    case kilometers
    case centimeters
    case kilograms
    case percent
    case beatsPerMinute = "bpm"
    case breathsPerMinute = "breaths-per-minute"
    case milliseconds = "ms"
    case vo2 = "ml-per-kg-min"
    case milligramsPerDeciliter = "mg-per-dl"
    case strokes
    case floors
    case zones

    /// 「数字 + 单位」的完整格式串。
    ///
    /// 连间隔一起交给译文，而不是在代码里拼一个空格：中文的 `98%` 不加空格、
    /// `8,000 步` 加空格，英文又是另一套，这条规则本身就是本地化的一部分。
    var numberFormat: String {
        L("unit.\(rawValue).format")
    }

    func callAsFunction(_ value: Double) -> String {
        let locale = LocalizationStore.shared.locale
        // `numericValue` 存进来时就已经按各自的精度四舍五入过了，所以这里给一个
        // 范围让 formatter 自己收尾：5.23 保留两位，8000 不长出「.0」。写死位数
        // 的话，要么把 5.23 削成 5.2，要么把 97 撑成 97.0。
        let number = value.formatted(
            .number.precision(.fractionLength(0...3)).locale(locale)
        )
        return String(format: numberFormat, locale: locale, number)
    }

    /// 认旧状态文件里存的中文单位。
    public init?(stored value: String) {
        if let known = GoogleHealthUnit(rawValue: value) {
            self = known
            return
        }
        switch value {
        case "步": self = .steps
        case "千卡": self = .kilocalories
        case "分钟": self = .minutes
        case "米": self = .meters
        case "公里": self = .kilometers
        case "厘米": self = .centimeters
        case "千克": self = .kilograms
        case "%": self = .percent
        case "次/分": self = .breathsPerMinute
        case "ml/kg/min": self = .vo2
        case "mg/dL": self = .milligramsPerDeciliter
        case "次划水": self = .strokes
        case "层": self = .floors
        case "档": self = .zones
        default: return nil
        }
    }

    /// 时长读成「6时48分」，不是「408 分钟」。
    static func durationText(minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        guard hours > 0 else { return L("unit.duration.minutesOnly", remainder) }
        return L("unit.duration.hoursMinutes", hours, remainder)
    }
}

/// 读数覆盖的时间范围。和分组同理：存 id，显示时才翻译。
public enum GoogleHealthPeriod: String, Codable, CaseIterable, Hashable, Sendable {
    case latestNight = "latest-night"
    case latestRecord = "latest-record"
    case today

    public var title: String {
        L("health.period.\(rawValue)")
    }

    public init(stored value: String) {
        if let known = GoogleHealthPeriod(rawValue: value) {
            self = known
            return
        }
        self = switch value {
        case "最近一晚": .latestNight
        case "今天": .today
        default: .latestRecord
        }
    }
}

public struct GoogleHealthCoverage: Codable, Equatable, Sendable {
    public let catalogTotal: Int
    public let modelMapped: Int
    public let authorizedTypes: Int
    public let availableTypes: Int
    public let emptyTypes: Int
    public let failedTypes: Int
    public let permissionRequiredTypes: Int

    public init(
        catalogTotal: Int,
        modelMapped: Int,
        authorizedTypes: Int,
        availableTypes: Int,
        emptyTypes: Int,
        failedTypes: Int,
        permissionRequiredTypes: Int
    ) {
        self.catalogTotal = catalogTotal
        self.modelMapped = modelMapped
        self.authorizedTypes = authorizedTypes
        self.availableTypes = availableTypes
        self.emptyTypes = emptyTypes
        self.failedTypes = failedTypes
        self.permissionRequiredTypes = permissionRequiredTypes
    }

    public static let empty = GoogleHealthCoverage(
        catalogTotal: 0,
        modelMapped: 0,
        authorizedTypes: 0,
        availableTypes: 0,
        emptyTypes: 0,
        failedTypes: 0,
        permissionRequiredTypes: 0
    )
}

public enum SleepNapOrigin: String, Codable, Equatable, Sendable {
    case device
    case manual
}

public struct SleepNapSession: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let startedAt: Date
    public let endedAt: Date
    public let durationMinutes: Int
    public let source: String
    public let origin: SleepNapOrigin

    public init(
        id: String,
        startedAt: Date,
        endedAt: Date,
        durationMinutes: Int,
        source: String,
        origin: SleepNapOrigin
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationMinutes = durationMinutes
        self.source = source
        self.origin = origin
    }
}

public struct SedentaryPeriod: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let startedAt: Date
    public let endedAt: Date
    public let durationMinutes: Int
    public let source: String

    public init(
        id: String,
        startedAt: Date,
        endedAt: Date,
        durationMinutes: Int,
        source: String
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationMinutes = durationMinutes
        self.source = source
    }
}

public struct SedentaryDaySummary: Equatable, Sendable {
    public let periods: [SedentaryPeriod]

    public init(periods: [SedentaryPeriod]) {
        self.periods = periods
            .filter { $0.durationMinutes > 0 && $0.endedAt > $0.startedAt }
            .sorted { $0.startedAt < $1.startedAt }
    }

    public var totalMinutes: Int {
        periods.reduce(0) { $0 + $1.durationMinutes }
    }

    public var longestPeriod: SedentaryPeriod? {
        periods.max {
            if $0.durationMinutes == $1.durationMinutes {
                return $0.startedAt < $1.startedAt
            }
            return $0.durationMinutes < $1.durationMinutes
        }
    }

    public var latestPeriod: SedentaryPeriod? {
        periods.max { $0.endedAt < $1.endedAt }
    }
}

public struct GoogleHealthSummary: Codable, Equatable, Sendable {
    /// 这条路的来源名。三处用到它（构造摘要、两处解析回退），
    /// 也是原始信封路径里那一段的输入——改文案不该让历史信封变孤儿。
    public static let directSourceName = "Google Health / Fitbit"

    public let sleepMinutes: Int?
    public let sleepEndedAt: Date?
    public let hrvMilliseconds: Int?
    /// HRV 的统计口径。从真实 API 响应解析时是 `.rmssd`——Google Health API
    /// 在 `dailyHeartRateVariability` 的字段定义里写明了用的是 RMSSD。
    /// 手工构造（测试、旧存档）默认 nil，仍按未知处理。
    public let hrvMethod: HRVMeasurementMethod?
    /// HRV metric 自带的观测时刻。用它而不是 `updatedAt`——后者是"我什么
    /// 时候拉的"，前者才是"身体什么时候是这样的"。
    public let hrvObservedAt: Date?
    /// HRV probe 响应原文的信封 ID。只有原文真的落了盘才有值。
    public let hrvRawEnvelopeID: String?
    public let restingHeartRate: Int?
    public let steps: Int?
    public let source: String
    public let deviceNames: [String]
    public let naps: [SleepNapSession]
    public let sedentaryPeriods: [SedentaryPeriod]
    /// 当天的心率采样序列，按时间升序。空数组表示这次没取到点，
    /// 不表示今天没有心率——两者的区别由 `metrics` 里那条的 status 说明。
    public let heartRateSeries: [HeartRateSample]
    public let metrics: [GoogleHealthMetricSummary]
    public let coverage: GoogleHealthCoverage
    public let updatedAt: Date

    /// 当天心率的最低与最高值。取自整条序列，所以它和曲线必然一致。
    public var heartRateRange: (lowest: Int, highest: Int)? {
        heartRateSeries.beatsPerMinuteRange
    }

    /// Device names safe to put on screen. Google may return an API resource
    /// path (`users/<numeric id>/pairedDevices/<id>`), which would
    /// both read as gibberish and expose the account id, so every UI path must
    /// read this rather than `deviceNames`.
    public var displayableDeviceNames: [String] {
        deviceNames.filter { !$0.isEmpty && !$0.contains("/") }
    }

    public init(
        sleepMinutes: Int?,
        hrvMilliseconds: Int?,
        hrvMethod: HRVMeasurementMethod? = nil,
        hrvObservedAt: Date? = nil,
        hrvRawEnvelopeID: String? = nil,
        restingHeartRate: Int?,
        steps: Int?,
        source: String,
        deviceNames: [String],
        naps: [SleepNapSession] = [],
        sedentaryPeriods: [SedentaryPeriod] = [],
        heartRateSeries: [HeartRateSample] = [],
        sleepEndedAt: Date? = nil,
        metrics: [GoogleHealthMetricSummary] = [],
        coverage: GoogleHealthCoverage = .empty,
        updatedAt: Date
    ) {
        self.sleepMinutes = sleepMinutes
        self.sleepEndedAt = sleepEndedAt
        self.hrvMilliseconds = hrvMilliseconds
        self.hrvMethod = hrvMilliseconds == nil ? nil : hrvMethod
        self.hrvObservedAt = hrvMilliseconds == nil ? nil : hrvObservedAt
        self.hrvRawEnvelopeID = hrvMilliseconds == nil ? nil : hrvRawEnvelopeID
        self.restingHeartRate = restingHeartRate
        self.steps = steps
        self.source = source
        self.deviceNames = deviceNames
        self.naps = naps
        self.sedentaryPeriods = sedentaryPeriods.sorted { $0.startedAt < $1.startedAt }
        self.heartRateSeries = heartRateSeries.sorted { $0.observedAt < $1.observedAt }
        self.metrics = metrics
        self.coverage = coverage
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case sleepMinutes
        case sleepEndedAt
        case hrvMilliseconds
        case hrvMethod
        case hrvObservedAt
        case hrvRawEnvelopeID
        case restingHeartRate
        case steps
        case source
        case deviceNames
        case naps
        case sedentaryPeriods
        case heartRateSeries
        case metrics
        case coverage
        case updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sleepMinutes = try container.decodeIfPresent(Int.self, forKey: .sleepMinutes)
        sleepEndedAt = try container.decodeIfPresent(Date.self, forKey: .sleepEndedAt)
        hrvMilliseconds = try container.decodeIfPresent(
            Int.self,
            forKey: .hrvMilliseconds
        )
        hrvMethod = try container.decodeIfPresent(
            HRVMeasurementMethod.self,
            forKey: .hrvMethod
        )
        hrvObservedAt = try container.decodeIfPresent(Date.self, forKey: .hrvObservedAt)
        hrvRawEnvelopeID = try container.decodeIfPresent(
            String.self,
            forKey: .hrvRawEnvelopeID
        )
        restingHeartRate = try container.decodeIfPresent(
            Int.self,
            forKey: .restingHeartRate
        )
        steps = try container.decodeIfPresent(Int.self, forKey: .steps)
        source = try container.decode(String.self, forKey: .source)
        deviceNames = try container.decodeIfPresent(
            [String].self,
            forKey: .deviceNames
        ) ?? []
        naps = try container.decodeIfPresent(
            [SleepNapSession].self,
            forKey: .naps
        ) ?? []
        sedentaryPeriods = try container.decodeIfPresent(
            [SedentaryPeriod].self,
            forKey: .sedentaryPeriods
        )?.sorted { $0.startedAt < $1.startedAt } ?? []
        heartRateSeries = try container.decodeIfPresent(
            [HeartRateSample].self,
            forKey: .heartRateSeries
        )?.sorted { $0.observedAt < $1.observedAt } ?? []
        metrics = try container.decodeIfPresent(
            [GoogleHealthMetricSummary].self,
            forKey: .metrics
        ) ?? []
        coverage = try container.decodeIfPresent(
            GoogleHealthCoverage.self,
            forKey: .coverage
        ) ?? .empty
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    public var activeEnergyKilocalories: Int? {
        metrics
            .first(where: { $0.id == "active-energy-burned" })?
            .numericValue
            .map { Int($0.rounded()) }
    }

    public var vo2Max: Double? {
        ["daily-vo2-max", "vo2-max", "run-vo2-max"]
            .lazy
            .compactMap { id in metrics.first(where: { $0.id == id })?.numericValue }
            .first
    }

    public var respiratoryRate: Double? {
        metrics
            .first(where: { $0.id == "daily-respiratory-rate" })?
            .numericValue
    }

    public var allRequestedMetricsFailed: Bool {
        let requested = metrics.filter { $0.status != .permissionRequired }
        return !requested.isEmpty && requested.allSatisfy { $0.status == .error }
    }

    public var allRequestedMetricFailuresAreNetwork: Bool {
        allRequestedMetricsFailed && metrics
            .filter { $0.status == .error }
            .allSatisfy { $0.error?.code == "network_error" }
    }

    public var liveHealthSummary: LiveHealthSummary {
        LiveHealthSummary(
            sleepMinutes: sleepMinutes,
            hrvMilliseconds: hrvMilliseconds,
            hrvMethod: hrvMethod,
            restingHeartRate: restingHeartRate,
            steps: steps,
            activeEnergyKilocalories: activeEnergyKilocalories,
            respiratoryRate: respiratoryRate,
            vo2Max: vo2Max
        )
    }
}

public struct GoogleHealthDirectConfiguration: Equatable, Sendable {
    public static let defaultScopes = [
        "https://www.googleapis.com/auth/googlehealth.activity_and_fitness.readonly",
        "https://www.googleapis.com/auth/googlehealth.health_metrics_and_measurements.readonly",
        "https://www.googleapis.com/auth/googlehealth.sleep.readonly",
    ]

    public let clientID: String
    public let callbackScheme: String
    public let scopes: [String]

    public var redirectURI: String {
        "\(callbackScheme):/oauth2redirect"
    }

    public init?(
        clientID: String,
        callbackScheme: String,
        scopes: [String] = Self.defaultScopes
    ) {
        let normalizedClientID = clientID.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let normalizedScheme = callbackScheme
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let clientIDSuffix = ".apps.googleusercontent.com"
        let clientIDPrefix = normalizedClientID.dropLast(clientIDSuffix.count)
        let expectedScheme = "com.googleusercontent.apps.\(clientIDPrefix)"
            .lowercased()
        guard
            !normalizedClientID.isEmpty,
            normalizedClientID.hasSuffix(clientIDSuffix),
            !clientIDPrefix.isEmpty,
            normalizedScheme == expectedScheme,
            normalizedScheme.range(
                of: #"^[a-z][a-z0-9+.-]*$"#,
                options: .regularExpression
            ) != nil,
            !scopes.isEmpty,
            scopes.allSatisfy({
                $0.hasPrefix("https://www.googleapis.com/auth/googlehealth.")
            })
        else {
            return nil
        }

        self.clientID = normalizedClientID
        self.callbackScheme = normalizedScheme
        self.scopes = Array(Set(scopes)).sorted()
    }

    public func authorizationURL(
        state: String,
        codeChallenge: String
    ) -> URL? {
        guard
            !state.isEmpty,
            codeChallenge.range(
                of: #"^[A-Za-z0-9_-]{43,128}$"#,
                options: .regularExpression
            ) != nil
        else {
            return nil
        }
        var components = URLComponents(
            string: "https://accounts.google.com/o/oauth2/v2/auth"
        )
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        return components?.url
    }

    public func tokenExchangeRequest(
        code: String,
        codeVerifier: String
    ) -> URLRequest {
        formRequest(
            url: URL(string: "https://oauth2.googleapis.com/token")!,
            values: [
                "client_id": clientID,
                "code": code,
                "code_verifier": codeVerifier,
                "grant_type": "authorization_code",
                "redirect_uri": redirectURI,
            ]
        )
    }

    public func refreshTokenRequest(refreshToken: String) -> URLRequest {
        formRequest(
            url: URL(string: "https://oauth2.googleapis.com/token")!,
            values: [
                "client_id": clientID,
                "refresh_token": refreshToken,
                "grant_type": "refresh_token",
            ]
        )
    }

    public func healthDataPointsRequest(
        dataType: String,
        accessToken: String,
        queryItems: [URLQueryItem] = []
    ) -> URLRequest? {
        guard
            dataType.range(
                of: #"^[a-z0-9-]+$"#,
                options: .regularExpression
            ) != nil
        else {
            return nil
        }
        var components = URLComponents(
            string: "https://health.googleapis.com/v4/users/me/dataTypes/\(dataType)/dataPoints"
        )
        components?.queryItems = queryItems.isEmpty ? nil : queryItems
        guard let url = components?.url else {
            return nil
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(
            "Bearer \(accessToken)",
            forHTTPHeaderField: "Authorization"
        )
        return request
    }

    public func dailyRollupRequest(
        dataType: String,
        accessToken: String,
        range: GoogleHealthCivilRange
    ) -> URLRequest? {
        guard
            dataType.range(
                of: #"^[a-z0-9-]+$"#,
                options: .regularExpression
            ) != nil,
            let url = URL(
                string: "https://health.googleapis.com/v4/users/me/dataTypes/\(dataType)/dataPoints:dailyRollUp"
            )
        else {
            return nil
        }
        let body: [String: Any] = [
            "range": range.jsonObject,
            "windowSizeDays": 1,
            "pageSize": 1,
            "dataSourceFamily": "users/me/dataSourceFamilies/all-sources",
        ]
        guard JSONSerialization.isValidJSONObject(body) else {
            return nil
        }
        var request = authorizedRequest(
            url: url,
            accessToken: accessToken,
            method: "POST"
        )
        request.setValue(
            "application/json",
            forHTTPHeaderField: "Content-Type"
        )
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    public func settingsRequest(accessToken: String) -> URLRequest {
        authorizedRequest(
            url: URL(string: "https://health.googleapis.com/v4/users/me/settings")!,
            accessToken: accessToken
        )
    }

    public func pairedDevicesRequest(accessToken: String) -> URLRequest {
        authorizedRequest(
            url: URL(
                string: "https://health.googleapis.com/v4/users/me/pairedDevices?pageSize=20"
            )!,
            accessToken: accessToken
        )
    }

    public func revokeRequest(token: String) -> URLRequest {
        formRequest(
            url: URL(string: "https://oauth2.googleapis.com/revoke")!,
            values: ["token": token]
        )
    }

    private func authorizedRequest(
        url: URL,
        accessToken: String,
        method: String = "GET"
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(
            "Bearer \(accessToken)",
            forHTTPHeaderField: "Authorization"
        )
        return request
    }

    private func formRequest(
        url: URL,
        values: [String: String]
    ) -> URLRequest {
        var components = URLComponents()
        components.queryItems = values.keys.sorted().map {
            URLQueryItem(name: $0, value: values[$0])
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(
            "application/x-www-form-urlencoded",
            forHTTPHeaderField: "Content-Type"
        )
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)
        return request
    }
}

public struct GoogleHealthCivilDate: Codable, Equatable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Google reads civil dates as proleptic Gregorian, so a device set to the
    /// Buddhist or Japanese calendar must not send its own era year.
    public init(_ date: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(
            year: parts.year ?? 1970,
            month: parts.month ?? 1,
            day: parts.day ?? 1
        )
    }

    public var dateOnly: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }
}

public struct GoogleHealthCivilRange: Equatable, Sendable {
    public let start: GoogleHealthCivilDate
    public let end: GoogleHealthCivilDate

    public init(start: GoogleHealthCivilDate, end: GoogleHealthCivilDate) {
        self.start = start
        self.end = end
    }

    /// The civil day containing `now`, half-open so `start <= day < end`.
    public static func currentDay(
        now: Date = Date(),
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> GoogleHealthCivilRange {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let startOfDay = calendar.startOfDay(for: now)
        let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay)
            ?? startOfDay.addingTimeInterval(24 * 60 * 60)
        return GoogleHealthCivilRange(
            start: GoogleHealthCivilDate(startOfDay, timeZone: timeZone),
            end: GoogleHealthCivilDate(nextDay, timeZone: timeZone)
        )
    }

    fileprivate var jsonObject: [String: Any] {
        [
            "start": Self.endpoint(start),
            "end": Self.endpoint(end),
        ]
    }

    private static func endpoint(_ date: GoogleHealthCivilDate) -> [String: Any] {
        [
            "date": [
                "year": date.year,
                "month": date.month,
                "day": date.day,
            ],
            "time": [
                "hours": 0,
                "minutes": 0,
                "seconds": 0,
                "nanos": 0,
            ],
        ]
    }
}

public struct GoogleHealthDirectDataType: Equatable, Sendable {
    public let id: String
    public let category: GoogleHealthCategory
    public let scope: String
    public let supportsList: Bool
    public let supportsDailyRollup: Bool

    /// 指标名按 id 查表。目录是个 `static let` 常量，把译名存成属性的话，它会
    /// 在进程启动那一刻按当时的语言定死，之后切语言不再变。
    public var title: String {
        L("metric.\(id).title")
    }

    public init(
        id: String,
        category: GoogleHealthCategory,
        scope: String,
        supportsList: Bool = true,
        supportsDailyRollup: Bool = false
    ) {
        self.id = id
        self.category = category
        self.scope = scope
        self.supportsList = supportsList
        self.supportsDailyRollup = supportsDailyRollup
    }

    public func isAuthorized(by scopes: Set<String>) -> Bool {
        scopes.contains(scope)
    }
}

public enum GoogleHealthDirectCatalog {
    private static let activity = GoogleHealthDirectConfiguration.defaultScopes[0]
    private static let vitals = GoogleHealthDirectConfiguration.defaultScopes[1]
    private static let sleep = GoogleHealthDirectConfiguration.defaultScopes[2]
    private static let nutrition =
        "https://www.googleapis.com/auth/googlehealth.nutrition.readonly"
    private static let ecg =
        "https://www.googleapis.com/auth/googlehealth.ecg.readonly"
    private static let irn =
        "https://www.googleapis.com/auth/googlehealth.irn.readonly"

    public static let dataTypes: [GoogleHealthDirectDataType] = [
        item("active-energy-burned", .activity, activity, rollup: true),
        item("active-minutes", .activity, activity, rollup: true),
        item("active-zone-minutes", .activity, activity, rollup: true),
        item("activity-level", .activity, activity),
        item("altitude", .activity, activity, rollup: true),
        item("calories-in-heart-rate-zone", .activity, activity, list: false, rollup: true),
        item("daily-vo2-max", .activity, activity),
        item("distance", .activity, activity, rollup: true),
        item("exercise", .activity, activity),
        item("floors", .activity, activity, list: false, rollup: true),
        item("run-vo2-max", .activity, activity, rollup: true),
        // 久坐时段要的是每一段的起止，日汇总给不出来；心率同理，曲线要
        // 一整天的点，metric 那个数也是「最近一次心率」而不是日均。这两个
        // 即使 API 支持 rollup，app 侧也必须走逐条列表。
        item("sedentary-period", .activity, activity),
        item("steps", .activity, activity, rollup: true),
        item("swim-lengths-data", .activity, activity, rollup: true),
        item("time-in-heart-rate-zone", .activity, activity, rollup: true),
        item("total-calories", .activity, activity, list: false, rollup: true),
        item("vo2-max", .activity, activity),
        item("blood-glucose", .vitals, vitals, rollup: true),
        item("body-fat", .vitals, vitals, rollup: true),
        item("daily-heart-rate-variability", .vitals, vitals),
        item("daily-heart-rate-zones", .vitals, vitals),
        item("daily-oxygen-saturation", .vitals, vitals),
        item("daily-respiratory-rate", .vitals, vitals),
        item("daily-resting-heart-rate", .vitals, vitals),
        item("heart-rate", .vitals, vitals),
        item("heart-rate-variability", .vitals, vitals),
        item("height", .vitals, vitals),
        item("oxygen-saturation", .vitals, vitals),
        item("respiratory-rate-sleep-summary", .vitals, vitals),
        item("weight", .vitals, vitals, rollup: true),
        item("sleep", .sleep, sleep),
        item("food", .nutrition, nutrition),
        item("food-measurement-unit", .nutrition, nutrition),
        item("hydration-log", .nutrition, nutrition, rollup: true),
        item("nutrition-log", .nutrition, nutrition, rollup: true),
        item("electrocardiogram", .sensitive, ecg),
        item("irregular-rhythm-notification", .sensitive, irn),
    ]

    public static func dataType(id: String) -> GoogleHealthDirectDataType? {
        dataTypes.first(where: { $0.id == id })
    }

    private static func item(
        _ id: String,
        _ category: GoogleHealthCategory,
        _ scope: String,
        list: Bool = true,
        rollup: Bool = false
    ) -> GoogleHealthDirectDataType {
        GoogleHealthDirectDataType(
            id: id,
            category: category,
            scope: scope,
            supportsList: list,
            supportsDailyRollup: rollup
        )
    }
}

public struct GoogleHealthOAuthTokenResponse: Decodable, Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiresIn: TimeInterval
    public let scope: String
    public let tokenType: String

    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case scope
        case tokenType = "token_type"
    }
}

public struct GoogleHealthOAuthTokenSet: Codable, Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String?
    public let scope: String
    public let expiresAt: Date

    public init(
        response: GoogleHealthOAuthTokenResponse,
        previous: GoogleHealthOAuthTokenSet?,
        now: Date = Date()
    ) {
        accessToken = response.accessToken
        refreshToken = response.refreshToken ?? previous?.refreshToken
        scope = response.scope.isEmpty ? previous?.scope ?? "" : response.scope
        expiresAt = now.addingTimeInterval(response.expiresIn)
    }

    public var grantedScopes: Set<String> {
        Set(scope.split(whereSeparator: \.isWhitespace).map(String.init))
    }

    public func needsRefresh(
        now: Date = Date(),
        leeway: TimeInterval = 60
    ) -> Bool {
        expiresAt <= now.addingTimeInterval(leeway)
    }
}

public struct GoogleHealthDirectProbe: Sendable {
    public enum Outcome: Sendable {
        case response(Data)
        case failure(GoogleHealthMetricError)
        case permissionRequired
    }

    public let id: String
    public let outcome: Outcome

    public init(id: String, data: Data) {
        self.id = id
        outcome = .response(data)
    }

    public init(id: String, error: GoogleHealthMetricError) {
        self.id = id
        outcome = .failure(error)
    }

    public static func permissionRequired(id: String) -> Self {
        Self(id: id, outcome: .permissionRequired)
    }

    public static func httpFailure(
        id: String,
        statusCode: Int,
        data: Data
    ) -> Self {
        let parsed = GoogleHealthAPIErrorParser.parse(
            data,
            statusCode: statusCode
        ) ?? GoogleHealthMetricError(
            code: "HTTP_\(statusCode)",
            message: L("health.google.requestFailed", "\(statusCode)")
        )
        let error = GoogleHealthMetricError(
            code: parsed.code,
            message: "Google Health [\(parsed.code)]：\(parsed.message)"
        )
        return Self(id: id, error: error)
    }

    private init(id: String, outcome: Outcome) {
        self.id = id
        self.outcome = outcome
    }
}

public enum GoogleHealthDirectSummaryBuilder {
    public static func build(
        probes: [GoogleHealthDirectProbe],
        pairedDevicesData: Data?,
        now: Date = Date(),
        /// probe id → 原始信封 ID。只放真的落了盘的那些，没落盘就没有 ID：
        /// 指向不存在的信封比没有指针更糟，它看起来像"可以重算"。
        rawEnvelopeIDs: [String: String] = [:]
    ) -> GoogleHealthSummary {
        let metrics = probes.map { metric(from: $0, now: now) }
        let values = Dictionary(uniqueKeysWithValues: metrics.map { ($0.id, $0) })
        let sleepProbe = probes.first(where: { $0.id == "sleep" })
        let sleepSelection = sleepProbe.flatMap {
            sleepSamples(from: $0, now: now)
        }
        let sedentaryPeriods = probes
            .first(where: { $0.id == "sedentary-period" })
            .map(sedentaryPeriods(from:)) ?? []
        let heartRates = probes
            .first(where: { $0.id == "heart-rate" })
            .map { heartRateSeries(from: $0, now: now) } ?? []

        return GoogleHealthSummary(
            sleepMinutes: sleepSelection?.main.minutes,
            hrvMilliseconds: values["daily-heart-rate-variability"]?
                .numericValue.map { Int($0.rounded()) },
            // 口径来自 Google Health API 对该字段的定义原文：
            // average_heart_rate_variability_milliseconds 是
            // "calculated using the root mean square of successive
            // differences (RMSSD) in times between heartbeats"。
            // 这是 provider 明说的，不是按平台惯例猜的。
            hrvMethod: .rmssd,
            hrvObservedAt: values["daily-heart-rate-variability"]?.observedAt,
            hrvRawEnvelopeID: rawEnvelopeIDs["daily-heart-rate-variability"],
            restingHeartRate: values["daily-resting-heart-rate"]?
                .numericValue.map { Int($0.rounded()) },
            steps: values["steps"]?.numericValue.map { Int($0.rounded()) },
            source: GoogleHealthSummary.directSourceName,
            deviceNames: deviceNames(from: pairedDevicesData),
            naps: sleepSelection?.naps ?? [],
            sedentaryPeriods: sedentaryPeriods,
            heartRateSeries: heartRates,
            sleepEndedAt: sleepSelection?.main.endedAt,
            metrics: metrics,
            coverage: coverage(for: metrics),
            updatedAt: now
        )
    }

    private struct SleepValue {
        let id: String
        let minutes: Int
        let startedAt: Date
        let endedAt: Date
        let source: String
        let isNap: Bool
    }

    private static func metric(
        from probe: GoogleHealthDirectProbe,
        now: Date
    ) -> GoogleHealthMetricSummary {
        let identity = metricIdentity(for: probe.id)
        switch probe.outcome {
        case .permissionRequired:
            return GoogleHealthMetricSummary(
                id: probe.id,
                title: identity.title,
                category: identity.category,
                status: .permissionRequired,
                displayValue: nil,
                numericValue: nil,
                unit: nil,
                period: (probe.id == "sleep" ? GoogleHealthPeriod.latestNight : .latestRecord).rawValue,
                source: nil,
                observedAt: nil,
                detail: nil,
                error: nil
            )
        case let .failure(error):
            return GoogleHealthMetricSummary(
                id: probe.id,
                title: identity.title,
                category: identity.category,
                status: .error,
                displayValue: nil,
                numericValue: nil,
                unit: nil,
                period: (probe.id == "sleep" ? GoogleHealthPeriod.latestNight : .latestRecord).rawValue,
                source: nil,
                observedAt: nil,
                detail: nil,
                error: error
            )
        case let .response(data):
            let root = jsonObject(from: data)
            let points = responsePoints(root)
            let sample: [String: Any]?
            if probe.id == "sleep" {
                sample = points.first(where: { sample in
                    completedSleepValue(sample, now: now)?.isNap == false
                })
            } else {
                sample = points.first
            }
            guard let sample else {
                return GoogleHealthMetricSummary(
                    id: probe.id,
                    title: identity.title,
                    category: identity.category,
                    status: .empty,
                    displayValue: nil,
                    numericValue: nil,
                    unit: nil,
                    period: (probe.id == "sleep" ? GoogleHealthPeriod.latestNight : .latestRecord).rawValue,
                    source: nil,
                    observedAt: nil,
                    detail: nil,
                    error: nil
                )
            }
            let normalized = normalizedValue(id: probe.id, sample: sample)
            return GoogleHealthMetricSummary(
                id: probe.id,
                title: identity.title,
                category: identity.category,
                status: .available,
                displayValue: normalized.display,
                numericValue: normalized.number,
                unit: normalized.unit,
                period: (probe.id == "sleep" ? GoogleHealthPeriod.latestNight : .latestRecord).rawValue,
                source: recordSource(sample),
                observedAt: observedAt(id: probe.id, sample: sample),
                detail: normalized.detail,
                error: nil
            )
        }
    }

    private static func sleepSamples(
        from probe: GoogleHealthDirectProbe,
        now: Date
    ) -> (main: SleepValue, naps: [SleepNapSession])? {
        guard case let .response(data) = probe.outcome else {
            return nil
        }
        let values = completedSleepValues(
            responsePoints(jsonObject(from: data)),
            now: now
        )
        guard let main = values.first(where: { !$0.isNap }) else {
            return nil
        }
        return (
            main,
            values.filter(\.isNap).map {
                SleepNapSession(
                    id: $0.id,
                    startedAt: $0.startedAt,
                    endedAt: $0.endedAt,
                    durationMinutes: $0.minutes,
                    source: $0.source,
                    origin: .device
                )
            }
        )
    }

    private static func completedSleepValues(
        _ points: [[String: Any]],
        now: Date
    ) -> [SleepValue] {
        points.compactMap { completedSleepValue($0, now: now) }
        .sorted { $0.endedAt > $1.endedAt }
    }

    private static func completedSleepValue(
        _ sample: [String: Any],
        now: Date
    ) -> SleepValue? {
        guard
            let sleep = sample["sleep"] as? [String: Any],
            let summary = sleep["summary"] as? [String: Any],
            let interval = sleep["interval"] as? [String: Any],
            let minutes = number(summary["minutesAsleep"]).map({ Int($0.rounded()) }),
            minutes > 0,
            let endedAt = date(interval["endTime"]),
            endedAt <= now
        else {
            return nil
        }
        let metadata = sleep["metadata"] as? [String: Any]
        if metadata?["processed"] as? Bool == false { return nil }
        let startedAt = date(interval["startTime"])
            ?? endedAt.addingTimeInterval(TimeInterval(-minutes * 60))
        let source = recordSource(sample) ?? GoogleHealthSummary.directSourceName
        let id = string(sample["name"])
            ?? "sleep:\(source):\(startedAt.timeIntervalSince1970):\(endedAt.timeIntervalSince1970)"
        return SleepValue(
            id: id,
            minutes: minutes,
            startedAt: startedAt,
            endedAt: endedAt,
            source: source,
            isNap: metadata?["nap"] as? Bool == true
        )
    }

    private static func sedentaryPeriods(
        from probe: GoogleHealthDirectProbe
    ) -> [SedentaryPeriod] {
        guard case let .response(data) = probe.outcome else {
            return []
        }
        return responsePoints(jsonObject(from: data)).compactMap { sample in
            guard
                let value = sample["sedentaryPeriod"] as? [String: Any],
                let interval = value["interval"] as? [String: Any],
                let startedAt = date(interval["startTime"]),
                let endedAt = date(interval["endTime"]),
                endedAt > startedAt
            else {
                return nil
            }
            let minutes = Int(
                (endedAt.timeIntervalSince(startedAt) / 60).rounded()
            )
            guard minutes > 0 else { return nil }
            let source = recordSource(sample) ?? GoogleHealthSummary.directSourceName
            let id = string(sample["name"])
                ?? "sedentary:\(source):\(startedAt.timeIntervalSince1970):\(endedAt.timeIntervalSince1970)"
            return SedentaryPeriod(
                id: id,
                startedAt: startedAt,
                endedAt: endedAt,
                durationMinutes: minutes,
                source: source
            )
        }
        .sorted { $0.startedAt < $1.startedAt }
    }

    /// 心率序列。跟 `sedentaryPeriods(from:)` 是同一个套路——从同一份 probe
    /// 里额外抽一条序列出来。`metric(from:)` 只留 `points.first` 那一个数，
    /// 而曲线要的是全部点，所以这里重新走一遍 dataPoints。
    private static func heartRateSeries(
        from probe: GoogleHealthDirectProbe,
        now: Date
    ) -> [HeartRateSample] {
        guard case let .response(data) = probe.outcome else { return [] }
        let calendar = Calendar.current
        let samples = responsePoints(jsonObject(from: data))
            .compactMap { sample -> HeartRateSample? in
                guard let payload = sample["heartRate"] as? [String: Any] else {
                    return nil
                }
                // 我们请求的是 list（逐条记录），Google 的 heart-rate dataPoint
                // 是瞬时值，所以正常情况下走的永远是 beatsPerMinute。
                // 那个 Avg 兜底万一命中，就是把一个时间段的均值当成一次观测
                // 塞进序列——曲线和「最低—最高」会一起向中间收缩，而且不会有
                // 任何地方报错。真要防住得让样本自带"均值还是瞬时"的口径位。
                let reading = number(payload["beatsPerMinute"])
                    ?? number(payload["beatsPerMinuteAvg"])
                guard
                    let reading,
                    reading > 0,
                    let time = recordTime(payload: payload),
                    time <= now,
                    calendar.isDate(time, inSameDayAs: now)
                else {
                    return nil
                }
                return HeartRateSample(
                    beatsPerMinute: reading,
                    observedAt: time
                )
            }
        // 同一时刻可能被多个来源各报一次。不去重的话曲线会在那一点上
        // 自己叠自己，min/max 也会把重复值当成两次观测。
        var seen = Set<Date>()
        return samples
            .filter { seen.insert($0.observedAt).inserted }
            .sorted { $0.observedAt < $1.observedAt }
    }

    /// 一条记录的采样时刻。字段位置照抄 src/health-metrics.js 里那条已经
    /// 在跑的 fallback 链，但只取到具体时刻的那几级——`date` 和 `civilTime`
    /// 只精确到天，放进曲线的横轴等于把一整天的点全堆在零点。
    private static func recordTime(payload: [String: Any]) -> Date? {
        if let sampleTime = payload["sampleTime"] as? [String: Any],
           let time = date(sampleTime["time"])
        {
            return time
        }
        if let interval = payload["interval"] as? [String: Any] {
            return date(interval["endTime"]) ?? date(interval["startTime"])
        }
        return nil
    }

    /// Mirrors the payload roots and per-type extraction in
    /// src/health-metrics.js so both readers show the same numbers.
    private static let dataRoots: [String: String] = [
        "active-energy-burned": "activeEnergyBurned",
        "active-minutes": "activeMinutes",
        "active-zone-minutes": "activeZoneMinutes",
        "activity-level": "activityLevel",
        "altitude": "altitude",
        "calories-in-heart-rate-zone": "caloriesInHeartRateZone",
        "daily-vo2-max": "dailyVo2Max",
        "distance": "distance",
        "exercise": "exercise",
        "floors": "floors",
        "run-vo2-max": "runVo2Max",
        "sedentary-period": "sedentaryPeriod",
        "steps": "steps",
        "swim-lengths-data": "swimLengthsData",
        "time-in-heart-rate-zone": "timeInHeartRateZone",
        "total-calories": "totalCalories",
        "vo2-max": "vo2Max",
        "blood-glucose": "bloodGlucose",
        "body-fat": "bodyFat",
        "daily-heart-rate-variability": "dailyHeartRateVariability",
        "daily-heart-rate-zones": "dailyHeartRateZones",
        "daily-oxygen-saturation": "dailyOxygenSaturation",
        "daily-respiratory-rate": "dailyRespiratoryRate",
        "daily-resting-heart-rate": "dailyRestingHeartRate",
        "heart-rate": "heartRate",
        "heart-rate-variability": "heartRateVariability",
        "height": "height",
        "oxygen-saturation": "oxygenSaturation",
        "respiratory-rate-sleep-summary": "respiratoryRateSleepSummary",
        "weight": "weight",
        "sleep": "sleep",
    ]

    private static func normalizedValue(
        id: String,
        sample: [String: Any]
    ) -> (display: String, number: Double?, unit: String?, detail: String?) {
        let payload = dataRoots[id]
            .flatMap { sample[$0] as? [String: Any] } ?? [:]
        func num(_ keys: String...) -> Double? {
            for key in keys {
                if let value = number(payload[key]) { return value }
            }
            return nil
        }

        switch id {
        case "steps":
            return formatted(num("countSum", "count"), unit: .steps, digits: 0)
        case "active-energy-burned", "total-calories":
            return formatted(num("kcal", "kcalSum"), unit: .kilocalories, digits: 0)
        case "active-minutes":
            let items = (payload["activeMinutesByActivityLevel"]
                ?? payload["activeMinutesRollupByActivityLevel"])
                as? [[String: Any]]
            let total = sumNumbers(items, keys: ["activeMinutes", "activeMinutesSum"])
            return formatted(total, unit: .minutes, digits: 0)
        case "active-zone-minutes":
            let total = num("activeZoneMinutes") ?? sumOf(
                num("sumInCardioHeartZone"),
                num("sumInFatBurnHeartZone"),
                num("sumInPeakHeartZone")
            )
            return formatted(total, unit: .minutes, digits: 0)
        case "activity-level":
            let rollups = payload["activityLevelRollupsByActivityLevelType"]
                as? [[String: Any]]
            let label = enumLabel(
                string(payload["activityLevelType"])
                    ?? string(rollups?.first?["activityLevelType"])
            )
            guard let label else { return unreadValue }
            return (label, nil, nil, L("health.metric.recentActivity"))
        case "altitude":
            return formatted(
                num("gainMillimeters", "gainMillimetersSum").map { $0 / 1_000 },
                unit: .meters,
                digits: 1
            )
        case "calories-in-heart-rate-zone":
            let items = payload["caloriesInHeartRateZones"] as? [[String: Any]]
            let total = sumNumbers(
                items,
                keys: ["kcal", "kcalSum", "caloriesKcal", "caloriesKcalSum"]
            )
            return formatted(total, unit: .kilocalories, digits: 1)
        case "daily-vo2-max", "vo2-max":
            var result = formatted(num("vo2Max"), unit: .vo2, digits: 1)
            result.detail = enumLabel(
                string(payload["cardioFitnessLevel"])
                    ?? string(payload["measurementMethod"])
            )
            return result
        case "run-vo2-max":
            return formatted(
                num("runVo2Max", "rateAvg"),
                unit: .vo2,
                digits: 1
            )
        case "distance":
            return formatted(
                num("millimeters", "millimetersSum").map { $0 / 1_000_000 },
                unit: .kilometers,
                digits: 2
            )
        case "exercise":
            let name = string(payload["displayName"])
                ?? enumLabel(string(payload["exerciseType"]))
            guard let name else { return unreadValue }
            // 取整到分钟：秒换算出来的 20.94 分钟是机器口径，没人这么说
            // 一次锻炼有多长。精度留在秒里没有意义，展示的是"多久"。
            let minutes = (
                durationSeconds(payload["activeDuration"]).map { $0 / 60 }
                    ?? intervalMinutes(payload["interval"] as? [String: Any])
            ).map { ($0).rounded() }
            let detail = minutes.map {
                L("health.metric.duration", "\(Int($0))")
            }
            return (name, minutes, minutes == nil ? nil : GoogleHealthUnit.minutes.rawValue, detail)
        case "floors":
            return formatted(num("count", "countSum"), unit: .floors, digits: 0)
        case "swim-lengths-data":
            var result = formatted(
                num("strokeCount", "strokeCountSum"),
                unit: .strokes,
                digits: 0
            )
            result.detail = enumLabel(string(payload["swimStrokeType"]))
            return result
        case "time-in-heart-rate-zone":
            let zones = payload["timeInHeartRateZones"] as? [[String: Any]]
            let minutes = intervalMinutes(payload["interval"] as? [String: Any])
                ?? sumDurations(zones, keys: ["duration", "time"])
            var result = formatted(minutes, unit: .minutes, digits: 0)
            result.detail = enumLabel(
                string(payload["heartRateZoneType"])
                    ?? string(zones?.first?["heartRateZoneType"])
            )
            return result
        case "blood-glucose":
            return formatted(
                num(
                    "bloodGlucoseMilligramsPerDeciliter",
                    "bloodGlucoseMilligramsPerDeciliterAvg"
                ),
                unit: .milligramsPerDeciliter,
                digits: 1
            )
        case "body-fat":
            return formatted(
                num("percentage", "bodyFatPercentageAvg"),
                unit: .percent,
                digits: 1
            )
        case "daily-heart-rate-variability":
            return formatted(
                num("averageHeartRateVariabilityMilliseconds"),
                unit: .milliseconds,
                digits: 1
            )
        case "daily-heart-rate-zones":
            guard let zones = payload["heartRateZones"] as? [[String: Any]],
                  !zones.isEmpty
            else { return unreadValue }
            let names = zones
                .compactMap { enumLabel(string($0["heartRateZoneType"])) }
                .joined(separator: " · ")
            return (
                GoogleHealthUnit.zones(Double(zones.count)),
                Double(zones.count),
                GoogleHealthUnit.zones.rawValue,
                names.isEmpty ? nil : names
            )
        case "daily-oxygen-saturation":
            var result = formatted(num("averagePercentage"), unit: .percent, digits: 1)
            if let lower = num("lowerBoundPercentage"),
               let upper = num("upperBoundPercentage") {
                result.detail = "\(rounded(lower, 1))–\(rounded(upper, 1))%"
            }
            return result
        case "daily-respiratory-rate":
            return formatted(num("breathsPerMinute"), unit: .breathsPerMinute, digits: 1)
        case "daily-resting-heart-rate":
            return formatted(num("beatsPerMinute"), unit: .beatsPerMinute, digits: 0)
        case "heart-rate":
            return formatted(
                num("beatsPerMinute", "beatsPerMinuteAvg"),
                unit: .beatsPerMinute,
                digits: 0
            )
        case "heart-rate-variability":
            // 这两个键是不同的统计量，不能当成同一条序列的备选值：原来的
            // 写法一旦 RMSSD 缺席就悄悄拿 SDNN 顶上，同一个「HRV」标签下
            // 混着两种口径。改成分别取，并把口径写进 detail——展示可以
            // 缺，但不能骗。
            if let rmssd = num("rootMeanSquareOfSuccessiveDifferencesMilliseconds") {
                var result = formatted(rmssd, unit: .milliseconds, digits: 1)
                result.detail = L("health.metric.hrvMethod.rmssd")
                return result
            }
            if let sdnn = num("standardDeviationMilliseconds") {
                var result = formatted(sdnn, unit: .milliseconds, digits: 1)
                result.detail = L("health.metric.hrvMethod.sdnn")
                return result
            }
            return unreadValue
        case "height":
            return formatted(
                num("heightMillimeters").map { $0 / 10 },
                unit: .centimeters,
                digits: 1
            )
        case "oxygen-saturation":
            return formatted(num("percentage"), unit: .percent, digits: 1)
        case "respiratory-rate-sleep-summary":
            let stats = payload["fullSleepStats"] as? [String: Any]
            return formatted(
                number(stats?["breathsPerMinute"]),
                unit: .breathsPerMinute,
                digits: 1
            )
        case "weight":
            return formatted(
                num("weightGrams", "weightGramsAvg").map { $0 / 1_000 },
                unit: .kilograms,
                digits: 1
            )
        case "sleep":
            let value = number(at: ["sleep", "summary", "minutesAsleep"], in: sample)
            let minutes = value.map { Int($0.rounded()) }
            let display = minutes.map(GoogleHealthUnit.durationText(minutes:))
                ?? L("health.value.read")
            return (display, value, GoogleHealthUnit.minutes.rawValue, nil)
        case "sedentary-period":
            guard
                let interval = payload["interval"] as? [String: Any],
                let startedAt = date(interval["startTime"]),
                let endedAt = date(interval["endTime"]),
                endedAt > startedAt
            else {
                return unreadValue
            }
            let minutes = (endedAt.timeIntervalSince(startedAt) / 60).rounded()
            return (GoogleHealthUnit.minutes(minutes), minutes, GoogleHealthUnit.minutes.rawValue, nil)
        default:
            return unreadValue
        }
    }

    private static let unreadValue: (
        display: String, number: Double?, unit: String?, detail: String?
    ) = (L("health.value.read"), nil, nil, nil)

    private static func formatted(
        _ value: Double?,
        unit: GoogleHealthUnit,
        digits: Int
    ) -> (display: String, number: Double?, unit: String?, detail: String?) {
        guard let value else {
            return unreadValue
        }
        let divisor = pow(10, Double(digits))
        let roundedValue = (value * divisor).rounded() / divisor
        // `display` 只是给旧数据和不认识的单位兜底用的快照；正常显示走
        // `formattedValue`，那份按当前语言现拼。
        return (unit(roundedValue), roundedValue, unit.rawValue, nil)
    }

    private static func rounded(_ value: Double, _ digits: Int) -> String {
        let divisor = pow(10, Double(digits))
        let roundedValue = (value * divisor).rounded() / divisor
        return digits == 0 ? "\(Int(roundedValue))" : "\(roundedValue)"
    }

    private static func sumOf(_ values: Double?...) -> Double? {
        let present = values.compactMap { $0 }
        return present.isEmpty ? nil : present.reduce(0, +)
    }

    private static func sumNumbers(
        _ items: [[String: Any]]?,
        keys: [String]
    ) -> Double? {
        guard let items else { return nil }
        var found = false
        let total = items.reduce(0.0) { sum, item in
            for key in keys {
                if let value = number(item[key]) {
                    found = true
                    return sum + value
                }
            }
            return sum
        }
        return found ? total : nil
    }

    private static func sumDurations(
        _ items: [[String: Any]]?,
        keys: [String]
    ) -> Double? {
        guard let items else { return nil }
        var found = false
        let seconds = items.reduce(0.0) { sum, item in
            for key in keys {
                if let value = durationSeconds(item[key]) {
                    found = true
                    return sum + value
                }
            }
            return sum
        }
        return found ? seconds / 60 : nil
    }

    /// Protobuf Duration serializes as "123.4s" in JSON.
    private static func durationSeconds(_ value: Any?) -> Double? {
        if let value = number(value) { return value }
        guard let text = value as? String, text.hasSuffix("s") else {
            return nil
        }
        return Double(text.dropLast())
    }

    private static func intervalMinutes(_ interval: [String: Any]?) -> Double? {
        guard let interval else { return nil }
        if let explicit = durationSeconds(interval["duration"]) {
            return explicit / 60
        }
        guard
            let start = date(interval["startTime"]),
            let end = date(interval["endTime"]),
            end >= start
        else {
            return nil
        }
        return end.timeIntervalSince(start) / 60
    }

    private static func enumLabel(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        if let key = healthEnumLabelKeys[value] { return L(key) }
        let parts = value.lowercased().split(separator: "_")
            .filter { $0 != "type" && $0 != "unspecified" }
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static func coverage(
        for metrics: [GoogleHealthMetricSummary]
    ) -> GoogleHealthCoverage {
        GoogleHealthCoverage(
            catalogTotal: metrics.count,
            modelMapped: metrics.count,
            authorizedTypes: metrics.filter { $0.status != .permissionRequired }.count,
            availableTypes: metrics.filter { $0.status == .available }.count,
            emptyTypes: metrics.filter { $0.status == .empty }.count,
            failedTypes: metrics.filter { $0.status == .error }.count,
            permissionRequiredTypes: metrics.filter {
                $0.status == .permissionRequired
            }.count
        )
    }

    private static func metricIdentity(for id: String) -> (title: String, category: String) {
        guard let dataType = GoogleHealthDirectCatalog.dataType(id: id) else {
            return (id, GoogleHealthCategory.other.rawValue)
        }
        // `title` 这一份会被写进状态文件，之后只在目录里查不到 id 时才用得上；
        // 正常显示走 `displayTitle`，每次按当前语言重查。
        return (dataType.title, dataType.category.rawValue)
    }

    private static func deviceNames(from data: Data?) -> [String] {
        guard
            let root = jsonObject(from: data),
            let devices = root["pairedDevices"] as? [[String: Any]]
        else {
            return []
        }
        return devices.compactMap { device in
            ["displayName", "productDisplayName", "model", "type", "name"]
                .compactMap { string(device[$0]) }
                .first(where: { !$0.isEmpty && !$0.contains("/") })
        }
    }

    private static func responsePoints(_ root: [String: Any]?) -> [[String: Any]] {
        guard let root else { return [] }
        return root["dataPoints"] as? [[String: Any]]
            ?? root["rollupDataPoints"] as? [[String: Any]]
            ?? []
    }

    private static func jsonObject(from data: Data?) -> [String: Any]? {
        guard let data else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func number(at path: [String], in object: [String: Any]) -> Double? {
        var current: Any = object
        for key in path {
            guard let dictionary = current as? [String: Any], let next = dictionary[key] else {
                return nil
            }
            current = next
        }
        return number(current)
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value) }
        return nil
    }

    private static func string(_ value: Any?) -> String? {
        value as? String
    }

    private static func date(_ value: Any?) -> Date? {
        guard let value = value as? String else { return nil }
        return GoogleHealthDateDecoder.parse(value)
    }

    private static func recordSource(_ sample: [String: Any]) -> String? {
        let raw: String?
        if let source = string(sample["source"]) {
            raw = source
        } else if let dataSource = sample["dataSource"] as? [String: Any] {
            raw = string(dataSource["platform"])
                ?? (dataSource["device"] as? [String: Any]).flatMap { device in
                    ["displayName", "model", "manufacturer"]
                        .compactMap { string(device[$0]) }
                        .first
                }
        } else {
            raw = nil
        }
        return raw.map(prettifiedSource)
    }

    /// API 把平台名喊成全大写（"FITBIT"），UI 里和 "Google Health" 混排
    /// 很刺眼。认识的品牌用官方写法，不认识的原样保留。
    private static func prettifiedSource(_ raw: String) -> String {
        switch raw.uppercased() {
        case "FITBIT": "Fitbit"
        case "GOOGLE_HEALTH", "GOOGLE HEALTH": "Google Health"
        default: raw
        }
    }

    private static func observedAt(id: String, sample: [String: Any]) -> Date? {
        if id == "sleep",
           let sleep = sample["sleep"] as? [String: Any],
           let interval = sleep["interval"] as? [String: Any]
        {
            return date(interval["endTime"])
        }
        // 日聚合（`daily-*`）只带一个民用日期，没有时刻。它的聚合窗口终点
        // 就是那一天的结束——这是唯一能诚实说出口的观测时刻。写成同步时间
        // 会让"这两个数能不能比"永远得到错误答案；不给时刻则等于放弃
        // 这条来源的 provenance，Google 那一路就永远造不出观测。
        if id.hasPrefix("daily-"),
           let root = dataRoots[id],
           let payload = sample[root] as? [String: Any],
           let civil = payload["date"] as? [String: Any],
           let year = number(civil["year"]).map({ Int($0) }),
           let month = number(civil["month"]).map({ Int($0) }),
           let day = number(civil["day"]).map({ Int($0) })
        {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            return calendar.date(
                from: DateComponents(
                    year: year, month: month, day: day,
                    hour: 23, minute: 59, second: 59
                )
            )
        }
        return nil
    }
}

public enum GoogleHealthPKCE {
    public static func verifier(from randomBytes: [UInt8]) -> String? {
        guard randomBytes.count >= 32 else {
            return nil
        }
        return base64URL(Data(randomBytes))
    }

    public static func challenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URL(Data(digest))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public struct LiveCalendarSummary: Codable, Equatable, Sendable {
    public let totalEvents: Int
    public let eventsBeforeNoon: Int
    public let nextEventTitle: String?
    public let nextEventStart: Date?

    public init(
        totalEvents: Int,
        eventsBeforeNoon: Int,
        nextEventTitle: String?,
        nextEventStart: Date?
    ) {
        self.totalEvents = totalEvents
        self.eventsBeforeNoon = eventsBeforeNoon
        self.nextEventTitle = nextEventTitle
        self.nextEventStart = nextEventStart
    }
}

public struct MealAnalysisItem: Codable, Equatable, Sendable {
    public let name: String
    public let quantity: Double
    public let unit: String
    public let caloriesPerUnit: Int
    public let confidence: Double

    public init(
        name: String,
        quantity: Double,
        unit: String,
        caloriesPerUnit: Int,
        confidence: Double
    ) {
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.caloriesPerUnit = caloriesPerUnit
        self.confidence = confidence
    }
}

public struct MealAnalysisResponse: Codable, Equatable, Sendable {
    public let title: String
    public let items: [MealAnalysisItem]
    public let visibleGroups: [MealFoodGroup]?
    public let balanceConfidence: Double?

    public init(
        title: String,
        items: [MealAnalysisItem],
        visibleGroups: [MealFoodGroup]? = nil,
        balanceConfidence: Double? = nil
    ) {
        self.title = title
        self.items = items
        self.visibleGroups = visibleGroups
        self.balanceConfidence = balanceConfidence
    }

    public var mealDraft: MealDraft {
        MealDraft(
            title: title,
            items: items.map { item in
                MealItem(
                    name: item.name,
                    quantity: item.quantity,
                    unit: item.unit,
                    caloriesPerUnit: item.caloriesPerUnit,
                    confidence: item.confidence
                )
            },
            visibleGroups: visibleGroups,
            balanceConfidence: balanceConfidence
        )
    }
}

/// One "关键发现" card: a short claim plus the observation that backs it, so
/// every AI statement stays traceable to a real number.
public struct InsightFinding: Codable, Equatable, Sendable {
    public let title: String
    public let detail: String

    public init(title: String, detail: String) {
        self.title = title
        self.detail = detail
    }
}

/// One "建议" card: an action doable today, with optional how-to detail.
public struct InsightAction: Codable, Equatable, Sendable {
    public let title: String
    public let detail: String?

    public init(title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
    }
}

public struct DailyInsightResponse: Codable, Equatable, Sendable {
    public let title: String
    public let body: String
    public let evidence: [String]
    public let findings: [InsightFinding]
    public let actions: [InsightAction]
    /// 模型主动抛回来的一句追问，把「发生了什么」之外的「为什么」也问出来——
    /// 这部分只有用户自己答得上来。没有合适的追问时是 nil，界面不硬凑一句。
    public let followUpQuestion: String?
    /// 追问下面的几个快捷回答；点一下就把原句发进对话，不用打字。
    /// 不代表穷尽了所有回答，用户随时可以自己打字。只在有 `followUpQuestion`
    /// 时才有意义，`sanitized(_:)` 会在没有追问时把这个数组清空。
    public let quickReplies: [String]

    public init(
        title: String,
        body: String,
        evidence: [String],
        findings: [InsightFinding] = [],
        actions: [InsightAction] = [],
        followUpQuestion: String? = nil,
        quickReplies: [String] = []
    ) {
        self.title = title
        self.body = body
        self.evidence = evidence
        self.findings = findings
        self.actions = actions
        self.followUpQuestion = followUpQuestion
        self.quickReplies = quickReplies
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        body = try container.decode(String.self, forKey: .body)
        evidence = try container.decodeIfPresent([String].self, forKey: .evidence) ?? []
        // Older backends only return title/body/evidence; treat the structured
        // sections as optional so the app never rejects a valid insight.
        findings = try container.decodeIfPresent([InsightFinding].self, forKey: .findings) ?? []
        actions = try container.decodeIfPresent([InsightAction].self, forKey: .actions) ?? []
        followUpQuestion = try container.decodeIfPresent(
            String.self,
            forKey: .followUpQuestion
        )
        quickReplies = try container.decodeIfPresent(
            [String].self,
            forKey: .quickReplies
        ) ?? []
    }
}

public protocol HealthDataProviding: Sendable {
    func requestAuthorization() async throws
    func fetchTodaySummary() async throws -> LiveHealthSummary
}

public protocol CalendarDataProviding: Sendable {
    func requestAuthorization() async throws
    func fetchTodaySummary() async throws -> LiveCalendarSummary
}

public protocol AsterBackend: Sendable {
    func dailyInsight(
        health: LiveHealthSummary,
        calendar: LiveCalendarSummary
    ) async throws -> DailyInsightResponse

    func analyzeMeal(jpegImages: [Data]) async throws -> MealAnalysisResponse
}

public enum IntegrationSource: String, Codable, Equatable, Sendable {
    case health
    case calendar
    case backend
}

/// 为什么这个数据源没拿到数据。授权被拒和"授权了但暂时没样本"对用户
/// 意味着完全不同的下一步，界面必须能区分，不能都显示成红色不可用。
public enum IntegrationFailureReason: Equatable, Sendable {
    /// 用户没有授权，或系统撤销了授权。
    case authorization
    /// 已授权，但这次没读到可用数据。
    case fetch
}

public struct IntegrationIssue: Equatable, Sendable {
    public let source: IntegrationSource
    public let reason: IntegrationFailureReason

    public init(
        source: IntegrationSource,
        reason: IntegrationFailureReason = .fetch
    ) {
        self.source = source
        self.reason = reason
    }
}

public struct IntegrationRefreshResult: Equatable, Sendable {
    public let health: LiveHealthSummary?
    public let calendar: LiveCalendarSummary?
    public let insight: DailyInsightResponse?
    public let issues: [IntegrationIssue]

    public init(
        health: LiveHealthSummary?,
        calendar: LiveCalendarSummary?,
        insight: DailyInsightResponse?,
        issues: [IntegrationIssue]
    ) {
        self.health = health
        self.calendar = calendar
        self.insight = insight
        self.issues = issues
    }
}

public actor LiveDataCoordinator {
    private let healthProvider: any HealthDataProviding
    private let calendarProvider: any CalendarDataProviding
    private let backend: (any AsterBackend)?

    public init(
        healthProvider: any HealthDataProviding,
        calendarProvider: any CalendarDataProviding,
        backend: (any AsterBackend)?
    ) {
        self.healthProvider = healthProvider
        self.calendarProvider = calendarProvider
        self.backend = backend
    }

    public func connectAndRefresh() async -> IntegrationRefreshResult {
        var health: LiveHealthSummary?
        var calendar: LiveCalendarSummary?
        var insight: DailyInsightResponse?
        var issues: [IntegrationIssue] = []

        do {
            try await healthProvider.requestAuthorization()
            do {
                health = try await healthProvider.fetchTodaySummary()
            } catch {
                issues.append(IntegrationIssue(source: .health, reason: .fetch))
            }
        } catch {
            issues.append(IntegrationIssue(source: .health, reason: .authorization))
        }

        do {
            try await calendarProvider.requestAuthorization()
            do {
                calendar = try await calendarProvider.fetchTodaySummary()
            } catch {
                issues.append(IntegrationIssue(source: .calendar, reason: .fetch))
            }
        } catch {
            issues.append(IntegrationIssue(source: .calendar, reason: .authorization))
        }

        if let backend, let health, let calendar {
            do {
                insight = try await backend.dailyInsight(
                    health: health,
                    calendar: calendar
                )
            } catch {
                issues.append(IntegrationIssue(source: .backend))
            }
        }

        return IntegrationRefreshResult(
            health: health,
            calendar: calendar,
            insight: insight,
            issues: issues
        )
    }

    public func analyzeMeal(jpegImages: [Data]) async throws -> MealAnalysisResponse? {
        guard let backend, !jpegImages.isEmpty else {
            return nil
        }

        return try await backend.analyzeMeal(jpegImages: jpegImages)
    }
}

public struct BackendConfiguration: Equatable, Sendable {
    public let baseURL: URL
    /// 只用来挡住顺手扫到这个端点的人——它随 App 分发，逆向就能拿到。
    /// 真正的模型 key 在服务端，这个泄露了换一行就好。
    public let appAccessToken: String?

    public init?(baseURLString: String, appAccessToken: String? = nil) {
        let value = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            let url = URL(string: value),
            let scheme = url.scheme?.lowercased(),
            let host = url.host?.lowercased()
        else {
            return nil
        }

        let isSecure = scheme == "https"
        let isLocalDevelopment = scheme == "http"
            && ["localhost", "127.0.0.1", "::1"].contains(host)
        guard isSecure || isLocalDevelopment else {
            return nil
        }

        baseURL = url
        let token = appAccessToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appAccessToken = (token?.isEmpty ?? true) ? nil : token
    }
}

public extension AsterState {
    /// - Parameter calendar: 决定观测落到哪一天。跟 `apply(appleHealth:)`、
    ///   `apply(nightlyBand:)` 一致必须可注入：之前这里写死走默认日历，
    ///   同一批观测在不同时区的机器上会分进不同的天，跨日界的那条就凭空消失。
    mutating func apply(
        googleHealth summary: GoogleHealthSummary,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        googleHealthMetrics = summary.metrics
        googleHealthCoverage = summary.coverage
        googleHealthDeviceNames = summary.displayableDeviceNames
        googleHealthSyncedAt = summary.updatedAt
        sedentaryPeriods = summary.sedentaryPeriods
        heartRateSeries = summary.heartRateSeries
        mergeSleepNaps(summary.naps)
        let validSleepMinutes = summary.sleepMinutes.flatMap {
            $0 > 0 ? $0 : nil
        }
        if let sleepMinutes = validSleepMinutes,
           !healthDetails.sleep.hasStageBreakdown
        {
            healthDetails.sleep = .summary(
                asleepMinutes: sleepMinutes,
                source: summary.source,
                isLive: true,
                wakeTime: summary.sleepEndedAt
            )
            healthDetails.origin = .live
        }
        apply(
            health: LiveHealthSummary(
                sleepMinutes: validSleepMinutes,
                hrvMilliseconds: summary.hrvMilliseconds,
                hrvMethod: summary.hrvMethod,
                // metric 自带的观测时刻，不是这次同步的 updatedAt。
                hrvObservedAt: summary.hrvObservedAt,
                hrvRawEnvelopeID: summary.hrvRawEnvelopeID,
                restingHeartRate: summary.restingHeartRate,
                steps: summary.steps,
                activeEnergyKilocalories: summary.activeEnergyKilocalories,
                respiratoryRate: summary.respiratoryRate,
                vo2Max: summary.vo2Max
            ),
            at: summary.updatedAt,
            source: summary.source,
            calendar: calendar
        )
    }

    mutating func apply(
        health summary: LiveHealthSummary,
        at timestamp: Date = Date(),
        source: String = "Apple Health",
        calendar: Calendar = .autoupdatingCurrent
    ) {
        let summary = LiveHealthSummary(
            sleepMinutes: summary.sleepMinutes.flatMap {
                $0 > 0 ? $0 : nil
            },
            hrvMilliseconds: summary.hrvMilliseconds,
            hrvMethod: summary.hrvMethod,
            hrvObservedAt: summary.hrvObservedAt,
            hrvRawEnvelopeID: summary.hrvRawEnvelopeID,
            restingHeartRate: summary.restingHeartRate,
            steps: summary.steps,
            activeEnergyKilocalories: summary.activeEnergyKilocalories,
            respiratoryRate: summary.respiratoryRate,
            vo2Max: summary.vo2Max
        )
        updateRecoveryScore(
            from: summary,
            sourceID: DailyHealthRecord.stableSourceID(
                for: source.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        )
        recordDailyHealth(
            summary,
            at: timestamp,
            source: source,
            calendar: calendar
        )
        // 指标卡的重算跟着 `mergeHealthHistory` 走，不在这里单独触发。
        refreshBiologicalAge(at: timestamp, calendar: calendar)
    }

    /// Body age is estimated from whatever the merged history holds, so a
    /// Google Fitbit user with no Apple Watch still gets an estimate. It only
    /// needs a known birth date; the estimator itself decides how many
    /// factors are enough to display.
    ///
    /// Deliberately *not* the latest single day. HRV alone swings 20 ms night
    /// to night, and feeding that straight in made body age jump by years for
    /// no physiological reason. Every marker is the median of a trailing
    /// window, and the trend line is the same computation walked backwards.
    mutating func refreshBiologicalAge(
        at timestamp: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) {
        guard let age = chronologicalAge(on: timestamp, calendar: calendar) else {
            return
        }
        let estimate = Self.bodyAgeEstimate(
            history: healthHistory,
            endingOn: timestamp,
            chronologicalAge: age,
            sex: biologicalSex,
            calendar: calendar
        )
        let trend = Self.bodyAgeTrend(
            history: healthHistory,
            endingOn: timestamp,
            sex: biologicalSex,
            calendar: calendar,
            chronologicalAge: { chronologicalAge(on: $0, calendar: calendar) }
        )
        healthDetails.biologicalAge = estimate
        healthDetails.bodyAgeTrend = trend
    }

    /// 身体年龄的滚动窗口。7 天够压掉单夜噪声，又不至于把一次真实的
    /// 生活方式改变拖上一个月才反映出来。
    static let bodyAgeWindowDays = 7

    static func bodyAgeEstimate(
        history: [DailyHealthRecord],
        endingOn date: Date,
        chronologicalAge: Int,
        sex: BiologicalSex,
        calendar: Calendar
    ) -> BiologicalAgeEstimate {
        let start = calendar.date(
            byAdding: .day,
            value: -(bodyAgeWindowDays - 1),
            to: calendar.startOfDay(for: date)
        ) ?? date
        let window = history.filter { $0.date >= start && $0.date <= date }
        // 窗口内的 HRV 必须是同一种已知口径才能取中位数；混着口径或
        // 口径未知时干脆不用 HRV 因子，其余因子照常参与估算。
        let hrvMethods = Set(
            window.filter { $0.hrvMilliseconds != nil }.map(\.hrvMethod)
        )
        let comparableHRV: Int? = hrvMethods.count == 1 && hrvMethods.first! != nil
            ? median(window.compactMap(\.hrvMilliseconds))
            : nil
        return BiologicalAgeEstimator.estimate(
            chronologicalAge: chronologicalAge,
            sex: sex,
            restingHeartRate: median(window.compactMap(\.restingHeartRate)),
            hrvMilliseconds: comparableHRV,
            sleepMinutes: median(window.compactMap(\.sleepMinutes)),
            steps: median(window.compactMap(\.steps)),
            // VO₂max 本来就是估算值、变化很慢，取窗口内最新的一次即可。
            vo2Max: window.compactMap(\.vo2Max).last
        )
    }

    /// 最近 90 天、每 3 天一个点的身体年龄曲线。只保留窗口内至少有两项
    /// 指标的点——数据稀疏的日子画出来的是插值幻觉，不是趋势。
    static func bodyAgeTrend(
        history: [DailyHealthRecord],
        endingOn date: Date,
        sex: BiologicalSex,
        calendar: Calendar,
        chronologicalAge: (Date) -> Int?
    ) -> [BiologicalAgePoint] {
        guard !history.isEmpty else { return [] }
        let today = calendar.startOfDay(for: date)
        return stride(from: 90, through: 0, by: -3).compactMap { daysAgo in
            guard
                let day = calendar.date(byAdding: .day, value: -daysAgo, to: today),
                let age = chronologicalAge(day)
            else { return nil }
            let estimate = bodyAgeEstimate(
                history: history,
                endingOn: day,
                chronologicalAge: age,
                sex: sex,
                calendar: calendar
            )
            guard estimate.isDisplayable else { return nil }
            return BiologicalAgePoint(
                date: day,
                estimatedAge: estimate.estimatedAge,
                chronologicalAge: age
            )
        }
    }

    private static func median(_ values: [Int]) -> Int? {
        guard let value = median(values.map(Double.init)) else { return nil }
        return Int(value.rounded())
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2)
            ? (sorted[middle - 1] + sorted[middle]) / 2
            : sorted[middle]
    }

    func chronologicalAge(
        on date: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> Int? {
        guard let birthDate, birthDate <= date else { return nil }
        let years = calendar.dateComponents([.year], from: birthDate, to: date).year
        guard let years, years >= 0, years <= 120 else { return nil }
        return years
    }

    func phenoAge(
        on date: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> Double? {
        guard let age = preciseChronologicalAge(on: date, calendar: calendar) else {
            return nil
        }
        return PhenoAgeCalculator.calculate(
            chronologicalAge: age,
            inputs: phenoAgeInputs
        )
    }

    /// 手工改任何一项，这份面板就不再等于那份报告，出处必须作废。
    mutating func updatePhenoAgeBiomarker(
        _ biomarker: PhenoAgeBiomarker,
        value: Double?
    ) {
        phenoAgeInputs[biomarker] = value
        phenoAgeSourceReportID = nil
    }

    func functionalAge(
        on date: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> Double? {
        guard let age = chronologicalAge(on: date, calendar: calendar) else {
            return nil
        }
        return FunctionalAgeCalculator.calculate(
            chronologicalAge: age,
            sex: biologicalSex,
            inputs: functionalAgeInputs
        )
    }

    mutating func updateFunctionalTestGoal(_ test: FunctionalTest, goal: FunctionalTestGoal) {
        if goal.isEmpty {
            functionalAgeGoals[test] = nil
        } else {
            functionalAgeGoals[test] = goal
        }
    }

    /// 换下肢那一项的测法。换完那一项要重填——10 分制的分数不是次数，
    /// 留着它比缺着更糟。历史里已有的点带着各自的口径，不受影响。
    mutating func updateSitAndRiseProtocol(_ protocolChoice: SitAndRiseProtocol) {
        functionalAgeInputs.sitAndRiseProtocol = protocolChoice
    }

    /// 删掉某一天那条测量。测错一次就永久留在曲线上的话，这条曲线用久了
    /// 没人敢信——能删是能长期用的前提。
    mutating func removeFunctionalMeasurement(
        on date: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        functionalAgeHistory.removeAll { calendar.isDate($0.date, inSameDayAs: date) }
    }

    /// 改一项就重算：七项齐全时给当天记一条完整测量，同一天再改覆盖它。
    /// 清空某一项不会删历史——那条记录当时是真测出来的。
    ///
    /// `date` 可以是过去某天（补记上周做的那次）：年龄、常模都按那天取，
    /// 插进去之后历史仍按时间升序。
    mutating func updateFunctionalTest(
        _ test: FunctionalTest,
        value: Double?,
        on date: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) {
        functionalAgeInputs[test] = value
        guard
            let age = chronologicalAge(on: date, calendar: calendar),
            let estimate = functionalAge(on: date, calendar: calendar)
        else {
            return
        }
        functionalAgeHistory.removeAll { calendar.isDate($0.date, inSameDayAs: date) }
        functionalAgeHistory.append(
            FunctionalAgeMeasurement(
                date: date,
                values: functionalAgeInputs.values,
                estimatedAge: estimate,
                chronologicalAge: age,
                sitAndRiseProtocol: functionalAgeInputs.sitAndRiseProtocol
            )
        )
        functionalAgeHistory.sort { $0.date < $1.date }
        // 一次测量七项，留 36 条约等于三年的月度节奏。
        if functionalAgeHistory.count > 36 {
            functionalAgeHistory.removeFirst(functionalAgeHistory.count - 36)
        }
    }


    /// 首页四张指标卡的文案。
    ///
    /// HRV 那格要分三种情形，原来只分了两种——「有值」和「没值」，而
    /// 「没值」又被 `guard` 吞掉变成「保留上一次的值」。于是多源日显示的是
    /// 前天那个数字，用户无从知道它是陈的。这是整套多源改造里唯一一处
    /// 界面主动说错话的地方。
    ///
    /// 四格一律读**合并后那一天**，不看这一次的载荷。载荷只是众多写入路径
    /// 里的一条：臂带那条根本没有 `LiveHealthSummary`，靠载荷刷新的卡片在
    /// 臂带落地当天就会原样挂着上一条来源的数。
    private mutating func refreshMetrics(asOf timestamp: Date, calendar: Calendar) {
        guard let today = healthHistory.last(where: {
            calendar.isDate($0.date, inSameDayAs: timestamp)
        }) else { return }
        let observations = today.hrvObservations

        metrics = metrics.map { metric in
            let value: String?
            var detail: String?
            var valueNeedsDetail = false

            switch metric.id {
            case .sleep:
                value = today.sleepMinutes.map(Self.sleepLabel)
            case .hrv:
                // 「今天能不能给出一个数」是整天合并完才知道的事：多源日的
                // 兼容投影是 nil，回退到任何单条载荷都会掉回单值分支。
                // 先判多源：多源日现在也有投影值了（挑一条），但那一天该说的
                // 话不一样——detail 里要写清今天一共几条、各是什么口径，
                // 不能退化成单源那句只有口径的标注。
                if observations.count > 1,
                    let picked = DailyHealthRecord.projectedObservation(of: observations) {
                    // 多源日不再显示「多来源」占位（产品规则）：
                    // 只留一条，优先手表那条——挑选规则和恢复分共用
                    // `DailyHealthRecord.projectedObservation`，两处不会各挑各的。
                    value = L("metric.observed.hrv", "\(picked.value)")
                    detail = L(
                        "metric.hrv.multiSource.detail",
                        "\(observations.count)",
                        Self.methodSummary(observations)
                    )
                    // 光一个数字看不出它只是 N 条之一，detail 必须跟着出场。
                    valueNeedsDetail = true
                } else if let projected = today.hrvMilliseconds {
                    value = L("metric.observed.hrv", "\(projected)")
                    detail = today.hrvMethod.map { Self.methodLabel($0) }
                } else {
                    value = nil
                }
            case .restingHeartRate:
                value = today.restingHeartRate.map {
                    L("metric.observed.restingHeartRate", "\($0)")
                }
            case .steps:
                value = today.steps.map(Self.stepLabel)
            case .activeEnergy:
                value = today.activeEnergyKilocalories.map {
                    L("metric.observed.activeEnergy", "\($0)")
                }
            }

            guard let value else { return metric }

            return HealthMetric(
                id: metric.id,
                title: metric.title,
                value: value,
                // 没有口径要说时就不说：以前这里回落成「实时」，可数据是
                // 云端同步来的，既不实时，也没告诉用户任何他不知道的事。
                // 来源仍由 `source` 承载，判别不依赖这行文案。
                detail: detail ?? "",
                samples: metric.samples,
                source: .live,
                valueNeedsDetail: valueNeedsDetail
            )
        }
    }

    static func methodLabel(_ method: HRVMeasurementMethod) -> String {
        L("health.metric.hrvMethod.\(method.rawValue)")
    }

    /// 当天出现了哪几种口径。分轨交给 `Comparability.tracks`——
    /// 裁决口只有一个，展示层不自己再写一遍分组。
    static func methodSummary(_ observations: [HRVObservation]) -> String {
        Comparability.tracks(observations)
            .map { methodLabel($0.method) }
            .joined(separator: " · ")
    }

    private mutating func recordDailyHealth(
        _ summary: LiveHealthSummary,
        at timestamp: Date,
        source: String,
        calendar: Calendar
    ) {
        guard summary.hasData else { return }

        let cleanSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let newSources = cleanSource.isEmpty ? [] : [cleanSource]
        // 这一次读数自己的来源。基线与观测共用同一个值——从历史里另取一个，
        // 就会拿上一条记录的来源去圈这一条的基线。
        let observationSourceID = DailyHealthRecord.stableSourceID(for: cleanSource)

        // 分期不在 `LiveHealthSummary` 里，但此刻 `healthDetails.sleep` 已经
        // 是这一次同步的结果（调用方先写它、再走到这里）。没有分期的来源
        // 一律留 nil，别把「只返回了总时长」记成「深睡 0 分钟」。
        let sleep = healthDetails.sleep
        func stageMinutes(_ kind: SleepStageKind) -> Int? {
            sleep.hasStageBreakdown ? (sleep.stageMinutes[kind] ?? 0) : nil
        }

        mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: timestamp,
                    sleepMinutes: summary.sleepMinutes,
                    coreSleepMinutes: stageMinutes(.core),
                    deepSleepMinutes: stageMinutes(.deep),
                    remSleepMinutes: stageMinutes(.rem),
                    hrvMilliseconds: summary.hrvMilliseconds,
                    hrvMethod: summary.hrvMethod,
                    // 值、口径、观测时刻三者齐全才算一条观测。缺任何一个就
                    // 不造——半条 provenance 比没有更危险，它看起来像证据。
                    hrvObservations: {
                        guard
                            let value = summary.hrvMilliseconds,
                            let method = summary.hrvMethod,
                            let observedAt = summary.hrvObservedAt,
                            // 观测存稳定 id，不存显示名。认不出的来源不造观测——
                            // 半条 provenance 比没有更危险，它看起来像证据。
                            let sourceID = observationSourceID
                        else { return [] }
                        return [
                            HRVObservation(
                                value: value,
                                method: method,
                                source: sourceID,
                                observedAt: observedAt,
                                rawEnvelopeID: summary.hrvRawEnvelopeID
                            ),
                        ]
                    }(),
                    restingHeartRate: summary.restingHeartRate,
                    steps: summary.steps,
                    activeEnergyKilocalories: summary.activeEnergyKilocalories,
                    respiratoryRate: summary.respiratoryRate,
                    vo2Max: summary.vo2Max,
                    recoveryScore: DailyHealthRecord.recoveryScore(
                        for: summary,
                        baseline: RecoveryBaseline.make(
                            history: healthHistory,
                            excluding: timestamp,
                            calendar: calendar,
                            matchingHRVMethod: summary.hrvMethod,
                            matchingHRVSource: observationSourceID
                        )
                    ),
                    recoveryAlgorithmVersion: RecoveryAlgorithm.version,
                    sources: newSources
                ),
            ],
            calendar: calendar,
            asOf: timestamp
        )
    }

    /// 睡眠详情按「有内容才替换」合并，和 `mergeHealthHistory` 的
    /// `新值 ?? 旧值` 是同一条规矩。
    ///
    /// 过去两个刷新入口都是无条件赋值。早上手表还没把昨晚的睡眠写进
    /// HealthKit 时，这一次读回来的是空详情，盖上去就把睡眠时长、分期、
    /// 入睡与起床时刻全抹了——首页、睡眠详情页和 AI 证据包读的都是它，
    /// 用户看到的就是「数据突然没了」，而昨晚的数据其实还在 HealthKit 里。
    ///
    /// 例外是新详情自己声明了未授权：那时候要让它盖过去，否则用户在系统
    /// 设置里撤销了健康权限，App 还在展示撤销前那份。
    mutating func merge(healthDetails incoming: HealthDetailsSnapshot) {
        let incomingHasSleep = incoming.sleep.asleepMinutes > 0
            || incoming.sleep.hasStageBreakdown
        let currentHasSleep = healthDetails.sleep.asleepMinutes > 0
            || healthDetails.sleep.hasStageBreakdown
        guard !incomingHasSleep, currentHasSleep, incoming.origin != .unavailable else {
            healthDetails = incoming
            return
        }
        // 只保住睡眠那一块，其余照常跟着这次读取走。
        var merged = incoming
        merged.sleep = healthDetails.sleep
        healthDetails = merged
    }

    /// 把一夜臂带记录并进历史。
    ///
    /// 走的是 `mergeHealthHistory` 那条既有的「新值 ?? 旧值」路径，所以它
    /// 与 Apple/Google 的当日记录互不覆盖；口径写死 `.rmssd`，由
    /// `RecoveryBaseline.make(matchingHRVMethod:)` 保证不会和 Apple 的 SDNN
    /// 混进同一条基线。
    ///
    /// 记录挂在**醒来那天**，与 HealthKit 的夜间归属口径一致。
    @discardableResult
    mutating func apply(
        nightlyBand summary: RRIntervalAnalysis.NightSummary,
        wakeDay: Date,
        source: String,
        rawEnvelopeID: String? = nil,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Bool {
        mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: calendar.startOfDay(for: wakeDay),
                    hrvMilliseconds: summary.rmssdMilliseconds,
                    hrvMethod: summary.method,
                    hrvObservations: [
                        HRVObservation(
                            value: summary.rmssdMilliseconds,
                            method: summary.method,
                            // 观测存稳定 id；下面的 `sources` 才是给人看的名字。
                            source: HealthSourceID.band,
                            observedAt: summary.endedAt,
                            // 臂带这一路是自算的，覆盖率是真实算出来的数。
                            coverage: summary.coverage,
                            rawEnvelopeID: rawEnvelopeID
                        ),
                    ],
                    nightlyLowHeartRate: summary.nightlyLowHeartRate,
                    sources: [source]
                ),
            ],
            calendar: calendar,
            // 首页那天就是醒来这天：生产上 `wakeDay` 传的就是 now。
            asOf: wakeDay
        )
        refreshBiologicalAge(at: wakeDay, calendar: calendar)
        return true
    }

    /// `asOf` 是首页那四张卡代表的哪一天，不是这批记录的日期。历史补录只
    /// 该改历史，不该把三天前那一夜的数字刷到今天的卡上。
    mutating func mergeHealthHistory(
        _ records: [DailyHealthRecord],
        calendar: Calendar = .autoupdatingCurrent,
        asOf now: Date = Date()
    ) {
        for incoming in records {
            let date = calendar.startOfDay(for: incoming.date)
            if let index = healthHistory.firstIndex(where: {
                calendar.isDate($0.date, inSameDayAs: date)
            }) {
                var record = healthHistory[index]
                record.sleepMinutes = incoming.sleepMinutes ?? record.sleepMinutes
                record.coreSleepMinutes =
                    incoming.coreSleepMinutes ?? record.coreSleepMinutes
                record.deepSleepMinutes =
                    incoming.deepSleepMinutes ?? record.deepSleepMinutes
                record.remSleepMinutes =
                    incoming.remSleepMinutes ?? record.remSleepMinutes
                record.hrvObservations = HRVObservation.merge(
                    record.hrvObservations,
                    with: incoming.hrvObservations
                )
                if record.hrvObservations.isEmpty {
                    // 旧档那条路：没有观测就还是「新值 ?? 旧值」。
                    // 口径跟着数值走：这一天换了 HRV 值，口径必须一起换，
                    // 即使换成的是「未知」——留着旧口径等于给新值贴错标签。
                    if incoming.hrvMilliseconds != nil {
                        record.hrvMethod = incoming.hrvMethod
                    }
                    record.hrvMilliseconds =
                        incoming.hrvMilliseconds ?? record.hrvMilliseconds
                } else {
                    // 有观测就由观测说了算：一条时投影出来，多条时归 nil，
                    // 绝不继续沿用最后写入者。
                    let projection = DailyHealthRecord
                        .compatibilityProjection(of: record.hrvObservations)
                    record.hrvMilliseconds = projection?.value
                    record.hrvMethod = projection?.method
                }
                record.restingHeartRate =
                    incoming.restingHeartRate ?? record.restingHeartRate
                record.nightlyLowHeartRate =
                    incoming.nightlyLowHeartRate ?? record.nightlyLowHeartRate
                record.steps = incoming.steps ?? record.steps
                // 活动消耗是「当天零点起累计」，一天内单调递增，所以落后的
                // 那条通道一定更小——取大值等价于取最新，而且不依赖 Apple
                // 和 Google 谁先跑（`??` 那种写法换个调用顺序结果就变）。
                //
                // 代价：两条通道口径可能不同（Apple 那份可能含手机记的步行
                // 消耗，Fitbit 直连没有），取大值会系统性偏向更宽的那个。
                // 所以哪条赢必须记进 `sources`，攒够数据再决定要不要上多源仲裁。
                record.activeEnergyKilocalories = [
                    incoming.activeEnergyKilocalories,
                    record.activeEnergyKilocalories,
                ].compactMap { $0 }.max()
                record.respiratoryRate =
                    incoming.respiratoryRate ?? record.respiratoryRate
                record.vo2Max = incoming.vo2Max ?? record.vo2Max
                if incoming.recoveryScore != nil {
                    // 分数换了，版本戳必须一起换——留着旧版本号等于给新分数
                    // 贴错标签，和 hrvMethod 那条是同一个道理。
                    record.recoveryScore = incoming.recoveryScore
                    record.recoveryAlgorithmVersion = incoming.recoveryAlgorithmVersion
                }
                record.sources = Array(
                    Set(record.sources + incoming.sources)
                ).sorted()
                healthHistory[index] = record
            } else {
                healthHistory.append(
                    DailyHealthRecord(
                        date: date,
                        sleepMinutes: incoming.sleepMinutes,
                        coreSleepMinutes: incoming.coreSleepMinutes,
                        deepSleepMinutes: incoming.deepSleepMinutes,
                        remSleepMinutes: incoming.remSleepMinutes,
                        hrvMilliseconds: incoming.hrvMilliseconds,
                        hrvMethod: incoming.hrvMethod,
                        hrvObservations: incoming.hrvObservations,
                        restingHeartRate: incoming.restingHeartRate,
                        nightlyLowHeartRate: incoming.nightlyLowHeartRate,
                        steps: incoming.steps,
                        activeEnergyKilocalories: incoming.activeEnergyKilocalories,
                        respiratoryRate: incoming.respiratoryRate,
                        vo2Max: incoming.vo2Max,
                        recoveryScore: incoming.recoveryScore,
                        recoveryAlgorithmVersion: incoming.recoveryAlgorithmVersion,
                        sources: incoming.sources
                    )
                )
            }
        }
        healthHistory.sort { $0.date < $1.date }
        if healthHistory.count > 730 {
            healthHistory.removeFirst(healthHistory.count - 730)
        }
        refreshMetricSparklines()
        // 和迷你条同一条纪律：`refreshMetricSparklines` 的注释早就写着这里是
        // 所有历史写入的共同汇点，指标卡的文案之前却挂在 `apply(health:)` 上，
        // 于是臂带那条路（以及任何不带 `LiveHealthSummary` 的写入）从来不刷新。
        refreshMetrics(asOf: now, calendar: calendar)
    }

    /// 首页四张指标卡的每日迷你条。
    ///
    /// `MetricBars` 组件从第一版就在，但真实数据路径从没人填过
    /// `metric.samples`——只有模拟账户塞了硬编码数组，真实用户看到的
    /// 永远是一条 16pt 的空槽。历史明明就在 `healthHistory` 里。
    ///
    /// 放在 `mergeHealthHistory` 末尾：它是所有历史写入的共同汇点
    /// （Apple、Google、臂带、手动补录都路过这里），在别处刷新总会漏一条路。
    ///
    /// 取最近至多 10 天里**有值**的那些天，按窗口内最大值归一。缺的天直接
    /// 跳过而不是补 0——补 0 画出来的是"那天睡了 0 小时"。不足 2 天不画：
    /// 单根柱子不构成趋势。
    private mutating func refreshMetricSparklines() {
        let recent = healthHistory.suffix(10)
        func normalized(_ values: [Double]) -> [Double] {
            guard values.count >= 2, let peak = values.max(), peak > 0 else {
                return []
            }
            return values.map { $0 / peak }
        }
        let samplesByID: [MetricKind: [Double]] = [
            .sleep: normalized(recent.compactMap { $0.sleepMinutes.map(Double.init) }),
            .hrv: normalized(recent.compactMap { $0.hrvMilliseconds.map(Double.init) }),
            .restingHeartRate: normalized(
                recent.compactMap { $0.restingHeartRate.map(Double.init) }
            ),
            .activeEnergy: normalized(
                recent.compactMap { $0.activeEnergyKilocalories.map(Double.init) }
            ),
            .steps: normalized(recent.compactMap { $0.steps.map(Double.init) }),
        ]
        metrics = metrics.map { metric in
            guard let samples = samplesByID[metric.id], !samples.isEmpty else {
                return metric
            }
            return HealthMetric(
                id: metric.id,
                title: metric.title,
                value: metric.value,
                detail: metric.detail,
                samples: samples,
                source: metric.resolvedSource
            )
        }
    }

    private mutating func updateRecoveryScore(
        from summary: LiveHealthSummary,
        sourceID: String?
    ) {
        guard
            let score = DailyHealthRecord.recoveryScore(
                for: summary,
                baseline: RecoveryBaseline.make(
                    history: healthHistory,
                    matchingHRVMethod: summary.hrvMethod,
                    matchingHRVSource: sourceID
                )
            )
        else { return }
        // 档位名对齐 Google Health / Fitbit 的准备状态，从官方 App 迁过来的人
        // 不用重新学一套词。
        let level = RecoveryLevel(score: score)
        recovery = RecoverySnapshot(
            score: score,
            status: level.title,
            deltaFromYesterday: 0,
            statusKey: level.titleKey
        )
    }

    private static func sleepLabel(minutes: Int) -> String {
        let hours = minutes / 60
        let remainingMinutes = minutes % 60

        if remainingMinutes == 0 {
            return L("unit.duration.hoursOnly", hours)
        }

        return L("unit.duration.hoursMinutes", hours, remainingMinutes)
    }

    private static func stepLabel(steps: Int) -> String {
        steps.formatted(
            .number
                .grouping(.automatic)
                .locale(Locale(identifier: "en_US"))
        )
    }
}
