import Foundation

/// 功能年龄的七项体能测试。
///
/// 和 PhenoAge 那九项一样：全部填齐才出数。半套体能测试给出的「功能年龄」
/// 只是在测「用户先做了哪几项」，不是在测身体。
public enum FunctionalTest: String, CaseIterable, Codable, Identifiable, Sendable {
    case pushups
    case gripStrength
    case reactionTime
    case oneLegStand
    case sitAndRise
    case sitAndReach
    case waistToHeightRatio

    public var id: String { rawValue }

    public var title: String {
        L("functionalAge.test.\(rawValue)")
    }

    public func unit(sitAndRise protocolChoice: SitAndRiseProtocol = .sitAndRise) -> String {
        switch self {
        case .pushups: L("functionalAge.unit.reps")
        case .gripStrength: "kg"
        case .reactionTime: "ms"
        case .oneLegStand: L("functionalAge.unit.seconds")
        case .sitAndRise: protocolChoice.unit
        case .sitAndReach: "cm"
        case .waistToHeightRatio: L("functionalAge.unit.ratio")
        }
    }

    public var unit: String { unit() }

    /// 怎么测。数值的可比性全靠这段话——同一项换个测法就换了一套常模。
    public func instructions(sitAndRise protocolChoice: SitAndRiseProtocol = .sitAndRise) -> String {
        self == .sitAndRise
            ? protocolChoice.instructions
            : L("functionalAge.howTo.\(rawValue)")
    }

    public var instructions: String { instructions() }

    /// 界面上显示的名字。下肢那一项两种测法叫法不同，其余各项固定。
    public func title(sitAndRise protocolChoice: SitAndRiseProtocol = .sitAndRise) -> String {
        self == .sitAndRise ? protocolChoice.title : title
    }

    /// 坐位体前屈够不到脚尖时是负数，其余各项 0 也是真实读数（一个俯卧撑
    /// 都做不了）。跟血检那边「必须为正」的规则不一样，不能照抄。
    public func accepts(_ value: Double) -> Bool {
        guard value.isFinite else { return false }
        return self == .sitAndReach ? true : value >= 0
    }
}

/// 下肢那一项的两种测法。
///
/// 两套测法测的是同一件事（从地面或椅子上起身要用多少下肢力量与协调），
/// 但数字完全不通约：一个是 10 分制的扣分，一个是 30 秒内的次数。所以
/// 口径跟着每一次测量存进历史——换了测法之后，旧点仍然按它自己的常模
/// 解释，而不是被新口径重新解读成另一个数。
public enum SitAndRiseProtocol: String, CaseIterable, Codable, Sendable, Identifiable {
    /// 坐地起立测试（Brito 等 2012），满分 10 分。
    case sitAndRise
    /// 30 秒椅子起立次数（NIA 老年体适能测试里的 chair stand）。
    case chairStand

    public var id: String { rawValue }

    public var title: String {
        L("functionalAge.protocol.\(rawValue)")
    }

    public var unit: String {
        switch self {
        case .sitAndRise: L("functionalAge.unit.points")
        case .chairStand: L("functionalAge.unit.reps")
        }
    }

    public var instructions: String {
        L("functionalAge.howTo.\(rawValue)")
    }
}

public struct FunctionalAgeInputs: Codable, Equatable, Sendable {
    public private(set) var values: [FunctionalTest: Double]
    /// 下肢那一项当前用哪套测法。改口径会清掉已填的那个数——8.5 分不是
    /// 8.5 次，留着比缺着更糟。
    public var sitAndRiseProtocol: SitAndRiseProtocol {
        didSet {
            guard oldValue != sitAndRiseProtocol else { return }
            values[.sitAndRise] = nil
        }
    }

    public init(
        values: [FunctionalTest: Double] = [:],
        sitAndRiseProtocol: SitAndRiseProtocol = .sitAndRise
    ) {
        self.values = values.filter { $0.key.accepts($0.value) }
        self.sitAndRiseProtocol = sitAndRiseProtocol
    }

