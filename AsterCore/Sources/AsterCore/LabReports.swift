import Foundation

public enum LabReportSource: String, Codable, Equatable, Sendable {
    case localPDF
    case localImage
    case manual
}

/// 一行化验结果。`value` 保留报告上的原样字符串（"阴性"、"未见" 也算），
/// `numericValue` 只在真的解析出数字时才有——两者分开存，是为了让
/// "报告上写了什么" 和 "能不能参与计算" 永远是两个可分别回答的问题。
public struct LabResult: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var rawName: String
    public var standardCode: String?
    public var value: String
    public var numericValue: Double?
    public var unit: String?
    public var referenceRange: String?
    public var sourceFlag: String?
    public var method: String?
    public var sourcePage: Int?
    public var rawLine: String?
    public var wasConfirmedByUser: Bool

    public init(
        id: UUID = UUID(),
        rawName: String,
        standardCode: String? = nil,
        value: String,
        numericValue: Double? = nil,
        unit: String? = nil,
        referenceRange: String? = nil,
        sourceFlag: String? = nil,
        method: String? = nil,
        sourcePage: Int? = nil,
        rawLine: String? = nil,
        wasConfirmedByUser: Bool = false
    ) {
        self.id = id
        self.rawName = rawName
        self.standardCode = standardCode
        self.value = value
        self.numericValue = numericValue
        self.unit = unit
        self.referenceRange = referenceRange
        self.sourceFlag = sourceFlag
        self.method = method
        self.sourcePage = sourcePage
        self.rawLine = rawLine
        self.wasConfirmedByUser = wasConfirmedByUser
    }
}

/// 一份体检/化验报告。`collectedAt` 是采血日而不是报告生成日：
/// PhenoAge 的另一个输入是"今天的实际年龄"，两个时间必须能对上。
public struct LabReport: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var collectedAt: Date
    public var issuedAt: Date?
    public var facility: String?
    public var source: LabReportSource
    public var sourceDocumentSHA256: String?
    public var results: [LabResult]
    public var isAvailableForAISelection: Bool
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        collectedAt: Date,
        issuedAt: Date? = nil,
        facility: String? = nil,
        source: LabReportSource,
        sourceDocumentSHA256: String? = nil,
        results: [LabResult],
        isAvailableForAISelection: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.collectedAt = collectedAt
        self.issuedAt = issuedAt
        self.facility = facility
        self.source = source
        self.sourceDocumentSHA256 = sourceDocumentSHA256
        self.results = results
        self.isAvailableForAISelection = isAvailableForAISelection
        self.createdAt = createdAt
    }
}

/// 一份报告能不能填满 PhenoAge 的九项。单位必须逐字吻合——这里不做换算，
/// 因为把 mg/dL 当成 mmol/L 送进 exp/ln 公式，算出来的表型年龄看着完全正常。
public struct PhenoAgePanelProjection: Equatable, Sendable {
    public let inputs: PhenoAgeInputs
    public let missing: [PhenoAgeBiomarker]
    public let rejectedRawNames: [String]
    /// 每一项对应报告里的哪一行。留着它，界面才能显示"这个数的参考区间是
    /// 报告上写的多少"——参考区间属于那家实验室，不是通用常识。
    public let matchedResults: [PhenoAgeBiomarker: LabResult]

    public static func make(from report: LabReport) -> Self {
        let aliases: [PhenoAgeBiomarker: [String]] = [
            .albumin: ["ALB"],
            .creatinine: ["CR", "CREA"],
            .glucose: ["GLU-0H", "GLU"],
            .cReactiveProtein: ["CRP", "HS-CRP"],
            .lymphocytePercentage: ["LYM%"],
            .meanCellVolume: ["MCV"],
            .redCellDistributionWidth: ["RDW-CV"],
            .alkalinePhosphatase: ["ALP"],
            .whiteBloodCellCount: ["WBC"],
        ]
        var inputs = PhenoAgeInputs()
        var rejected: [String] = []
        var matched: [PhenoAgeBiomarker: LabResult] = [:]
        for result in report.results where result.wasConfirmedByUser {
            let upper = result.rawName.uppercased()
            let matches = aliases.compactMap { biomarker, names in
                names.contains { alias in upper == alias || upper.hasSuffix(" " + alias) }
                    ? biomarker : nil
            }
            guard matches.count == 1, let biomarker = matches.first else { continue }
            let unitMatches = result.unit == biomarker.unit ||
                (biomarker == .whiteBloodCellCount &&
                    ["10^9/L", "10*9/L", "x10^9/L"].contains(result.unit))
            guard unitMatches, let value = result.numericValue else {
                rejected.append(result.rawName)
                continue
            }
            guard inputs[biomarker] == nil else {
                rejected.append(result.rawName)
                continue
            }
            inputs[biomarker] = value
            matched[biomarker] = result
        }
        return Self(
            inputs: inputs,
            missing: inputs.missingBiomarkers,
            rejectedRawNames: rejected.sorted(),
            matchedResults: matched
        )
    }
}

public enum LabReportError: Error, Equatable {
    case emptyReport
    case unconfirmedDraft
    case reportNotFound
    case incompletePhenoAgePanel
}

