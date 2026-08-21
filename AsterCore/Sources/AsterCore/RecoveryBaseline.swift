import Foundation

/// 恢复分的四个档位。
///
/// 名称对齐 Google Health / Fitbit 的准备状态，从官方 App 迁过来的人
/// 不用重新学一套词。
public enum RecoveryLevel: String, CaseIterable, Codable, Equatable, Sendable {
    case low
    case fair
    case good
    case excellent

    public init(score: Int) {
        switch min(max(score, 0), 100) {
        case 85...100: self = .excellent
        case 65..<85: self = .good
        case 35..<65: self = .fair
        default: self = .low
        }
    }

    public var title: String {
        L(titleKey)
    }

    /// 给 `RecoverySnapshot.statusKey` 用：状态写盘存 key，展示时再翻译。
    public var titleKey: String {
        "recovery.level.\(rawValue).title"
    }
}

/// 个人基线算法的身份。派生值没有算法版本就无法跨时间信任——
/// 与 `RecoveryAlgorithm` 同一条纪律。
public enum PersonalBaselineAlgorithm {
    public static let id = "aster-personal-baseline"
    public static let version = 2
}

/// 三项在总分里的权重。
///
/// **没有任何厂商公开过经同行评审验证的合成权重**——WHOOP、Oura、Garmin
/// 都没有。所以这组数字不是「科学正确」，是「有方向依据且可调」：
///
/// - HRV 最高：副交感活性是训练适应/恢复被研究得最多的单一标记
///   （Plews & Buchheit 2013, PubMed 23852425）。
/// - 静息心率次之：与 HRV 相关但采样更密、噪声更小，是同一生理轴上更稳的读数。
///   文献共识的过度训练强信号是「比 3 周基线高 5 bpm」。
/// - 睡眠时长最低：它是行为输入，不是身体对负荷的生理应答；而且时长本身
///   只是睡眠质量的粗代理。
///
/// 比例取自 Goose recovery v0 的 hrv:rhr:sleep = 0.35:0.20:0.15 归一化。
/// 之所以照搬一个同样未经验证的分配：方向（HRV > RHR > 睡眠）与文献一致，
/// 而具体数值在缺乏金标准时**只能靠校准修**，不能靠推导定。所以它们必须
/// 是这里可以一眼看见、一行改掉的常量，而不是散在打分逻辑里的字面量。
///
/// 缺项时按剩余权重重新归一化，见 `recoveryAssessment`。
public enum RecoveryWeight {
    public static let hrv = 0.50
    public static let restingHeartRate = 0.30
    public static let sleep = 0.20

    /// 按指标取权重。新增指标时这里必须有一条，否则它拿不到权重。
    public static func of(_ kind: MetricKind) -> Double {
        switch kind {
        case .hrv: hrv
        case .restingHeartRate: restingHeartRate
        case .sleep: sleep
        default: 0
        }
    }
}

