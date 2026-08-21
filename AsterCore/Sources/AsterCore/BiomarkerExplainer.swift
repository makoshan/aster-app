import Foundation

/// 一个因素把指标往哪边推。`distorts` 单列，因为脱水抬高的白蛋白和
/// 肝脏合成增加抬高的白蛋白不是一回事——前者是这次抽血不作数，
/// 后者才是身体变了。混在 raises 里说，用户会把假象当成好转。
public enum InfluenceDirection: String, Codable, Equatable, Sendable {
    case raises
    case lowers
    case distorts

    public var symbol: String {
        switch self {
        case .raises: "arrow.up"
        case .lowers: "arrow.down"
        case .distorts: "exclamationmark.triangle"
        }
    }
}

/// 影响某个化验指标的一个因素。
///
/// 纪律（和 Comparability 规则同一条）：**只陈述因素与方向，每条标依据强度**。
/// 不写剂量、不写产品、不写"你应该"，也不读用户当前的值——因此同一个
/// 指标对所有人显示同一份内容。这样它是机制说明，不是针对个人的建议，
/// 「医疗诊断、补剂、处方」那条红线没有被碰。
public struct BiomarkerInfluence: Identifiable, Equatable, Sendable {
    public let id: String
    public let direction: InfluenceDirection
    public let evidence: MetricEvidenceStrength

    public init(
        id: String,
        direction: InfluenceDirection,
        evidence: MetricEvidenceStrength
    ) {
        self.id = id
        self.direction = direction
        self.evidence = evidence
    }

    public func text(for biomarker: PhenoAgeBiomarker) -> String {
        L("biomarker.\(biomarker.rawValue).influence.\(id)")
    }

    /// 设备指标（睡眠、HRV、静息心率、步数、恢复分）共用同一个结构：
    /// "什么会让它变化" 在两类指标上是同一个问题，没必要两套类型。
    public func text(for topic: MetricTopic) -> String {
        L("metricTopic.\(topic.rawValue).influence.\(id)")
    }
}

public extension PhenoAgeBiomarker {
    /// 这一项在 Levine 2018 方程里的系数（按方程原文的单位：肌酐 μmol/L、
    /// 葡萄糖 mmol/L、白蛋白 g/L、ALP U/L、WBC ×10⁹/L、CRP 取 ln）。
    /// 公开、确定，可以显示给用户——但只能显示数值与正负，**不能排序**，
    /// 理由见下面 `raisesPhenoAgeWhenHigher`。
    var phenoAgeCoefficient: Double {
        switch self {
        case .albumin: -0.0336
        case .creatinine: 0.0095
        case .glucose: 0.1953
        case .cReactiveProtein: 0.0954
        case .lymphocytePercentage: -0.0120
        case .meanCellVolume: 0.0268
        case .redCellDistributionWidth: 0.3306
        case .alkalinePhosphatase: 0.00188
        case .whiteBloodCellCount: 0.0554
        }
    }

    /// 系数是正是负。**只暴露方向，不暴露排序**——九项系数量纲互不相同
    /// （μmol/L、mmol/L、g/L、U/L…），原始系数横向比大小是无意义的：
    /// 肌酐按 mg/dL 表达即 0.0095 × 88.4 ≈ 0.84，反超 RDW 的 0.3306。
    /// 早先这里有个 `phenoAgeWeightShare`（|系数| 占九项之和的比例），
    /// 它把量纲差异当成了重要性差异，是错的，已删。真要排序得先按各项
    /// 人群标准差折算，而那需要一份外部人群数据集——不在本地做。
    var raisesPhenoAgeWhenHigher: Bool { phenoAgeCoefficient > 0 }

    /// 释义是否已经写好。没写好的项不显示空壳标题——缺失就是缺失。
    var hasExplainer: Bool { !influences.isEmpty }

    var whatItIs: String { L("biomarker.\(rawValue).whatItIs") }

