import SwiftUI

/// 指标旁边的问号：点开看这项到底是什么、怎么测出来的、怎么进入分数。
///
/// 恢复分说明里原本只有「HRV 78/100」这样的行，读者无从判断 78 是怎么来的、
/// 那个毫秒数又是谁测的。问号放在标题右侧，默认收起，不占正文空间。
struct MetricInfoButton: View {
    let topic: MetricTopic

    @State private var showsDefinition = false

    private var definition: MetricDefinition {
        MetricExplainer.definition(for: topic)
    }

    var body: some View {
        Button {
            showsDefinition = true
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.subheadline)
                .foregroundStyle(Color.pulseMintDark)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("metricInfo.definitionAccessibility", definition.title))
        .sheet(isPresented: $showsDefinition) {
            MetricDefinitionView(definition: definition)
        }
    }
}

struct MetricDefinitionView: View {

    /// 每条前面带方向图标与依据分档。分档必须和结论同屏——分开放，读者会
    /// 把"有共识"和"只是方向性"当成同一种确定程度。
    private var influencesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("metricInfo.influences"))
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            ForEach(definition.influences) { influence in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: influence.direction.symbol)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(tint(for: influence.direction))
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(influence.text(for: definition.topic))
                            .font(.subheadline)
                            .foregroundStyle(Color.pulseInk.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(influence.evidence.title)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.pulseMuted)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
    }

    private func tint(for direction: InfluenceDirection) -> Color {
        switch direction {
        case .raises: .pulseCoralDark
        case .lowers: .pulseBlueDark
        case .distorts: .pulseAmberDark
        }
    }

    @Environment(\.dismiss) private var dismiss
    let definition: MetricDefinition

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("metricInfo.unit"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.pulseMuted)
                        Text(definition.unit)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pulseInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 18))

                    section(L("metricInfo.whatItIs"), definition.whatItIs)
                    section(L("metricInfo.howMeasured"), definition.howMeasured)
                    section(L("metricInfo.appPipeline"), definition.appPipeline)
                    section(L("metricInfo.scoreRule"), definition.scoreRule)

                    if !definition.influences.isEmpty {
                        influencesSection
                    }

                    if !definition.improvements.isEmpty {
                        MetricImprovementSection(definition: definition)
                    }

                    // 依据强度单独成块并带颜色：三项指标的底气差别很大，
                    // 混在正文里会被当成同一种「仅供参考」读过去。
                    VStack(alignment: .leading, spacing: 8) {
                        Label(definition.evidence.title, systemImage: evidenceSymbol)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(evidenceTint)
                        Text(definition.evidenceDetail)
                            .font(.subheadline)
                            .foregroundStyle(Color.pulseInk.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(evidenceBackground, in: RoundedRectangle(cornerRadius: 18))

                    Text(L("metricInfo.disclaimer"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
            }
            .background(Color.pulseSoft)
            .navigationTitle(definition.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("metricInfo.done")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func section(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            Text(body)
                .font(.subheadline)
                .foregroundStyle(Color.pulseInk.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine)
        }
    }

    private var evidenceSymbol: String {
        switch definition.evidence {
        case .consensus: "checkmark.seal"
        case .directional: "arrow.up.right.circle"
        case .productDefined: "exclamationmark.triangle"
        }
    }

    private var evidenceTint: Color {
        switch definition.evidence {
        case .consensus: Color.pulseMintDark
        case .directional: Color.pulseBlueDark
        case .productDefined: Color.pulseAmberDark
        }
    }

    private var evidenceBackground: Color {
        switch definition.evidence {
        case .consensus: Color.pulseMintSoft
        case .directional: Color.pulseBlueSoft
        case .productDefined: Color.pulseAmberSoft
        }
    }
}


/// 「能做什么」。和影响因素分开：那一节里有佩戴方式这类只会让读数失真的，
/// 混进建议等于让人去改善一个测量误差。
///
/// 每条后面跟依据强度——「规律有氧能降静息心率」和「睡前少看手机」不是同一种
/// 确定程度，不标出来读者会一视同仁。整节末尾那句免责不是仪式：这些是生活方式
/// 参考，不是医嘱，也不针对任何人当前的读数。
struct MetricImprovementSection: View {
    let definition: MetricDefinition

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("metricInfo.improvements"))
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            ForEach(definition.improvements) { improvement in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "checkmark.circle")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.pulseMintDark)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(improvement.text(for: definition.topic))
                            .font(.subheadline)
                            .foregroundStyle(Color.pulseInk.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(improvement.evidence.title)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.pulseMuted)
                    }
                }
            }
            Text(L("metricInfo.improvementsDisclaimer"))
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
    }
}