/// 一条化验指标的最新值。
///
/// 报告是按「一次抽血」组织的，问「我的尿酸」却是按指标问的。没有索引时，
/// 回答这个问题要把每份报告的每一行都翻一遍，而模型手上根本没有那些行——
/// 于是它只会说「请授权」。这个索引把两者接上：指标名 → 最近一次的值。
public struct LabIndexEntry: Codable, Equatable, Sendable, Identifiable {
    /// 报告上原样的名字。不改写——那是那家实验室的用词，改了就对不上原件。
    public let rawName: String
    /// 归一化后的查找键（大写、去空格与标点）。
    public let normalized: String
    public let value: String
    public let numericValue: Double?
    public let unit: String?
    public let referenceRange: String?
    public let collectedAt: Date
    public let reportID: UUID

    public var id: String { normalized }

    public init(
        rawName: String,
        normalized: String,
        value: String,
        numericValue: Double?,
        unit: String?,
        referenceRange: String?,
        collectedAt: Date,
        reportID: UUID
    ) {
        self.rawName = rawName
        self.normalized = normalized
        self.value = value
        self.numericValue = numericValue
        self.unit = unit
        self.referenceRange = referenceRange
        self.collectedAt = collectedAt
        self.reportID = reportID
    }
}

/// 化验指标索引：把「一堆报告」翻成「一张指标表」。
///
/// 只收用户逐行确认过的结果——没确认的行是解析器的猜测，不该出现在任何
/// 回答里。同一指标出现在多份报告时留最近一次，并带上采集日期，好让读的人
/// 知道这个数是什么时候的。
public enum LabResultIndex {
    /// 常见指标的中英别名。只用于**查找**，不改写展示名。
    ///
    /// 覆盖的是用户最可能开口问的那些；查不到别名时仍然按归一化后的字面
    /// 匹配，所以没列进来的指标不会因此消失。
    static let aliases: [String: [String]] = [
        "尿酸": ["UA", "URICACID", "URIC"],
        "甘油三酯": ["TG", "TRIG", "TRIGLYCERIDE", "TRIGLYCERIDES"],
        "总胆固醇": ["TC", "CHOL", "CHO", "TOTALCHOLESTEROL"],
        "高密度脂蛋白": ["HDL", "HDLC", "HDL-C"],
        "低密度脂蛋白": ["LDL", "LDLC", "LDL-C"],
        "空腹血糖": ["GLU", "GLU-0H", "FBG", "GLUCOSE"],
        "糖化血红蛋白": ["HBA1C", "A1C"],
        "肌酐": ["CR", "CREA", "CREATININE"],
        "尿素": ["BUN", "UREA"],
        "谷丙转氨酶": ["ALT", "GPT"],
        "谷草转氨酶": ["AST", "GOT"],
        "白蛋白": ["ALB", "ALBUMIN"],
        "血红蛋白": ["HGB", "HB", "HEMOGLOBIN"],
        "促甲状腺激素": ["TSH"],
        "维生素D": ["25OHD", "VITD", "VITAMIND", "25-OH-D"],
        "铁蛋白": ["FERRITIN", "FER"],
        "C反应蛋白": ["CRP", "HSCRP", "HS-CRP"],
    ]

    /// 大写、去掉空格与常见标点。`HS-CRP`、`hs crp`、`HSCRP` 归一到同一个键。
    public static func normalize(_ name: String) -> String {
        name.uppercased()
            .replacingOccurrences(of: "[ \\t\\-_/（）()·,，.。:：]", with: "", options: .regularExpression)
    }

    /// 每个指标只留最近一次。传进来的报告已经按需要过滤过（例如只给
    /// 「允许参与选择」的那些）——这里不做权限判断，那是调用方的事。
    public static func make(from reports: [LabReport]) -> [LabIndexEntry] {
        var latest: [String: LabIndexEntry] = [:]
        for report in reports.sorted(by: { $0.collectedAt < $1.collectedAt }) {
            for result in report.results where result.wasConfirmedByUser {
                let key = normalize(result.rawName)
                guard !key.isEmpty else { continue }
                // 报告按时间升序遍历，后面的直接覆盖前面的，天然留下最近一次。
                latest[key] = LabIndexEntry(
                    rawName: result.rawName,
                    normalized: key,
                    value: result.value,
                    numericValue: result.numericValue,
                    unit: result.unit,
                    referenceRange: result.referenceRange,
                    collectedAt: report.collectedAt,
                    reportID: report.id
                )
            }
        }
        return latest.values.sorted { $0.normalized < $1.normalized }
    }

    /// 按名字查一项。先按归一化字面匹配，再按别名表，最后退回包含匹配
    /// （「尿酸(UA)」这种报告上常见的写法）。
    public static func lookup(_ query: String, in entries: [LabIndexEntry]) -> LabIndexEntry? {
        let key = normalize(query)
        guard !key.isEmpty else { return nil }
        if let exact = entries.first(where: { $0.normalized == key }) {
            return exact
        }
        // 别名：查询词命中某个概念时，用那个概念的全部写法去找。
        for (concept, names) in aliases {
            let conceptKey = normalize(concept)
            let all = [conceptKey] + names.map(normalize)
            guard all.contains(key) else { continue }
            if let hit = entries.first(where: { all.contains($0.normalized) }) {
                return hit
            }
            if let contained = entries.first(where: { entry in
                all.contains { entry.normalized.contains($0) }
            }) {
                return contained
            }
        }
        return entries.first { $0.normalized.contains(key) }
    }
}