    /// 旧状态文件里没有口径字段，解出来一律按 SRT——那是加这个开关之前
    /// 唯一存在过的测法。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        values = try container.decode([FunctionalTest: Double].self, forKey: .values)
        sitAndRiseProtocol = try container.decodeIfPresent(
            SitAndRiseProtocol.self,
            forKey: .sitAndRiseProtocol
        ) ?? .sitAndRise
    }

    public subscript(_ test: FunctionalTest) -> Double? {
        get { values[test] }
        set {
            values[test] = newValue.flatMap { test.accepts($0) ? $0 : nil }
        }
    }

    public var missingTests: [FunctionalTest] {
        FunctionalTest.allCases.filter { values[$0] == nil }
    }
}

/// 用户自己给某一项定的参考区间或目标。空着表示没定。
///
/// 它只做展示，不参与功能年龄计算——年龄用的是人群常模，把个人目标混进去
/// 就成了「离自己的目标有多远」，不再是年龄。
public struct FunctionalTestGoal: Codable, Equatable, Sendable {
    public var minimum: Double?
    public var maximum: Double?

    public init(minimum: Double? = nil, maximum: Double? = nil) {
        self.minimum = minimum.flatMap { $0.isFinite ? $0 : nil }
        self.maximum = maximum.flatMap { $0.isFinite ? $0 : nil }
    }

    public var isEmpty: Bool {
        minimum == nil && maximum == nil
    }

    public func contains(_ value: Double) -> Bool {
        if let minimum, value < minimum { return false }
        if let maximum, value > maximum { return false }
        return !isEmpty
    }
}

/// 一次完整测量。七项齐全才落一条，同一天重测覆盖当天那条。
///
/// 存的是当时那七个数，而不只是算出来的年龄：常模系数将来会换，换了以后
/// 旧的曲线要能重算，否则一改公式历史就变成了一串不知道怎么来的数。
public struct FunctionalAgeMeasurement: Identifiable, Codable, Equatable, Sendable {
    public let date: Date
    public let values: [FunctionalTest: Double]
    public let estimatedAge: Double
    public let chronologicalAge: Int
    /// 这一次用的是哪套下肢测法。存进每条记录而不是只存当前设置——换了
    /// 测法之后，旧点仍然按它自己的口径解释。
    public let sitAndRiseProtocol: SitAndRiseProtocol

    public var id: Date { date }

    public var deltaYears: Double {
        estimatedAge - Double(chronologicalAge)
    }

    public init(
        date: Date,
        values: [FunctionalTest: Double],
        estimatedAge: Double,
        chronologicalAge: Int,
        sitAndRiseProtocol: SitAndRiseProtocol = .sitAndRise
    ) {
        self.date = date
        self.values = values
        self.estimatedAge = estimatedAge
        self.chronologicalAge = chronologicalAge
        self.sitAndRiseProtocol = sitAndRiseProtocol
    }

    /// 加口径字段之前存下来的记录都是 SRT——那时没有第二种测法。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        date = try container.decode(Date.self, forKey: .date)
        values = try container.decode([FunctionalTest: Double].self, forKey: .values)
        estimatedAge = try container.decode(Double.self, forKey: .estimatedAge)
        chronologicalAge = try container.decode(Int.self, forKey: .chronologicalAge)
        sitAndRiseProtocol = try container.decodeIfPresent(
            SitAndRiseProtocol.self,
            forKey: .sitAndRiseProtocol
        ) ?? .sitAndRise
    }
}

/// 功能年龄估算。
///
/// 用的是和 `BiologicalAgeEstimator` 同一套算法：每项先跟「同年龄、同生理
/// 性别」常模比出 z 分，再按证据强度加权折成年数，最后加到实际年龄上。区别
/// 只在输入——那边是可穿戴读数，这边是七项自测体能。
///
/// 两点必须说清楚：
/// 1. 下面的常模系数是按公开人群数据取的近似量级，不是我们自己拟合的。它们
///    集中在 `norm(for:age:sex:)` 一处，将来换成真实拟合结果只改那一个函数。
/// 2. 自测体能的测量误差远大于血检：握力计型号、俯卧撑判定标准、单腿站立
///    睁眼还是闭眼，都能让同一个人差出一个标准差。所以偏移封顶 ±12 岁，
///    也不给小数点后一位以外的精度。
/// 反应时间是七项里唯一手机自己就能测准的一项，所以它在 App 内测，
/// 不用用户去别处测完手抄回来。
///
/// 两条规则决定一轮测试算不算数：
/// 1. **抢跳要剔除。** 人类简单视觉反应的下限在 100–120 ms 左右，比这还快
///    的只可能是提前点的——那是猜，不是反应。留着它会把结果拉得离谱地好。
/// 2. **剔完不足三次就不出数。** 两次取平均的噪声比信号大，宁可让用户重测。
public enum ReactionTimeTrial {
    /// 抢跳门槛，毫秒。
    public static let falseStartMilliseconds: Double = 120

