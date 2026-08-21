import Foundation
import Testing
@testable import AsterCore

@Suite("Lab reports")
struct LabReportTests {
    private func result(
        name: String = "血清白蛋白 ALB",
        value: String = "45.8",
        numericValue: Double? = 45.8,
        unit: String = "g/L",
        confirmed: Bool = true
    ) -> LabResult {
        LabResult(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            rawName: name,
            standardCode: nil,
            value: value,
            numericValue: numericValue,
            unit: unit,
            referenceRange: "35–55",
            sourceFlag: nil,
            method: nil,
            sourcePage: 4,
            rawLine: "血清白蛋白 ALB 45.8 - g/L 35–55",
            wasConfirmedByUser: confirmed
        )
    }

    private func report(
        _ results: [LabResult],
        id: UUID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!,
        availableForAI: Bool = false
    ) -> LabReport {
        LabReport(
            id: id,
            collectedAt: Date(timeIntervalSince1970: 1_786_000_000),
            issuedAt: nil,
            facility: "示例体检机构",
            source: .localPDF,
            sourceDocumentSHA256: String(repeating: "a", count: 64),
            results: results,
            isAvailableForAISelection: availableForAI,
            createdAt: Date(timeIntervalSince1970: 1_786_000_100)
        )
    }

    private func parsedConfirmed(_ text: String) -> [LabResult] {
        LabReportParser.parse(
            text.split(separator: "\n").map {
                LabSourceLine(pageNumber: 4, text: String($0), confidence: 1)
            }
        ).results.map { value in
            var confirmed = value
            confirmed.wasConfirmedByUser = true
            return confirmed
        }
    }

    private func eightMarkerReport() -> LabReport {
        report(parsedConfirmed("""
        血清白蛋白 ALB 45.8 - g/L 35-55
        血清肌酐 CR 76.1 - μmol/L 57-111
        空腹血糖 GLU-0h 4.56 - mmol/L 3.9-6.1
        淋巴细胞百分比 LYM% 40.4 - % 20-50
        平均红细胞体积 MCV 93.9 - fL 82-100
        红细胞分布宽度 RDW-CV 13.2 - % 11-16
        血清碱性磷酸酶 ALP 64 - U/L 45-125
        白细胞计数 WBC 5.20 - ×10⁹/L 3.5-9.5
        """))
    }

    private func completePhenoAgeReportIncludingBothRDWRows() -> LabReport {
        report(
            parsedConfirmed("""
            血清白蛋白 ALB 45.8 - g/L 35-55
            血清肌酐 CR 76.1 - μmol/L 57-111
            空腹血糖 GLU-0h 4.56 - mmol/L 3.9-6.1
            C反应蛋白 CRP 0.5 - mg/L 0-3
            淋巴细胞百分比 LYM% 40.4 - % 20-50
            平均红细胞体积 MCV 93.9 - fL 82-100
            红细胞分布宽度 RDW-CV 13.2 - % 11-16
            红细胞分布宽度 RDW-SD 45.5 - fL 37-54
            血清碱性磷酸酶 ALP 64 - U/L 45-125
            白细胞计数 WBC 5.20 - ×10⁹/L 3.5-9.5
            """),
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000001")!,
            availableForAI: true
        )
    }

    @Test("parser keeps values, report flags, page and raw line")
    func parsesCurrentColumn() {
        let text = """
        血清白蛋白 ALB 45.8 - g/L 35-55
        血清肌酐 CR 76.1 - μmol/L 57-111
        空腹血糖 GLU-0h 4.56 - mmol/L 3.9-6.1
        淋巴细胞百分比 LYM% 40.4 - % 20-50
        平均红细胞体积 MCV 93.9 - fL 82-100
        红细胞分布宽度 RDW-CV 13.2 - % 11-16
        红细胞分布宽度 RDW-SD 45.5 - fL 37-54
        血清碱性磷酸酶 ALP 64 - U/L 45-125
        白细胞计数 WBC 5.20 - ×10⁹/L 3.5-9.5
        尿酸 UA 615 H μmol/L 200-415
        """
        let lines = text.split(separator: "\n").map {
            LabSourceLine(pageNumber: 4, text: String($0), confidence: 1)
        }
        let parsed = LabReportParser.parse(lines)
        #expect(parsed.results.count == 10)
        #expect(parsed.results.last?.sourceFlag == "H")
        #expect(parsed.results.last?.sourcePage == 4)
        #expect(parsed.results.last?.rawLine?.contains("615") == true)
    }

