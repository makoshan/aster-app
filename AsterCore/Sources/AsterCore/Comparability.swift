import Foundation

/// 「这两个数能不能比？」
///
/// 这是本项目唯一回答这个问题的地方。以前答案散在各处——
/// `comparableHRVValues` 里一个 `==`、`RecoveryBaseline.make(matchingHRVMethod:)`
/// 里一个参数、导出里一句注释——每加一个来源就要记得三处都改一遍，
/// 迟早漏一处。
///
/// **刻意不做的事：不选赢家。** 没有参考标准时宣称哪个设备是真相是伪科学。
/// 能诚实做到的只有三件：分离（不可比的各算各的）、解释（差异来自口径/
/// 设备哪一层）、停止错误比较（拒绝把 SDNN 画进 RMSSD 的趋势线）。
///
/// v1 只覆盖 HRV。步数（系统综述：设备间差 3%–15%）、睡眠分期
/// （2025 年六设备 PSG 对照：一致性仅 fair–moderate）的规则连同它们的
/// 文献验收一起后置——那两篇证据不服务 HRV 规则，不拿来充数。
public enum Comparability {
    public enum Verdict: Equatable, Sendable {
        case comparable
        /// 可比但要谨慎：基线分开学，别把两段直接接成一条线。
        case comparableWithCaution(reason: Reason)
        case incomparable(reason: Reason)

        public var allowsSharedBaseline: Bool {
            self == .comparable
        }
    }

    /// 每条裁决自带出处。规则表是数据不是代码——将来从文献增补时，
    /// 增的是这里的条目，不是散在各处的 if。
    public enum Reason: String, Equatable, Sendable, CaseIterable {
        /// RMSSD 与 SDNN 是两个统计量，不是同一个量的两种精度。
        /// 出处：统计量定义 + Oura 把 RMSSD 存成 SDNN 的真实事故
        /// （数值对、标签错，下游全盘接受）。
        case differentStatistic
        /// 同一统计量、不同来源。采样窗口、伪影过滤和取代表值的口径各家
        /// 不同，数值有系统性偏移；没有重叠佩戴校准就不能断言等价。
        /// 出处：`hrv-source-change`（见下方 citation）。
        case differentSource
        /// 口径未知。宁可没有基线，也不拿一个不知道是什么的数去比。
        case unknownMethod
        /// 换了实验室。参考区间由各家自己按本地人群与仪器建立，校准也各自
        /// 维护；同一份血送两家，结果本来就不保证落在同一条基线上。
        case differentFacility
        /// 检验方法学不同。这是化验值里的 RMSSD-vs-SDNN：肌酐苦味酸法与
        /// 酶法系统性差一截，碱性磷酸酶 IFCC 法与 King 法几乎差一倍——
        /// 数值都"对"，只是不是同一个量。
        case differentAssayMethod
        /// 方法学没记下来。报告上通常印着，但没人抄进来。
        case unknownAssayMethod

        /// 出处标识。审计时按它回查规则依据，不靠记忆。
        public var citation: String {
            switch self {
            case .differentStatistic: "rmssd-vs-sdnn-definition; incident:oura-method-mislabel"
            case .differentSource: "hrv-source-change:no-overlap-calibration"
            case .unknownMethod: "contract:method-in-concept-name"
            case .differentFacility: "lab-change:local-reference-interval-and-calibration"
            case .differentAssayMethod: "creatinine:jaffe-vs-enzymatic; alp:ifcc-vs-king"
            case .unknownAssayMethod: "lab:assay-method-unrecorded"
            }
        }
    }

    /// 两条 HRV 观测能不能比。
    public static func verdict(
        _ a: HRVObservation,
        _ b: HRVObservation
    ) -> Verdict {
        guard a.method == b.method else {
            return .incomparable(reason: .differentStatistic)
        }
        guard a.source == b.source else {
            return .comparableWithCaution(reason: .differentSource)
        }
        return .comparable
    }

    /// 跨日比较用的口径判定。`nil` 是「口径未知」，不是通配符。
    public static func verdict(
        _ a: HRVMeasurementMethod?,
        _ b: HRVMeasurementMethod?
    ) -> Verdict {
        guard let a, let b else { return .incomparable(reason: .unknownMethod) }
        return a == b
            ? .comparable
            : .incomparable(reason: .differentStatistic)
    }

    /// 取基线时用：一端是观测，另一端是「这次要什么」。
    ///
    /// `source` 传 nil 表示**来源未知**——那时退回只按口径判，因为旧档只有
    /// 兼容投影、根本没记来源。这不是通配符：它说的是"这条历史没有来源可比"，
    /// 不是"任何来源都行"。加了来源参数就把旧档一并判死，等于升级一次 App
    /// 把所有人的基线清零。
    public static func verdict(
        _ observation: HRVObservation,
        matching method: HRVMeasurementMethod?,
        source: String?
    ) -> Verdict {
        guard let method else { return .incomparable(reason: .unknownMethod) }
        guard observation.method == method else {
            return .incomparable(reason: .differentStatistic)
        }
        guard let source else { return .comparable }
        return observation.source == source
            ? .comparable
            : .comparableWithCaution(reason: .differentSource)
    }

    /// 两份报告里的同一项能不能比。
    ///
    /// 判定顺序是刻意的：**方法学先于实验室**。方法学不同就是不同的量，
    /// 哪怕出自同一家也不能接成一条线；方法学相同而换了实验室，是可比但
    /// 要谨慎——校准与本地参考区间仍各自维护。
    ///
    /// 方法学缺失时不一刀切判死：同一家实验室在两次之间通常不换方法，
    /// 给 caution 并说明理由；换了家又没记方法学，那就真的什么都不知道，
    /// 判 incomparable。这条和 HRV 那边"旧档没有来源"的处理是同一个道理——
    /// fail-closed 但不追溯清零。
    public static func verdict(
        _ a: LabResult,
        in facilityA: String?,
        _ b: LabResult,
        in facilityB: String?
    ) -> Verdict {
        let sameFacility = facilityA != nil && facilityA == facilityB
        switch (a.method, b.method) {
        case let (methodA?, methodB?):
            guard methodA == methodB else {
                return .incomparable(reason: .differentAssayMethod)
            }
            return sameFacility
                ? .comparable
                : .comparableWithCaution(reason: .differentFacility)
        default:
            return sameFacility
                ? .comparableWithCaution(reason: .unknownAssayMethod)
                : .incomparable(reason: .unknownAssayMethod)
        }
    }

    /// 把一天里的多条观测按「能不能比」分轨。同轨内可以互相比较，
    /// 跨轨的各算各的——这是同日多源解释卡的数据形状。
    ///
    /// 轨的键是 `method`：同口径不同来源仍在一条轨里（判定是 caution
    /// 不是 incomparable），但基线要分开学，那是 `RecoveryBaseline` 的事。
    public static func tracks(
        _ observations: [HRVObservation]
    ) -> [(method: HRVMeasurementMethod, observations: [HRVObservation])] {
        var byMethod: [HRVMeasurementMethod: [HRVObservation]] = [:]
        for observation in observations {
            byMethod[observation.method, default: []].append(observation)
        }
        return byMethod
            .map { (method: $0.key, observations: HRVObservation.sorted($0.value)) }
            .sorted { $0.method.rawValue < $1.method.rawValue }
    }
}