    /// 一轮要点几次。五次是噪声和耐心之间的常见折中。
    public static let requiredAttempts = 5

    /// 剔完抢跳后至少要剩几次才给结果。
    public static let minimumValidAttempts = 3

    public static func isFalseStart(_ milliseconds: Double) -> Bool {
        !milliseconds.isFinite || milliseconds < falseStartMilliseconds
    }

    /// 一轮的平均反应时间，毫秒。有效次数不足或输入非法时返回 nil。
    public static func average(milliseconds attempts: [Double]) -> Double? {
        let valid = attempts.filter { !isFalseStart($0) }
        guard valid.count >= minimumValidAttempts else { return nil }
        let mean = valid.reduce(0, +) / Double(valid.count)
        return (mean * 10).rounded() / 10
    }
}

public enum FunctionalAgeCalculator {
    /// 权重按与全因死亡率关联的证据强度排：握力和平衡最强，柔韧性最弱。
    public static let weights: [FunctionalTest: Double] = [
        .gripStrength: 0.24,
        .oneLegStand: 0.20,
        .pushups: 0.16,
        .reactionTime: 0.14,
        .sitAndRise: 0.12,
        .waistToHeightRatio: 0.10,
        .sitAndReach: 0.04,
    ]

    /// 1 个标准差折算多少年。刻意取得比原始回归斜率保守。
    public static let yearsPerStandardDeviation: [FunctionalTest: Double] = [
        .gripStrength: 7,
        .oneLegStand: 7,
        .pushups: 6,
        .reactionTime: 6,
        .sitAndRise: 6,
        .waistToHeightRatio: 5,
        .sitAndReach: 3,
    ]

    /// 总偏移的上限，和身体年龄取同一个值。
    public static let maximumOffsetYears: Double = 12

    /// 算法版本，写进发给模型的出处。常模或权重一改就得跟着改，否则
    /// 没法解释「同样七个数为什么算出不同的年龄」。
    public static let methodVersion = "functional-age-v1"

    /// 越大越年轻的项。腰高比和反应时间反过来。
    public static func higherIsBetter(_ test: FunctionalTest) -> Bool {
        switch test {
        case .reactionTime, .waistToHeightRatio: false
        default: true
        }
    }

    public static func calculate(
        chronologicalAge age: Int,
        sex: BiologicalSex = .unspecified,
        inputs: FunctionalAgeInputs
    ) -> Double? {
        guard (18...120).contains(age), inputs.missingTests.isEmpty else {
            return nil
        }

        var offset: Double = 0
        for test in FunctionalTest.allCases {
            guard
                let value = inputs[test],
                let weight = weights[test],
                let years = yearsPerStandardDeviation[test]
            else {
                return nil
            }
            let norm = norm(
                for: test,
                age: age,
                sex: sex,
                sitAndRise: inputs.sitAndRiseProtocol
            )
            let raw = (value - norm.mean) / norm.standardDeviation
            let favorableZ = BiologicalAgeEstimator.clampZ(
                higherIsBetter(test) ? raw : -raw
            )
            offset -= favorableZ * years * weight
        }

        offset = min(max(offset, -maximumOffsetYears), maximumOffsetYears)
        let estimate = min(max(Double(age) + offset, 18), 100)
        return (estimate * 10).rounded() / 10
    }