    @Test("RDW-CV maps to PhenoAge and RDW-SD never does")
    func distinguishesRDWMethods() throws {
        let report = completePhenoAgeReportIncludingBothRDWRows()
        let projection = PhenoAgePanelProjection.make(from: report)
        #expect(projection.inputs[.redCellDistributionWidth] == 13.2)
        #expect(projection.inputs[.redCellDistributionWidth] != 45.5)
    }

    @Test("WBC accepts the report's ASCII power notation without converting the value")
    func acceptsEquivalentWBCUnitNotation() {
        for unit in ["10^9/L", "10*9/L", "x10^9/L"] {
            let projection = PhenoAgePanelProjection.make(
                from: report([
                    result(
                        name: "白细胞计数 WBC",
                        value: "5.20",
                        numericValue: 5.2,
                        unit: unit
                    ),
                ])
            )
            #expect(projection.inputs[.whiteBloodCellCount] == 5.2)
            #expect(projection.rejectedRawNames.isEmpty)
        }
    }

    @Test("the supplied eight-of-nine panel remains incomplete")
    func missingCRPDoesNotCalculate() {
        let projection = PhenoAgePanelProjection.make(from: eightMarkerReport())
        #expect(projection.missing == [.cReactiveProtein])
        #expect(
            PhenoAgeCalculator.calculate(
                chronologicalAge: 34,
                inputs: projection.inputs
            ) == nil
        )
    }

    @Test("only the selected confirmed report enters provider JSON")
    func authorizationIsReportScoped() throws {
        var state = AsterState.production
        let selected = completePhenoAgeReportIncludingBothRDWRows()
        var hidden = eightMarkerReport()
        hidden.isAvailableForAISelection = true
        try state.saveLabReport(selected)
        try state.saveLabReport(hidden)
        let source = HealthEvidencePacket.make(from: state)
        let authorized = AuthorizedHealthEvidencePacket(
            source: source,
            selectedCapabilities: [.labReport(selected.id)]
        )
        let data = try JSONEncoder().encode(authorized)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(authorized.labReports?.map(\.id) == [selected.id])
        #expect(text.contains(hidden.id.uuidString) == false)
        #expect(text.contains("示例体检机构") == true)
    }

    @Test("provider projection keeps report flags and raw lines on device")
    func providerProjectionOmitsLocalReportAnnotations() throws {
        let selected = report(
            parsedConfirmed("尿酸 UA 615 H μmol/L 200-415"),
            availableForAI: true
        )
        var state = AsterState.production
        try state.saveLabReport(selected)
        let source = HealthEvidencePacket.make(from: state)
        let authorized = AuthorizedHealthEvidencePacket(
            source: source,
            selectedCapabilities: [.labReport(selected.id)]
        )
        let text = String(decoding: try JSONEncoder().encode(authorized), as: UTF8.self)
        #expect(text.contains("尿酸 UA"))
        #expect(text.contains("615"))
        #expect(text.contains("sourceFlag") == false)
        #expect(text.contains("rawLine") == false)
    }

    @Test("lab report stable IDs reject malformed UUIDs")
    func strictCapabilityID() {
        let id = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        #expect(AIDataCapabilityID(stableID: "health.lab-report.\(id)") == .labReport(id))
        #expect(AIDataCapabilityID(stableID: "health.lab-report.not-a-uuid") == nil)
    }

    private func row(_ method: String?) -> LabResult {
        LabResult(rawName: "血清肌酐 CR", value: "76.1", numericValue: 76.1,
                  unit: "μmol/L", method: method, wasConfirmedByUser: true)
    }

    @Test("assay method decides comparability before the facility does")
    func labComparability() {
        // 方法学不同：同一家也不能接成一条线
        #expect(
            Comparability.verdict(row("酶法"), in: "美年", row("苦味酸法"), in: "美年")
                == .incomparable(reason: .differentAssayMethod)
        )
        // 方法学相同、换了家：可比但要谨慎
        #expect(
            Comparability.verdict(row("酶法"), in: "美年", row("酶法"), in: "爱康")
                == .comparableWithCaution(reason: .differentFacility)
        )
        // 方法学相同、同一家：可比
        #expect(
            Comparability.verdict(row("酶法"), in: "美年", row("酶法"), in: "美年")
                == .comparable
        )
        // 方法学缺失但同一家：谨慎，不判死
        #expect(
            Comparability.verdict(row(nil), in: "美年", row(nil), in: "美年")
                == .comparableWithCaution(reason: .unknownAssayMethod)
        )
        // 方法学缺失又换了家：什么都不知道
        #expect(
            Comparability.verdict(row(nil), in: "美年", row("酶法"), in: "爱康")
                == .incomparable(reason: .unknownAssayMethod)
        )
        // 机构未记录时不能当成"同一家"
        #expect(
            Comparability.verdict(row("酶法"), in: nil, row("酶法"), in: nil)
                == .comparableWithCaution(reason: .differentFacility)
        )
    }

    @Test("a wrong unit is rejected, never silently converted")
    func rejectsWrongUnit() {
        // 葡萄糖用美制 mg/dL 而不是 mmol/L。82 mg/dL ≈ 4.55 mmol/L 是同一个
        // 血糖，但 82 直接送进 exp/ln 会算出一个看着完全正常的错年龄——
        // 所以这里必须拒收，不能换算、更不能放行。
        let wrongUnit = LabResult(
            rawName: "空腹血糖 GLU",
            value: "82",
            numericValue: 82,
            unit: "mg/dL",
            wasConfirmedByUser: true
        )
        let projection = PhenoAgePanelProjection.make(from: report([wrongUnit]))
        #expect(projection.inputs[.glucose] == nil)
        #expect(projection.rejectedRawNames == ["空腹血糖 GLU"])
        #expect(projection.matchedResults[.glucose] == nil)
    }

    @Test("WBC unit aliases are notation only, never a conversion")
    func wbcAliasesDoNotConvert() {
        for notation in ["×10⁹/L", "10^9/L", "10*9/L", "x10^9/L"] {
            let row = LabResult(
                rawName: "白细胞计数 WBC",
                value: "5.20",
                numericValue: 5.20,
                unit: notation,
                wasConfirmedByUser: true
            )
            let projection = PhenoAgePanelProjection.make(from: report([row]))
            #expect(projection.inputs[.whiteBloodCellCount] == 5.20)
        }
        // K/μL 数值上等价，但没有被显式列入别名——沉默接受未列入的写法
        // 就是在猜，宁可拒收。
        let unlisted = LabResult(
            rawName: "白细胞计数 WBC",
            value: "5.20",
            numericValue: 5.20,
            unit: "K/μL",
            wasConfirmedByUser: true
        )
        let projection = PhenoAgePanelProjection.make(from: report([unlisted]))
        #expect(projection.inputs[.whiteBloodCellCount] == nil)
    }

    @Test("every biomarker and device metric actually ships an explainer")
    func explainersArePresent() {
        for biomarker in PhenoAgeBiomarker.allCases {
            #expect(biomarker.influences.count >= 4, "\(biomarker.rawValue) 缺释义")
            #expect(biomarker.hasExplainer)
            // 每条都要有非空文案，不能只有结构没有内容
            for influence in biomarker.influences {
                #expect(!influence.text(for: biomarker).isEmpty)
                #expect(!influence.text(for: biomarker).hasPrefix("biomarker."))
            }
        }
        for topic in MetricTopic.allCases where topic != .comparability {
            let influences = MetricExplainer.influences(for: topic)
            #expect(influences.count >= 4, "\(topic.rawValue) 缺释义")
            for influence in influences {
                #expect(!influence.text(for: topic).hasPrefix("metricTopic."))
            }
        }
        // 可比性是读数的属性，不是会变化的指标——必须为空
        #expect(MetricExplainer.influences(for: .comparability).isEmpty)
    }

    @Test("unconfirmed rows cannot enter encrypted state")
    func rejectsDraft() {
        var state = AsterState.production
        #expect(throws: LabReportError.unconfirmedDraft) {
            try state.saveLabReport(report([result(confirmed: false)]))
        }
        #expect(state.labReports.isEmpty)
    }

    @Test("old state decodes with empty lab storage")
    func oldStateDecodes() throws {
        let encoded = try JSONEncoder().encode(AsterState.production)
        var object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object.removeValue(forKey: "labReports")
        object.removeValue(forKey: "phenoAgeSourceReportID")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(AsterState.self, from: legacy)
        #expect(decoded.labReports.isEmpty)
        #expect(decoded.phenoAgeSourceReportID == nil)
    }

    @Test("confirmed report survives state round trip")
    func persistsConfirmedReport() throws {
        var state = AsterState.production
        let saved = report([result()])
        try state.saveLabReport(saved)
        let restored = try JSONDecoder().decode(
            AsterState.self,
            from: JSONEncoder().encode(state)
        )
        #expect(restored.labReports == [saved])
        #expect(restored.labReports[0].results[0].sourcePage == 4)
    }
}

