import CryptoKit
import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 导入体检报告。解析结果一律是草稿：每一行都要用户自己对着原报告勾过，
/// 才允许进加密存储。这里没有任何网络出口——文件读完就释放，原件不落库。
struct LabReportImportView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var collectedAt = Date()
    @State private var facility = ""
    @State private var source: LabReportSource = .localPDF
    @State private var documentSHA256: String?
    @State private var results: [LabResult] = []
    @State private var unrecognized: [LabSourceLine] = []
    @State private var isImporterPresented = false
    @State private var errorMessage: String?
    @State private var pendingPDFData: Data?
    @State private var pagesNeedingOCR: [Int] = []
    @State private var selectedOCRPages: Set<Int> = []
    @State private var confidenceByAnchor: [String: Float] = [:]

    private var canSave: Bool {
        !results.isEmpty && results.allSatisfy(\.wasConfirmedByUser)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(
                        L("lab.import.date"),
                        selection: $collectedAt,
                        displayedComponents: .date
                    )
                    TextField(L("lab.import.facility"), text: $facility)
                    Button(L("lab.import.select")) { isImporterPresented = true }
                }
                Section(L("lab.import.pending")) {
                    ForEach($results) { $result in
                        VStack(alignment: .leading, spacing: 6) {
                            TextField(L("lab.import.fieldName"), text: $result.rawName)
                            TextField(L("lab.import.fieldValue"), text: $result.value)
                            TextField(L("lab.import.fieldUnit"), text: Binding(
                                get: { result.unit ?? "" },
                                set: { result.unit = $0.isEmpty ? nil : $0 }
                            ))
                            TextField(L("lab.import.fieldRange"), text: Binding(
                                get: { result.referenceRange ?? "" },
                                set: { result.referenceRange = $0.isEmpty ? nil : $0 }
                            ))
                            // 检验方法学：报告上通常印着，但没人抄。它决定了
                            // 下一份报告能不能和这份接成一条线——报告还在手边时
                            // 记一笔几乎不要成本，等做趋势时回头补就来不及了。
                            TextField(L("lab.import.fieldMethod"), text: Binding(
                                get: { result.method ?? "" },
                                set: { result.method = $0.isEmpty ? nil : $0 }
                            ))
                            Text(L("lab.result.page", result.sourcePage ?? 0))
                                .font(.caption)
                                .foregroundStyle(Color.pulseMuted)
                            if confidence(for: result) < 0.8 {
                                Text(L("lab.import.reviewCarefully"))
                                    .font(.caption)
                                    .foregroundStyle(Color.pulseCoralDark)
                            }
                            Toggle(L("lab.import.confirm"), isOn: $result.wasConfirmedByUser)
                        }
                    }
                    .onDelete { results.remove(atOffsets: $0) }
                }
                if !unrecognized.isEmpty {
                    Section(L("lab.import.unrecognized")) {
                        ForEach(Array(unrecognized.enumerated()), id: \.offset) { _, line in
                            Text(L("lab.import.unrecognizedLine", line.pageNumber, line.text))
                                .font(.caption)
                                .foregroundStyle(Color.pulseMuted)
                        }
                    }
                }
                if !pagesNeedingOCR.isEmpty {
                    Section(L("lab.import.scanPages")) {
                        ForEach(pagesNeedingOCR, id: \.self) { page in
                            Toggle(
                                L("lab.import.pageNumber", page),
                                isOn: Binding(
                                    get: { selectedOCRPages.contains(page) },
                                    set: { selected in
                                        if selected {
                                            selectedOCRPages.insert(page)
                                        } else {
                                            selectedOCRPages.remove(page)
                                        }
                                    }
                                )
                            )
                        }
                        Button(L("lab.import.ocrSelected")) {
                            Task { await recognizeSelectedPages() }
                        }
                        .disabled(selectedOCRPages.isEmpty || selectedOCRPages.count > 30)
                    }
                }
                Section {
                    Text(L("lab.report.disclaimer"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                }
            }
            .navigationTitle(L("lab.import.title"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("lab.import.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("lab.import.save")) { save() }
                        .disabled(!canSave)
                }
            }
            .fileImporter(
                isPresented: $isImporterPresented,
                allowedContentTypes: [UTType.pdf, UTType.image]
            ) { result in
                Task { await importFile(result) }
            }
            .alert(L("lab.import.failed"), isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button(L("lab.import.ok"), role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func save() {
        let report = LabReport(
            id: UUID(),
            collectedAt: collectedAt,
            issuedAt: nil,
            facility: facility.isEmpty ? nil : facility,
            source: source,
            sourceDocumentSHA256: documentSHA256,
            results: results.map { value in
                var stored = value
                stored.numericValue = Double(
                    value.value.trimmingCharacters(
                        in: CharacterSet(charactersIn: "<>")
                    )
                )
                return stored
            },
            isAvailableForAISelection: false,
            createdAt: Date()
        )
        do {
            try store.saveLabReport(report)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importFile(_ outcome: Result<URL, Error>) async {
        do {
            let url = try outcome.get()
            guard url.startAccessingSecurityScopedResource() else {
                throw CocoaError(.fileReadNoPermission)
            }
            defer { url.stopAccessingSecurityScopedResource() }
            let data = try Data(contentsOf: url)
            results = []
            unrecognized = []
            confidenceByAnchor = [:]
            if url.pathExtension.lowercased() == "pdf" {
                let inspection = try MedicalDocumentReader.inspectPDF(data)
                source = .localPDF
                documentSHA256 = inspection.sha256
                pendingPDFData = data
                pagesNeedingOCR = inspection.pagesNeedingOCR
                selectedOCRPages = []
                merge(inspection.textLines)
            } else {
                guard let image = UIImage(data: data) else {
                    throw MedicalDocumentReadError.unreadable
                }
                let recognized = try await OnDeviceTextRecognizer.recognizeLines(image)
                source = .localImage
                documentSHA256 = SHA256.hash(data: data)
                    .map { String(format: "%02x", $0) }.joined()
                pendingPDFData = nil
                pagesNeedingOCR = []
                selectedOCRPages = []
                merge(recognized.map {
                    LabSourceLine(pageNumber: 1, text: $0.text, confidence: $0.confidence)
                })
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func recognizeSelectedPages() async {
        guard let pendingPDFData else { return }
        do {
            let lines = try await MedicalDocumentReader.ocrPDF(
                pendingPDFData,
                selectedPages: selectedOCRPages
            )
            merge(lines)
            pagesNeedingOCR.removeAll { selectedOCRPages.contains($0) }
            selectedOCRPages = []
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func merge(_ lines: [LabSourceLine]) {
        for line in lines {
            confidenceByAnchor["\(line.pageNumber)|\(line.text)"] = line.confidence
        }
        let parsed = LabReportParser.parse(lines)
        results.append(contentsOf: parsed.results)
        unrecognized.append(contentsOf: parsed.unrecognized)
    }

    private func confidence(for result: LabResult) -> Float {
        guard let page = result.sourcePage, let line = result.rawLine else { return 0 }
        return confidenceByAnchor["\(page)|\(line)"] ?? 0
    }
}

struct LabReportDetailView: View {
    @EnvironmentObject private var store: AppStore
    let reportID: UUID

    private var report: LabReport? {
        store.state.labReports.first { $0.id == reportID }
    }


    /// 这一项和上一份报告里的同名项能不能比。**不画趋势线，只回答能不能比**——
    /// 没有前一份、或前一份没有同名项时什么都不显示。
    private func comparability(
        of result: LabResult,
        in report: LabReport
    ) -> (text: String, symbol: String, tint: Color)? {
        let earlier = store.state.labReports
            .filter { $0.collectedAt < report.collectedAt }
            .max { $0.collectedAt < $1.collectedAt }
        guard
            let earlier,
            let previous = earlier.results.first(where: { $0.rawName == result.rawName })
        else { return nil }
        let verdict = Comparability.verdict(
            previous, in: earlier.facility,
            result, in: report.facility
        )
        let date = earlier.collectedAt.formatted(date: .abbreviated, time: .omitted)
        switch verdict {
        case .comparable:
            return (L("lab.compare.comparable", date), "arrow.left.arrow.right", Color.pulseBlueDark)
        case let .comparableWithCaution(reason):
            return (
                L("lab.compare.caution", date, L("lab.compare.reason.\(reason.rawValue)")),
                "exclamationmark.triangle",
                Color.pulseAmberDark
            )
        case let .incomparable(reason):
            return (
                L("lab.compare.incomparable", date, L("lab.compare.reason.\(reason.rawValue)")),
                "xmark.circle",
                Color.pulseCoralDark
            )
        }
    }

    var body: some View {
        List {
            if let report {
                Section {
                    Text(report.collectedAt.formatted(date: .long, time: .omitted))
                    if let facility = report.facility { Text(facility) }
                    if let hash = report.sourceDocumentSHA256 {
                        Text("SHA-256: \(hash)").font(.caption.monospaced())
                    }
                }
                Section(L("lab.reports.results")) {
                    ForEach(report.results) { result in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(result.rawName).font(.headline)
                            Text([result.value, result.unit].compactMap { $0 }.joined(separator: " "))
                            if let range = result.referenceRange {
                                Text(L("lab.result.range", range))
                            }
                            if let flag = result.sourceFlag {
                                Text(L("lab.result.sourceFlag", flag))
                            }
                            if let method = result.method {
                                Text(L("lab.result.method", method)).font(.caption)
                            }
                            if let page = result.sourcePage {
                                Text(L("lab.result.page", page)).font(.caption)
                            }
                            if let verdict = comparability(of: result, in: report) {
                                Label(verdict.text, systemImage: verdict.symbol)
                                    .font(.caption)
                                    .foregroundStyle(verdict.tint)
                            }
                        }
                    }
                }
                let projection = PhenoAgePanelProjection.make(from: report)
                Section(L("lab.phenoAge.title")) {
                    if projection.missing.isEmpty && projection.rejectedRawNames.isEmpty {
                        Button(L("lab.phenoAge.usePanel")) {
                            try? store.applyPhenoAgePanel(reportID: report.id)
                        }
                    } else {
                        Text(L(
                            "lab.phenoAge.missing",
                            projection.missing.map(\.title).joined(separator: "、")
                        ))
                    }
                }
                Section(L("lab.ai.title")) {
                    Toggle(
                        L("lab.ai.available"),
                        isOn: Binding(
                            get: { report.isAvailableForAISelection },
                            set: {
                                store.setLabReportAISelection(
                                    id: report.id,
                                    enabled: $0
                                )
                            }
                        )
                    )
                    Button(L("lab.ai.ask")) {
                        store.openCoach(
                            with: CoachLaunchContext(
                                id: "lab-report:\(report.id)",
                                title: L("lab.ai.title"),
                                detail: L("lab.report.disclaimer"),
                                suggestedPrompt: L("lab.ai.prompt"),
                                requestedCapabilities: [.labReport(report.id)]
                            )
                        )
                    }
                    .disabled(!report.isAvailableForAISelection)
                    Text(L("lab.ai.availableHelp")).font(.caption)
                }
                Section { Text(L("lab.report.disclaimer")) }
            }
        }
        .navigationTitle(L("lab.reports.detailTitle"))
    }
}