    /// 单项相对同龄常模的偏移年数，正数为「老于同龄」。详情页逐项显示用。
    public static func impactYears(
        for test: FunctionalTest,
        value: Double,
        age: Int,
        sex: BiologicalSex,
        sitAndRise protocolChoice: SitAndRiseProtocol = .sitAndRise
    ) -> Double? {
        guard
            let weight = weights[test],
            let years = yearsPerStandardDeviation[test]
        else {
            return nil
        }
        let norm = norm(for: test, age: age, sex: sex, sitAndRise: protocolChoice)
        let raw = (value - norm.mean) / norm.standardDeviation
        let favorableZ = BiologicalAgeEstimator.clampZ(
            higherIsBetter(test) ? raw : -raw
        )
        return ((-favorableZ * years * weight) * 10).rounded() / 10
    }

    // MARK: - 有出处的常模

    /// 握力常模：iGRIPS 2025 国际成人握力常模（n≈240 万，液压握力计坐姿测，
    /// 取两手多次里最高的一次）的中位数与四分位。
    ///
    /// 存中位数和 IQR 而不是均值和标准差：分位数是原文直接给的，SD 由
    /// `IQR / 1.349` 反推——比自己拟合一条直线诚实得多。之前那版线性近似在
    /// 40 岁以上碰巧很接近，但在 20 岁出头能差 7 kg（把年轻人一律说成偏弱）。
    ///
    /// 每行是「年龄段中点、男中位数、男 SD、女中位数、女 SD」。
    static let gripStrengthPercentiles: [(age: Double, male: (Double, Double), female: (Double, Double))] = [
        (22, (48.0, 9.3), (28.6, 5.7)),
        (27, (49.3, 8.8), (29.4, 6.1)),
        (32, (49.7, 9.1), (29.7, 6.5)),
        (37, (49.5, 9.6), (29.7, 6.8)),
        (42, (48.8, 10.0), (29.4, 6.9)),
        (47, (47.6, 10.3), (28.9, 7.0)),
        (52, (46.2, 10.5), (28.2, 7.0)),
        (57, (44.4, 10.6), (27.3, 6.9)),
        (62, (42.4, 10.6), (26.2, 6.8)),
        (67, (40.1, 10.5), (25.0, 6.5)),
        (72, (37.7, 10.2), (23.6, 6.4)),
        (77, (35.1, 10.0), (22.1, 6.2)),
        (82, (32.3, 9.7), (20.4, 5.9)),
        (87, (29.4, 9.4), (18.6, 5.6)),
    ]

    public static func gripStrengthNorm(age: Int, sex: BiologicalSex) -> BiologicalAgeEstimator.Norm {
        let years = Double(age)
        func pick(_ row: (age: Double, male: (Double, Double), female: (Double, Double))) -> (Double, Double) {
            switch sex {
            case .male: row.male
            case .female: row.female
            // 没填生理性别时取两性中点。握力的男女差距大到不能装作没有，
            // 但也不该替用户猜一个。
            case .unspecified: ((row.male.0 + row.female.0) / 2, (row.male.1 + row.female.1) / 2)
            }
        }
        let table = gripStrengthPercentiles
        guard let first = table.first, let last = table.last else {
            return .init(mean: 40, standardDeviation: 9)
        }
        // 表外一律夹住，不外推：20 岁以下和 90 岁以上没有这份数据。
        if years <= first.age {
            let value = pick(first)
            return .init(mean: value.0, standardDeviation: value.1)
        }
        if years >= last.age {
            let value = pick(last)
            return .init(mean: value.0, standardDeviation: value.1)
        }
        for (lower, upper) in zip(table, table.dropFirst()) where years <= upper.age {
            let span = upper.age - lower.age
            let t = span > 0 ? (years - lower.age) / span : 0
            let low = pick(lower)
            let high = pick(upper)
            return .init(
                mean: low.0 + (high.0 - low.0) * t,
                standardDeviation: low.1 + (high.1 - low.1) * t
            )
        }
        let value = pick(last)
        return .init(mean: value.0, standardDeviation: value.1)
    }