/// 报告按「一次抽血」组织，用户按指标问。没有索引时，回答「我的尿酸」要把
/// 每份报告都授权一遍——真机上模型因此反复要授权，而那根本不是授权问题。
@Suite("化验指标索引", .pinnedChinese)
struct LabResultIndexTests {
    private func report(
        collectedAt: Date,
        results: [(String, String, Double?, String?)]
    ) -> LabReport {
        LabReport(
            collectedAt: collectedAt,
            source: .manual,
            results: results.map { name, value, numeric, unit in
                LabResult(
                    rawName: name,
                    value: value,
                    numericValue: numeric,
                    unit: unit,
                    wasConfirmedByUser: true
                )
            },
            isAvailableForAISelection: true
        )
    }

    private let day1 = Date(timeIntervalSince1970: 1_780_000_000)
    private let day2 = Date(timeIntervalSince1970: 1_786_000_000)

    @Test("每个指标只留最近一次，并带上采集日期")
    func keepsLatestPerMetric() throws {
        let index = LabResultIndex.make(from: [
            report(collectedAt: day2, results: [("尿酸", "455", 455, "μmol/L")]),
            report(collectedAt: day1, results: [("尿酸", "402", 402, "μmol/L")]),
        ])

        #expect(index.count == 1)
        let entry = try #require(index.first)
        #expect(entry.numericValue == 455)
        #expect(entry.collectedAt == day2)
        // 展示名保持报告原样，不改写成我们的叫法
        #expect(entry.rawName == "尿酸")
    }