/// 恢复分的个人基线。
///
/// 原来的换算是固定人群区间——HRV 20–80 毫秒线性映射到 0–100。对一个
/// HRV 常年 35 毫秒的人，这套算法永远只给 25 分，而 35 正是他的正常值。
/// 分数于是变成了「你的 HRV 绝对值高不高」，不是「你今天比平时怎么样」，
/// 后者才是这个数字唯一有用的读法。
///
/// 改成和本人近 28 天的稳健基线比。用 MAD 而不是标准差的理由与
/// `DailyLoadEstimator` 相同：HRV 是稀疏单点采样，一次异常读数不该
/// 同时污染中心和当天判定。
public struct RecoveryBaseline: Equatable, Sendable {
    /// 基线回看多少天。
    ///
    /// 从 14 拉到 28：14 天的中位数太容易被一次出差、一场感冒、一个训练周
    /// 整段带偏——那时「你平时的样子」跟着漂，偏离就无从谈起。运动 HRV 监测
    /// 用的是 60–90 天的赛季块，但那是给赛季分期看的；对普通人，
    /// 换季、作息变动、生病都在一个月的尺度上，60 天钝得跟不上。
    ///
    /// 28 天没有文献直接背书，是这两头之间的产品权衡：比 14 稳一倍，
    /// 仍能在一个月内跟上真实变化。`minimumDays` 保持 3，所以冷启动不变——
    /// 拉长的是上限，不是门槛。
    public static let windowDays = 28
    /// 少于这个天数不敢称之为基线，退回固定人群区间。
    public static let minimumDays = 3
    /// 少于这个天数的基线仍然拿来打分，但要点亮 `.shortBaseline`。
    ///
    /// 3 天够算出一个中位数，不够让人信它。运动 HRV 监测的惯例是按周块
    /// 统计（Plews & Buchheit 2013 给的下限是每周至少 3 个有效点），
    /// 7 天是「这个人的常态」开始站得住的地方。
    public static let trustedBaselineDays = 7
    /// 正好落在自己基线中位数上对应的分数。
    ///
    /// 取 55 而不是满分：站在自己的常规范围内是「一般」，不是「优」。
    /// Google 那句「分数为中等表示 HRV、睡眠和 RHR 均处于个人常规范围内」
    /// 说的就是这件事，截图里那个 55 分也正是这么来的。
    public static let centerScore = 55.0
    /// 偏离一个自身波动单位（归一化 MAD）折算多少分。
    ///
    /// 18 分意味着比平时好一个波动单位是 73（良好），差一个是 37（一般偏低），
    /// 差两个是 19（低）。
    public static let scorePerRobustZ = 18.0
    /// 睡眠的上行封顶。睡得比平时多不是恢复得更好，多半是在补觉；
    /// 让它无限加分会把熬夜后的补眠日算成状态最佳的一天。
    public static let sleepUpsideCapInRobustZ = 1.0

    /// 静息心率高出基线多少 bpm 算「明显升高」。
    ///
    /// 文献共识的过度训练/患病信号是比 3 周基线高 5 bpm。这里不拿它去改分
    /// ——robustZ 已经在按这个人自己的波动折算了——只用它点亮一面旗，
    /// 让解释文案和置信度知道「这一天的身体状态本身有话说」。
    public static let restingHeartRateElevatedBPM = 5.0

    /// HRV 连续走低的判定：单日要低于基线几个自身波动单位。
    ///
    /// 比 `DailyLoadEstimator` 那道 2.0 松，因为这里有第二道关——必须连着
    /// `hrvDeclineConsecutiveDays` 天都够低。单日 HRV 噪声大，一天的 1 个
    /// MAD 是噪声；连着两天的 1 个 MAD 不是。运动监测里「值得注意的变化」
    /// 下限通常取 0.5–1.0 个自身波动，这里取上界。
    ///
    /// 1 个波动单位换算成分数正好是 18 分，也就是从「一般」滑到「一般偏低」
    /// 的量级——旗亮起来的时候，分数上确实看得见。
    public static let hrvDeclineRobustZ = -1.0
    /// 连续几天够低才点旗。两天：一天是抖动，两天是趋势。
    public static let hrvDeclineConsecutiveDays = 2


    public let hrv: RobustBaseline?
    /// HRV 基线里的每个样本是否都来自同一个来源。
    ///
    /// 旧档没有观测、也就没有来源可比。它们仍然进基线（否则升级一次 App
    /// 就把所有人的基线清零），但那时这里必须是 false——导出时照实写进
    /// `baseline.source_matched`。把它说成 true，是这个项目最不该犯的错。
    public let hrvSourceMatched: Bool
    public let restingHeartRate: RobustBaseline?
    public let sleepMinutes: RobustBaseline?
    /// 参与基线的天数，取三项里最多的那个。界面用它说明「还在学你的节律」。
    public let dayCount: Int
    /// 紧挨着被打分那天之前的几条同口径 HRV，对数尺度，未平滑。
    ///
    /// **只服务于 `.hrvDecliningMultiDay` 这面旗，不参与打分。** 这条线是
    /// 刻意划的：多日趋势拿来提示，不拿来改今天的分数——否则「今天」这个
    /// 词就不成立了。恢复分回答「今天怎么样」，旗回答「这是不是连着几天了」。
    public let recentHRVBaselineValues: [Double]