    /// 腰高比不按人群均值比，按健康阈值比。
    ///
    /// 美国成人的腰高比均值已经在 0.58 上下——拿人群均值当常模，等于告诉一个
    /// 0.52 的人「你比同龄人好得多」，而 0.52 本身已经越过了公认的 0.5 线。
    /// 所以这一项的参照是 NICE 2022 / Ashwell 的阈值：0.5 以下算健康，0.6 以上
    /// 算高风险。标准差取 0.05，正好让 0.6 落在 2 个标准差外。
    ///
    /// 也因此这一项不带年龄项：年纪大了腰更粗是事实，但不是标准。
    public static let waistToHeightNorm = BiologicalAgeEstimator.Norm(
        mean: 0.50,
        standardDeviation: 0.05
    )

    /// 俯卧撑常模：ACSM 分档表的「average」一档取中点当中位数。
    ///
    /// 两条必须说清楚的：
    /// 1. 分档不是分位数，标准差是按各档跨度估的，比握力那张表软。
    /// 2. ACSM 的女性一档用的是**跪姿俯卧撑**。我们的说明写的是标准俯卧撑，
    ///    所以女性按标准姿势测出来的数会系统性偏低——这一点写进了出处文案，
    ///    没有偷偷替用户换算。
    static let pushupBands: [(age: Double, male: Double, female: Double)] = [
        (24, 26.5, 19.5),
        (34, 22.0, 17.5),
        (44, 18.0, 13.5),
        (54, 15.0, 11.5),
        (64, 13.5, 8.0),
    ]

    public static func pushupNorm(age: Int, sex: BiologicalSex) -> BiologicalAgeEstimator.Norm {
        func pick(_ row: (age: Double, male: Double, female: Double)) -> Double {
            switch sex {
            case .male: row.male
            case .female: row.female
            case .unspecified: (row.male + row.female) / 2
            }
        }
        let mean = interpolate(Double(age), in: pushupBands.map { ($0.age, pick($0)) })
        return .init(
            mean: max(mean, 3),
            standardDeviation: sex == .female ? 8 : 10
        )
    }

    /// 闭眼单腿站立常模：Springer 等 2007（n=549，18–99 岁）。
    ///
    /// 之前那条曲线把 30 岁的均值放在 30 秒，比原文的 18–39 岁均值 13.1 秒
    /// 高出一倍多——等于把绝大多数人判成「平衡差」。现在锚在 13.1 秒，
    /// 往后按原文报告的随年龄下降形状衰减。
    ///
    /// 原文分性别没有显著差异，所以这一项不分性别。40 岁以后的逐段均值我们
    /// 手上只有二手转述且互相矛盾，所以那一段仍是按衰减外推的，出处文案里
    /// 说明了这一点。
    public static func oneLegStandNorm(age: Int) -> BiologicalAgeEstimator.Norm {
        let years = Double(min(max(age, 18), 95))
        let mean = max(13.1 * exp(-0.045 * (years - 30)), 1.5)
        return .init(mean: mean, standardDeviation: max(mean * 0.6, 2))
    }

    /// 30 秒椅子起立常模：Rikli & Jones 老年体适能测试（n=7183，60–94 岁）
    /// 的中位数与四分位。
    ///
    /// 原表只到 60 岁往上。60 岁以下没有这份数据，按 60–64 岁那一档往年轻端
    /// 平缓外推（每年 +0.1 次），出处文案里注明。
    static let chairStandBands: [(age: Double, male: (Double, Double), female: (Double, Double))] = [
        (62, (16, 3.7), (15, 3.7)),
        (67, (15, 4.4), (14, 3.7)),
        (72, (14, 3.7), (13, 4.4)),
        (77, (14, 4.4), (12, 3.7)),
        (82, (12, 3.7), (11, 3.7)),
        (87, (11, 4.4), (10, 3.7)),
        (92, (10, 3.7), (8, 5.2)),
    ]