    @Test("中英别名都能查到，写法差异不影响")
    func lookupAcceptsAliasesAndSpelling() throws {
        let index = LabResultIndex.make(from: [
            report(
                collectedAt: day1,
                results: [
                    ("尿酸 UA", "455", 455, "μmol/L"),
                    ("HS-CRP", "1.2", 1.2, "mg/L"),
                ]
            ),
        ])

        #expect(LabResultIndex.lookup("尿酸", in: index)?.numericValue == 455)
        #expect(LabResultIndex.lookup("UA", in: index)?.numericValue == 455)
        #expect(LabResultIndex.lookup("uric acid", in: index)?.numericValue == 455)
        // 连字符、大小写、空格都不该影响
        #expect(LabResultIndex.lookup("hs crp", in: index)?.numericValue == 1.2)
        #expect(LabResultIndex.lookup("CRP", in: index)?.numericValue == 1.2)
        // 没有的指标就是没有，不许模糊到别的项上
        #expect(LabResultIndex.lookup("糖化血红蛋白", in: index) == nil)
    }

    @Test("没确认的行不进索引")
    func skipsUnconfirmedRows() {
        let unconfirmed = LabReport(
            collectedAt: day1,
            source: .manual,
            results: [
                LabResult(rawName: "尿酸", value: "455", numericValue: 455, wasConfirmedByUser: false),
            ],
            isAvailableForAISelection: true
        )
        #expect(LabResultIndex.make(from: [unconfirmed]).isEmpty)
    }

    /// 索引进证据包的门仍是那道逐份开关：没打开「允许参与选择」的报告，
    /// 一个数都不出门。
    @Test("未允许参与选择的报告不进索引，也就不出门")
    func respectsPerReportSwitch() throws {
        var state = AsterState.production
        var locked = report(collectedAt: day1, results: [("尿酸", "455", 455, "μmol/L")])
        locked.isAvailableForAISelection = false
        try state.saveLabReport(locked)

        let packet = HealthEvidencePacket.make(from: state)
        #expect(packet.labIndex.isEmpty)
        #expect(!packet.availableAICapabilities.contains { $0.id == .labIndex })

        state.setLabReportAISelection(id: locked.id, enabled: true)
        let opened = HealthEvidencePacket.make(from: state)
        #expect(opened.labIndex.count == 1)
        let capability = try #require(
            opened.availableAICapabilities.first { $0.id == .labIndex }
        )
        // 授权前只说有几项，不说是哪几项——「他做过尿酸」本身就是线索
        #expect(!capability.valuePreview.contains("455"))
        #expect(!capability.title.contains("尿酸"))

        // 没勾就不出门
        let denied = AuthorizedHealthEvidencePacket(
            source: opened,
            selectedCapabilities: [.sleep]
        )
        #expect(denied.labIndex == nil)
        let granted = AuthorizedHealthEvidencePacket(
            source: opened,
            selectedCapabilities: [.labIndex]
        )
        #expect(granted.labIndex?.count == 1)
    }
}
