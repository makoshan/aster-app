import SwiftUI

/// 一项 PhenoAge 血液指标的详情：这个数从哪来、那家实验室的参考区间是多少、
/// 它在方程里往哪边推、这个指标是什么、什么会让它变化。
///
/// 释义部分**不读用户当前的值**——所有人看到的是同一份机制说明，所以它不是
/// 针对个人的建议。数值本身另起一段显示，两者在版面上也分开。
struct BiomarkerDetailView: View {
    @EnvironmentObject private var store: AppStore
    let biomarker: PhenoAgeBiomarker
    @State private var showEditor = false

    /// 这个数对应报告里的哪一行。手工填写时为 nil。
    private var sourceResult: LabResult? {
        guard
            let reportID = store.state.phenoAgeSourceReportID,
            let report = store.state.labReports.first(where: { $0.id == reportID })
        else { return nil }
        return PhenoAgePanelProjection.make(from: report).matchedResults[biomarker]
    }

    private var sourceReport: LabReport? {
        guard let reportID = store.state.phenoAgeSourceReportID else { return nil }
        return store.state.labReports.first { $0.id == reportID }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                valueCard
                directionCard
                if biomarker.hasExplainer {
                    whatItIsCard
                    influencesCard
                    disclaimerCard
                } else {
                    missingExplainerCard
                }
            }
            .padding(20)
        }
        .background(Color.pulseSoft)
        .navigationTitle(biomarker.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showEditor) {
            MeasurementEditor(
                title: biomarker.title,
                unit: biomarker.unit,
                footer: L("phenoAge.unitWarning", biomarker.unit),
                value: store.state.phenoAgeInputs[biomarker]
            ) { value in
                store.updatePhenoAgeBiomarker(biomarker, value: value)
            }
        }
    }

    private var valueCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("biomarker.explainer.currentValue"))
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
            if let value = store.state.phenoAgeInputs[biomarker] {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(value.formatted(.number.precision(.fractionLength(0...2))))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.pulseInk)
                    Text(biomarker.unit)
                        .font(.headline)
                        .foregroundStyle(Color.pulseMuted)
                }
            } else {
                Text(L("phenoAge.notSet"))
                    .font(.title3)
                    .foregroundStyle(Color.pulseMuted)
            }
            // 出处：报告参考区间属于那家实验室，不是通用常识，所以连着
            // 报告一起说；手工填写就如实说没有出处。
            if let result = sourceResult {
                if let collectedAt = sourceReport?.collectedAt {
                    Text(L(
                        "biomarker.explainer.reportSource",
                        collectedAt.pulseFormatted(date: .abbreviated, time: .omitted)
                    ))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                }
                if let range = result.referenceRange {
                    Text(L(
                        "biomarker.explainer.reportRange",
                        sourceReport?.facility ?? L("lab.reports.title"),
                        range
                    ))
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseInk)
                }
            } else if store.state.phenoAgeInputs[biomarker] != nil {
                Text(L("biomarker.explainer.manualEntry"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            }
            Button(L("biomarker.explainer.edit")) { showEditor = true }
                .font(.subheadline.weight(.semibold))
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine) }
    }

    private var directionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                L("biomarker.explainer.weightTitle"),
                systemImage: biomarker.raisesPhenoAgeWhenHigher ? "arrow.up.right" : "arrow.down.right"
            )
            .font(.headline)
            .foregroundStyle(Color.pulseInk)
            Text(L(
                "biomarker.explainer.weightDetail",
                biomarker.phenoAgeCoefficient.formatted(.number.precision(.significantDigits(1...3))),
                biomarker.unit
            ))
            .font(.caption)
            .foregroundStyle(Color.pulseMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurfaceRaised, in: RoundedRectangle(cornerRadius: 18))
    }

    private var whatItIsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("biomarker.explainer.whatItIsTitle"))
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            Text(biomarker.whatItIs)
                .font(.subheadline)
                .foregroundStyle(Color.pulseInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
    }

    private var influencesCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("biomarker.explainer.influencesTitle"))
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            ForEach(biomarker.influences) { influence in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: influence.direction.symbol)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(color(for: influence.direction))
                        Text(L("influence.direction.\(influence.direction.rawValue)"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(color(for: influence.direction))
                        Spacer()
                        // 依据强度和结论一起显示，而不是藏进脚注——
                        // 「机制有共识」和「方向有研究支撑」不是一回事。
                        Text(L("influence.evidence.\(influence.evidence.rawValue)"))
                            .font(.caption2)
                            .foregroundStyle(Color.pulseMuted)
                    }
                    Text(influence.text(for: biomarker))
                        .font(.subheadline)
                        .foregroundStyle(Color.pulseInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
    }

    private var disclaimerCard: some View {
        Text(L("biomarker.explainer.disclaimer"))
            .font(.caption)
            .foregroundStyle(Color.pulseMuted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color.pulseSurfaceRaised, in: RoundedRectangle(cornerRadius: 18))
    }

    private var missingExplainerCard: some View {
        Text(L("biomarker.explainer.noExplainer"))
            .font(.subheadline)
            .foregroundStyle(Color.pulseMuted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color.pulseSurfaceRaised, in: RoundedRectangle(cornerRadius: 18))
    }

    private func color(for direction: InfluenceDirection) -> Color {
        switch direction {
        case .raises: .pulseCoralDark
        case .lowers: .pulseBlueDark
        case .distorts: .pulseAmberDark
        }
    }
}