    public static func chairStandNorm(age: Int, sex: BiologicalSex) -> BiologicalAgeEstimator.Norm {
        func pick(_ row: (age: Double, male: (Double, Double), female: (Double, Double))) -> (Double, Double) {
            switch sex {
            case .male: row.male
            case .female: row.female
            case .unspecified: ((row.male.0 + row.female.0) / 2, (row.male.1 + row.female.1) / 2)
            }
        }
        guard let first = chairStandBands.first else {
            return .init(mean: 15, standardDeviation: 4)
        }
        let years = Double(age)
        if years < first.age {
            let anchor = pick(first)
            // 往年轻端平缓外推，封顶 22 次——再高就是在拿老年常模想象年轻人。
            return .init(
                mean: min(anchor.0 + (first.age - years) * 0.1, 22),
                standardDeviation: anchor.1
            )
        }
        let means = chairStandBands.map { ($0.age, pick($0).0) }
        let deviations = chairStandBands.map { ($0.age, pick($0).1) }
        return .init(
            mean: interpolate(years, in: means),
            standardDeviation: interpolate(years, in: deviations)
        )
    }

    /// 分段线性插值，表外夹住。查表常模都走它。
    static func interpolate(_ x: Double, in table: [(Double, Double)]) -> Double {
        guard let first = table.first, let last = table.last else { return 0 }
        if x <= first.0 { return first.1 }
        if x >= last.0 { return last.1 }
        for (lower, upper) in zip(table, table.dropFirst()) where x <= upper.0 {
            let span = upper.0 - lower.0
            let t = span > 0 ? (x - lower.0) / span : 0
            return lower.1 + (upper.1 - lower.1) * t
        }
        return last.1
    }

    /// 这一项的参照是哪来的。界面上逐项显示，用户才知道哪些数有出处、
    /// 哪些还是近似量级。
    public static func normSource(
        for test: FunctionalTest,
        sitAndRise protocolChoice: SitAndRiseProtocol = .sitAndRise
    ) -> String {
        switch test {
        case .gripStrength: L("functionalAge.normSource.grip")
        case .waistToHeightRatio: L("functionalAge.normSource.waistToHeight")
        case .pushups: L("functionalAge.normSource.pushups")
        case .oneLegStand: L("functionalAge.normSource.oneLegStand")
        case .sitAndRise:
            protocolChoice == .chairStand
                ? L("functionalAge.normSource.chairStand")
                : L("functionalAge.normSource.approximate")
        default: L("functionalAge.normSource.approximate")
        }
    }

    // MARK: - 常模

    public static func norm(
        for test: FunctionalTest,
        age: Int,
        sex: BiologicalSex,
        sitAndRise protocolChoice: SitAndRiseProtocol = .sitAndRise
    ) -> BiologicalAgeEstimator.Norm {
        let years = Double(min(max(age, 18), 90))
        switch test {
        // 俯卧撑查 ACSM 分档表，见 `pushupNorm`。
        case .pushups:
            return pushupNorm(age: age, sex: sex)

        // 握力有真常模，不用线性近似：查 iGRIPS 表。
        case .gripStrength:
            return gripStrengthNorm(age: age, sex: sex)

        // 简单视觉反应时（ms），越小越好。25 岁后每年慢约 1.8 ms。
        case .reactionTime:
            return .init(mean: 225 + 1.8 * years, standardDeviation: 45)

        // 闭眼单腿站立，锚在 Springer 2007，见 `oneLegStandNorm`。
        case .oneLegStand:
            return oneLegStandNorm(age: age)

        // 下肢起身能力，两套测法各有各的常模，不能共用一条曲线。
        case .sitAndRise:
            switch protocolChoice {
            // 坐地起立测试（SRT，满分 10 分）。
            case .sitAndRise:
                return .init(
                    mean: min(max(10.8 - 0.06 * years, 4), 9.6),
                    standardDeviation: 1.8
                )
            // 30 秒椅子起立，查 Rikli & Jones 表，见 `chairStandNorm`。
            case .chairStand:
                return chairStandNorm(age: age, sex: sex)
            }

        // 坐位体前屈，以脚尖为 0 的厘米数（够不到为负）。
        case .sitAndReach:
            return switch sex {
            case .male: .init(mean: 3.4 - 0.08 * years, standardDeviation: 9)
            case .female: .init(mean: 8.4 - 0.08 * years, standardDeviation: 8)
            case .unspecified: .init(mean: 5.9 - 0.08 * years, standardDeviation: 8.5)
            }

        // 腰高比不按人群均值走，见 `waistToHeightNorm` 的说明。
        case .waistToHeightRatio:
            return waistToHeightNorm
        }
    }
}