    /// HRV 基线换算回毫秒。
    ///
    /// `hrv.center` 是 ln(ms)——对数尺度只服务于 `robustZ`。任何要显示给人看、
    /// 或者写进导出契约的地方都必须走这里：一个标着 `"unit": "ms"` 的字段里
    /// 装着 4.04，比没有这个字段更糟。
    ///
    /// 取一位小数：`exp(log(57))` 是 57.00000000000001，而 AHDS 导出是逐字节
    /// 确定性比对的，往返误差会直接漏进对外契约。HRV 读数本身是整数，中位数
    /// 最多带个 .5，一位小数没有丢掉任何真实精度。
    public var hrvMilliseconds: Double? {
        hrv.map { (exp($0.center) * 10).rounded() / 10 }
    }

    public static let empty = RecoveryBaseline(
        hrv: nil,
        restingHeartRate: nil,
        sleepMinutes: nil,
        dayCount: 0
    )

    public init(
        hrv: RobustBaseline?,
        restingHeartRate: RobustBaseline?,
        sleepMinutes: RobustBaseline?,
        dayCount: Int,
        hrvSourceMatched: Bool = false,
        recentHRVBaselineValues: [Double] = []
    ) {
        self.hrv = hrv
        self.restingHeartRate = restingHeartRate
        self.sleepMinutes = sleepMinutes
        self.dayCount = max(0, dayCount)
        self.hrvSourceMatched = hrvSourceMatched
        // 只留够判定连续性的那几条，多存无用。
        self.recentHRVBaselineValues = Array(
            recentHRVBaselineValues.suffix(max(0, Self.hrvDeclineConsecutiveDays - 1))
        )
    }

    /// 从历史里取基线。
    ///
    /// `excluding` 是正在被打分的那一天——它必须被排除，否则今天的读数
    /// 会进入自己的基线，把偏离往零的方向拉，越异常的一天被稀释得越多。
    ///
    /// `matchingHRVMethod` 是今天那条 HRV 的口径：基线只收同口径的历史，
    /// 口径未知（nil）时 HRV 基线为空。默认 nil 是刻意的 fail-closed——
    /// 忘了传的调用方最多失去 HRV 基线，不可能混算。
    ///
    /// `matchingHRVSource` 是今天那条 HRV 的来源。传 nil 表示来源未知——
    /// 那时只按口径过滤，旧档因此不会因为多了这个参数就被清零。传了来源，
    /// 就按 T4 的规则表办：同口径换来源不延续基线，重新学。
    public static func make(
        history: [DailyHealthRecord],
        excluding day: Date? = nil,
        calendar: Calendar = .autoupdatingCurrent,
        matchingHRVMethod: HRVMeasurementMethod? = nil,
        matchingHRVSource: String? = nil
    ) -> RecoveryBaseline {
        let window = history
            .filter { record in
                guard let day else { return true }
                return !calendar.isDate(record.date, inSameDayAs: day)
            }
            .sorted { $0.date < $1.date }
            .suffix(windowDays)

        func baseline(_ values: [Double]) -> RobustBaseline? {
            guard values.count >= minimumDays else { return nil }
            return RobustBaseline(values: values)
        }

        let hrvValues = DailyHealthRecord.comparableHRVValues(
            in: window,
            matching: matchingHRVMethod,
            source: matchingHRVSource
        ).compactMap { hrvBaselineValue(Double($0)) }
        let rhrValues = window.compactMap(\.restingHeartRate).map(Double.init)
        let sleepValues = window.compactMap(\.sleepMinutes)
            .filter { $0 > 0 }
            .map(Double.init)

        // 只要有一条是靠「旧档没有观测」回退进来的，来源就不算一致。
        let usedLegacyFallback = window.contains { record in
            record.hrvObservations.isEmpty
                && record.hrvMilliseconds != nil
                && Comparability.verdict(record.hrvMethod, matchingHRVMethod)
                    .allowsSharedBaseline
        }

        return RecoveryBaseline(
            hrv: baseline(hrvValues),
            restingHeartRate: baseline(rhrValues),
            sleepMinutes: baseline(sleepValues),
            dayCount: max(hrvValues.count, max(rhrValues.count, sleepValues.count)),
            hrvSourceMatched: matchingHRVSource != nil && !usedLegacyFallback,
            // `window` 按日期升序，末尾就是紧挨着被打分那天之前的读数。
            recentHRVBaselineValues: hrvValues
        )
    }