    /// 影响因素。依据强度按最保守的档位标：机制在教科书层面确定的才给
    /// `consensus`，只有方向性队列证据的一律降到 `directional`。
    var influences: [BiomarkerInfluence] {
        switch self {
        case .albumin:
            [
                BiomarkerInfluence(id: "liver", direction: .lowers, evidence: .consensus),
                BiomarkerInfluence(id: "inflammation", direction: .lowers, evidence: .consensus),
                BiomarkerInfluence(id: "intake", direction: .lowers, evidence: .consensus),
                BiomarkerInfluence(id: "loss", direction: .lowers, evidence: .consensus),
                BiomarkerInfluence(id: "dehydration", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "alcohol", direction: .lowers, evidence: .directional),
            ]
        case .redCellDistributionWidth:
            [
                BiomarkerInfluence(id: "iron", direction: .raises, evidence: .consensus),
                BiomarkerInfluence(id: "b12Folate", direction: .raises, evidence: .consensus),
                BiomarkerInfluence(id: "recovery", direction: .raises, evidence: .consensus),
                BiomarkerInfluence(id: "transfusion", direction: .raises, evidence: .consensus),
                BiomarkerInfluence(id: "chronic", direction: .raises, evidence: .directional),
            ]
        case .creatinine:
            [
                BiomarkerInfluence(id: "muscleMass", direction: .raises, evidence: .consensus),
                BiomarkerInfluence(id: "reducedKidneyFiltration", direction: .raises, evidence: .consensus),
                BiomarkerInfluence(id: "medications", direction: .raises, evidence: .consensus),
                BiomarkerInfluence(id: "recentMeatMeal", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "dehydration", direction: .distorts, evidence: .directional),
                BiomarkerInfluence(id: "strenuousExercise", direction: .distorts, evidence: .directional),
                BiomarkerInfluence(id: "diurnalVariation", direction: .distorts, evidence: .directional),
                BiomarkerInfluence(id: "assayAndSample", direction: .distorts, evidence: .consensus),
            ]
        case .glucose:
            [
                BiomarkerInfluence(id: "insulinResistance", direction: .raises, evidence: .directional),
                BiomarkerInfluence(id: "medication", direction: .raises, evidence: .directional),
                BiomarkerInfluence(id: "acuteStress", direction: .raises, evidence: .directional),
                BiomarkerInfluence(id: "activityAndIntake", direction: .lowers, evidence: .directional),
                BiomarkerInfluence(id: "fasting", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "sampleHandling", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "circadian", direction: .distorts, evidence: .directional),
            ]
        case .cReactiveProtein:
            [
                BiomarkerInfluence(id: "infection", direction: .distorts, evidence: .consensus),
                BiomarkerInfluence(id: "tissueInjury", direction: .distorts, evidence: .directional),
                BiomarkerInfluence(id: "adiposity", direction: .raises, evidence: .directional),
                BiomarkerInfluence(id: "chronicCondition", direction: .raises, evidence: .directional),
                BiomarkerInfluence(id: "hormonalState", direction: .raises, evidence: .directional),
                BiomarkerInfluence(id: "suppressedSynthesis", direction: .lowers, evidence: .directional),
                BiomarkerInfluence(id: "assay", direction: .distorts, evidence: .consensus),
            ]
        case .lymphocytePercentage:
            [
                BiomarkerInfluence(id: "infection", direction: .distorts, evidence: .directional),
                BiomarkerInfluence(id: "acuteStress", direction: .distorts, evidence: .directional),
                BiomarkerInfluence(id: "medications", direction: .lowers, evidence: .directional),
                BiomarkerInfluence(id: "circadianRhythm", direction: .distorts, evidence: .directional),
                BiomarkerInfluence(id: "measurementVariation", direction: .distorts, evidence: .directional),
                BiomarkerInfluence(id: "age", direction: .lowers, evidence: .directional),
                BiomarkerInfluence(id: "chronicAndClinicalCauses", direction: .distorts, evidence: .directional),
            ]
        case .meanCellVolume:
            [
                BiomarkerInfluence(id: "b12Folate", direction: .raises, evidence: .consensus),
                BiomarkerInfluence(id: "iron", direction: .lowers, evidence: .directional),
                BiomarkerInfluence(id: "thalassemia", direction: .lowers, evidence: .directional),
                BiomarkerInfluence(id: "alcohol", direction: .raises, evidence: .directional),
                BiomarkerInfluence(id: "drugs", direction: .raises, evidence: .directional),
                BiomarkerInfluence(id: "chronic", direction: .raises, evidence: .directional),
                BiomarkerInfluence(id: "sampleStorage", direction: .distorts, evidence: .directional),
            ]
        case .alkalinePhosphatase:
            [
                BiomarkerInfluence(id: "cholestasis", direction: .raises, evidence: .consensus),
                BiomarkerInfluence(id: "boneTurnover", direction: .raises, evidence: .consensus),
                BiomarkerInfluence(id: "pregnancy", direction: .raises, evidence: .consensus),
                BiomarkerInfluence(id: "lowValues", direction: .lowers, evidence: .directional),
                BiomarkerInfluence(id: "sampleHandling", direction: .distorts, evidence: .directional),
                BiomarkerInfluence(id: "assayMethod", direction: .distorts, evidence: .directional),
                BiomarkerInfluence(id: "recentMeal", direction: .distorts, evidence: .directional),
            ]
        case .whiteBloodCellCount:
            [
                BiomarkerInfluence(id: "infection", direction: .raises, evidence: .consensus),
                BiomarkerInfluence(id: "suppression", direction: .lowers, evidence: .directional),
                BiomarkerInfluence(id: "steroidsAndPregnancy", direction: .raises, evidence: .directional),
                BiomarkerInfluence(id: "smokingAndInflammation", direction: .raises, evidence: .directional),
                BiomarkerInfluence(id: "duffyNullAncestry", direction: .lowers, evidence: .directional),
                BiomarkerInfluence(id: "drawConditions", direction: .distorts, evidence: .directional),
                BiomarkerInfluence(id: "sampleHandling", direction: .distorts, evidence: .consensus),
            ]
        }
    }
}

public extension AsterState {
    /// 精确到小数的实际年龄。整年会让 PhenoAge 在生日当天跳约 0.9 岁——
    /// 身体没变，只是过了个生日。用 `dateComponents` 拿到上一个生日，
    /// 再按到下一个生日的实际天数取比例，闰年也就跟着对了。
    func preciseChronologicalAge(
        on date: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> Double? {
        guard let birthDate, birthDate <= date else { return nil }
        guard
            let years = calendar.dateComponents([.year], from: birthDate, to: date).year,
            years >= 0, years <= 120,
            let lastBirthday = calendar.date(byAdding: .year, value: years, to: birthDate),
            let nextBirthday = calendar.date(byAdding: .year, value: 1, to: lastBirthday)
        else { return nil }
        let span = nextBirthday.timeIntervalSince(lastBirthday)
        guard span > 0 else { return Double(years) }
        let fraction = date.timeIntervalSince(lastBirthday) / span
        return Double(years) + min(max(fraction, 0), 1)
    }
}