    /// HRV 进基线前的变换：取自然对数。
    ///
    /// RMSSD 和 SDNN 的分布都明显右偏——同一个人偶尔一条特别高的读数很常见，
    /// 特别低的却受生理下限约束。在原始尺度上，「比平时高 15 ms」和
    /// 「比平时低 15 ms」不是对称的两件事，但 `robustZ` 会当成对称的。
    /// 取对数把它压成近似正态，偏离才对得起「几个自身波动单位」这个读法。
    /// 这是运动 HRV 监测的通行做法（lnRMSSD，Plews & Buchheit 2013）。
    ///
    /// 只对 HRV 做。静息心率和睡眠时长在人的日常范围内近似对称，取对数
    /// 只会让解释变难，换不到分布上的好处。
    ///
    /// 变换只活在基线内部：`hrvScore` 负责把当日读数也送进同一个空间，
    /// 界面上显示的仍然是原始毫秒数。非正数没有对数，返回 nil——
    /// 那条读数不进基线，而不是被悄悄改成 1 ms。
    public static func hrvBaselineValue(_ milliseconds: Double) -> Double? {
        guard milliseconds > 0, milliseconds.isFinite else { return nil }
        return log(milliseconds)
    }

    /// HRV 专用打分：内部完成对数变换，调用方传原始毫秒数。
    ///
    /// 单独开一个口子是因为 `hrv` 基线存的是对数值。若让调用方自己记得
    /// 「这一项要先取 log 再传」，迟早有人直接传毫秒——那时不会报错，
    /// 只会安静地算出一个错的分数。AHDS 导出就踩过这个坑。
    public static func hrvScore(
        _ milliseconds: Double,
        against baseline: RobustBaseline?
    ) -> Int? {
        guard let value = hrvBaselineValue(milliseconds) else { return nil }
        return score(value, against: baseline, higherIsBetter: true)
    }

    /// HRV 是不是连着几天都明显低于基线。
    ///
    /// 判定完全独立于打分：分数只看今天，这里只看趋势。两者用同一条基线、
    /// 同一个对数尺度，但谁也不改谁。
    ///
    /// 历史不足（`recent` 条数不够）或基线读数恒定（`robustZ` 为 nil）时
    /// 一律不点旗——没有波动可参照就没有「走低」可言，宁可不说。
    public static func isHRVDeclining(
        today milliseconds: Double,
        recent: [Double],
        against baseline: RobustBaseline
    ) -> Bool {
        guard let todayValue = hrvBaselineValue(milliseconds) else { return false }
        let priorDays = max(0, hrvDeclineConsecutiveDays - 1)
        let prior = recent.suffix(priorDays)
        guard prior.count == priorDays else { return false }
        return ([todayValue] + prior).allSatisfy { value in
            guard let z = baseline.robustZ(value) else { return false }
            return z <= hrvDeclineRobustZ
        }
    }

    /// 把「偏离自身基线多少」折算成 0–100。
    ///
    /// 基线读数完全一致时 `robustZ` 无从计算（scale 为 0），返回 nil，
    /// 调用方退回固定区间——这比拿一个凭空的 55 分糊过去诚实。
    public static func score(
        _ value: Double,
        against baseline: RobustBaseline?,
        higherIsBetter: Bool,
        upsideCapInRobustZ: Double? = nil
    ) -> Int? {
        guard let baseline, let z = baseline.robustZ(value) else { return nil }
        var directed = higherIsBetter ? z : -z
        if let upsideCapInRobustZ {
            directed = min(directed, upsideCapInRobustZ)
        }
        let raw = centerScore + directed * scorePerRobustZ
        return Int(min(max(raw, 0), 100).rounded())
    }
}
