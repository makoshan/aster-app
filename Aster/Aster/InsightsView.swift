import SwiftUI

struct InsightsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showDataNote = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // No "PULSE DIARY" eyebrow: the user is already inside the app.
                // The missing-is-not-zero promise moves into the ❓ so it stops
                // taking two lines on every visit.
                HStack(alignment: .firstTextBaseline) {
                    Text(L("insights.title"))
                        .font(.largeTitle.bold())
                        .foregroundStyle(Color.pulseInk)
                    Spacer()
                    // 只有已经在设置里同意过自动分析的人才看得到这个按钮：
                    // 一个光秃秃的刷新图标不足以让人意识到它会把健康数据
                    // 发出去，同意这件事只在设置页发生一次。
                    if store.autoDailyInsightEnabled {
                        Button {
                            Task { await store.refreshAgentInsight(force: true) }
                        } label: {
                            if store.isRefreshingAgentInsight {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.body)
                                    .foregroundStyle(Color.pulseMintDark)
                            }
                        }
                        .disabled(store.isRefreshingAgentInsight)
                        .accessibilityLabel(L("insights.regenerateAI"))
                    }
                    Button {
                        showDataNote.toggle()
                    } label: {
                        Image(systemName: "questionmark.circle")
                            .font(.body)
                            .foregroundStyle(Color.pulseMuted)
                    }
                    .accessibilityLabel(L("insights.dataSourceLabel"))
                }
                if showDataNote {
                    Text(L("insights.dataSourceNote"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error = store.agentInsightErrorMessage {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(Color.pulseAmberDark)
                        .fixedSize(horizontal: false, vertical: true)
                }

                statusSummary
                recordSummary

                if hasStructuredInsight {
                    structuredInsight
                } else if store.state.hasRealHealthData, store.state.hasRecoveryScore {
                    VStack(alignment: .leading, spacing: 12) {
                        Label(patternTitle, systemImage: "sparkles")
                            .font(.headline)
                            .foregroundStyle(Color.pulseMintDark)
                        Text(patternBody)
                            .font(.body)
                            .foregroundStyle(Color.pulseInk)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            // 判别走语义来源，不比对 detail 的文案：detail 是构造时
                            // 语言的产物，多源日还会被改写成口径摘要。上一版的
                            // `detail == "实时"` 就是这么被自己人的一次文案改动打中，
                            // 整排芯片静默消失，没有任何报错。
                            ForEach(
                                store.state.metrics
                                    .filter { $0.resolvedSource == .live }
                                    .prefix(3)
                            ) { metric in
                                // `title` 是随状态写盘的回落值，切语言不跟着变；
                                // 展示一律走 displayTitle。
                                Text("\(metric.displayTitle) \(metric.value)")
                                    .font(.caption2)
                                    .foregroundStyle(Color.pulseMuted)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .background(Color.pulseSoft, in: Capsule())
                            }
                        }
                        insightProvenance
                    }
                    .padding(18)
                    .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20)
                            .stroke(Color.pulseLine)
                    }
                } else {
                    ContentUnavailableView {
                        Label(L("insights.noRealInsights"), systemImage: "chart.bar.xaxis")
                    } description: {
                        Text(L("insights.noRealInsightsDesc"))
                    } actions: {
                        Button(L("insights.connectGoogleFitbit")) {
                            store.selectedTab = .profile
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.pulseMint)
                    }
                    .padding(.vertical, 16)
                }

                if !store.isMockAccount,
                   store.state.hasRealHealthData,
                   !store.autoDailyInsightEnabled
                {
                    aiAnalysisInvitation
                }

                // With no records at all, a four-row breakdown of zeros just
                // restates the "今日记录 0" tile above it.
                if !store.todayTimeline.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(L("insights.recordBreakdown"))
                            .font(.headline)
                            .foregroundStyle(Color.pulseInk)
                        ForEach(TimelineKind.allCases, id: \.rawValue) { kind in
                            let count = store.todayTimeline.filter { $0.kind == kind }.count
                            if count > 0 {
                                HStack {
                                    Label(kind.label, systemImage: kind.symbol)
                                        .font(.subheadline)
                                        .foregroundStyle(Color.pulseInk)
                                    Spacer()
                                    Text("\(count)")
                                        .font(.headline)
                                        .foregroundStyle(Color.pulseMintDark)
                                }
                            }
                        }
                    }
                    .padding(18)
                    .background(Color.pulseSoft, in: RoundedRectangle(cornerRadius: 20))
                }

                VStack(alignment: .leading, spacing: 0) {
                    Text(L("insights.detailedMetrics"))
                        .font(.headline)
                        .foregroundStyle(Color.pulseInk)
                        .padding(16)
                    NavigationLink {
                        SleepDetailView()
                    } label: {
                        detailLink(L("insights.detailSleep"), "moon.stars.fill", .pulseBlueDark)
                    }
                    Divider().padding(.leading, 58)
                    NavigationLink {
                        NutritionDetailView()
                    } label: {
                        detailLink(L("insights.detailNutrition"), "fork.knife", .pulseMintDark)
                    }
                    Divider().padding(.leading, 58)
                    NavigationLink {
                        BiomarkersView()
                    } label: {
                        detailLink(L("insights.detailBiomarkers"), "waveform.path.ecg", .pulseBlueDark)
                    }
                }
                .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
                .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine) }

                Text(L("insights.medicalDisclaimer"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            }
            .padding(20)
        }
        .background(Color.pulseBackground)
        .navigationBarHidden(true)
    }

    private var mealCount: Int {
        store.todayTimeline.filter { $0.kind == .meal }.count
    }

    private var statusSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("insights.todayStatus"))
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "heart.text.square.fill")
                    .font(.title2)
                    .foregroundStyle(Color.pulseMintDark)
                    .frame(width: 44, height: 44)
                    .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(
                            store.state.hasRecoveryScore
                                ? "\(store.state.recovery.score)"
                                : "—"
                        )
                        .font(.title.bold())
                        .foregroundStyle(Color.pulseInk)
                        Text("/ 100")
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                    }
                    Text(store.state.hasRecoveryScore ? store.state.recovery.displayStatus : L("insights.notEnoughData"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseMintDark)
                }
                Spacer()
            }
            Text(
                store.state.hasRecoveryScore
                    ? L("insights.recoveryScoreNote")
                    : L("insights.recoveryScoreNeeds")
            )
            .font(.caption)
            .foregroundStyle(Color.pulseMuted)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine) }
    }

    /// 有真实数据但没开自动分析时的入口。写清代价（数据会离开设备、
    /// 用你自己的 Key）而不是只写好处，用户才能真的做选择。
    private var aiAnalysisInvitation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L("insights.aiInviteTitle"), systemImage: "sparkles")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
            Text(
                store.aiProviderConfiguration.kind == .local
                    ? L("insights.aiInviteLocal")
                    : L("insights.aiInviteConfigured", "\(store.aiProviderConfiguration.kind.title)")
            )
            .font(.caption)
            .foregroundStyle(Color.pulseMuted)
            .fixedSize(horizontal: false, vertical: true)
            Button(L("insights.aiInviteButton")) {
                store.selectedTab = .profile
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(Color.pulseMint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine) }
    }

    private var recordSummary: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("insights.todayRecords"))
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            HStack(spacing: 10) {
                recordMetric(
                    value: "\(store.todayTimeline.count)",
                    label: L("insights.allRecords"),
                    symbol: "clock"
                )
                recordMetric(
                    value: "\(mealCount)",
                    label: L("insights.meals"),
                    symbol: "fork.knife"
                )
            }
        }
    }

    private var hasStructuredInsight: Bool {
        (store.agentInsightIsLive || store.isMockAccount)
            && !(store.agentInsightFindings.isEmpty && store.agentInsightActions.isEmpty)
    }

    /// 这几句话是谁写的、什么时候写的、为此发送了哪些字段——AI 生成的
    /// 建议必须能一眼溯源，否则和本机规则文案在页面上长得一模一样。
    @ViewBuilder
    private var insightProvenance: some View {
        if let snapshot = store.agentInsightSnapshot {
            VStack(alignment: .leading, spacing: 4) {
                Text(
                    L("insights.provenanceGenerated", "\(snapshot.providerLabel)", "\(snapshot.generatedAt.pulseFormatted(date: .omitted, time: .shortened))")
                )
                if !snapshot.sharedFields.isEmpty {
                    Text(L("insights.provenanceSent", "\(snapshot.sharedFields.joined(separator: "、"))"))
                }
                if snapshot.providerLabel != L("ai.provider.local") {
                    Text(L("insights.aiMayErr"))
                }
            }
            .font(.caption2)
            .foregroundStyle(Color.pulseMuted)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// CareX-style three-part insight: one-line conclusion → 关键发现 cards
    /// that each cite a real observation → 建议 cards with doable actions.
    /// Replaces the markdown-paragraph style whenever the backend returns
    /// structured sections.
    private var structuredInsight: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Label(store.agentInsightTitle, systemImage: "sparkles")
                    .font(.headline)
                    .foregroundStyle(Color.pulseMintDark)
                Text(store.agentInsightBody)
                    .font(.body)
                    .foregroundStyle(Color.pulseInk)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    ForEach(store.agentInsightEvidence.prefix(3), id: \.self) { evidence in
                        Text(evidence)
                            .font(.caption2)
                            .foregroundStyle(Color.pulseMuted)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(Color.pulseSoft, in: Capsule())
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 20))

            if !store.agentInsightFindings.isEmpty {
                Label(L("insights.keyFindings"), systemImage: "waveform.path.ecg")
                    .font(.headline)
                    .foregroundStyle(Color.pulseInk)
                ForEach(store.agentInsightFindings, id: \.title) { finding in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(finding.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pulseInk)
                        Text(finding.detail)
                            .font(.footnote)
                            .foregroundStyle(Color.pulseMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16).stroke(Color.pulseLine)
                    }
                }
            }

            if !store.agentInsightActions.isEmpty {
                Label(L("insights.todaySuggestion"), systemImage: "scope")
                    .font(.headline)
                    .foregroundStyle(Color.pulseInk)
                ForEach(store.agentInsightActions, id: \.title) { action in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(action.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pulseInk)
                        if let detail = action.detail, !detail.isEmpty {
                            Text(detail)
                                .font(.footnote)
                                .foregroundStyle(Color.pulseMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16).stroke(Color.pulseLine)
                    }
                }
            }

            if let question = store.agentInsightFollowUpQuestion,
               !store.agentInsightQuickReplies.isEmpty
            {
                followUpQuestionSection(question)
            }

            insightFeedbackRow
            insightProvenance

            if store.showsMockAttribution {
                Text(L("insights.mockAttribution"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            }
        }
    }

    /// 模型主动抛回来的一句追问。快捷回答只预填进教练，用户仍可编辑，
    /// 再主动发送；模型原问题只留在本机上下文卡。
    private func followUpQuestionSection(_ question: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(question, systemImage: "bubble.left.and.bubble.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
            HStack(spacing: 8) {
                ForEach(store.agentInsightQuickReplies, id: \.self) { reply in
                    Button {
                        store.answerAgentInsightFollowUp(reply)
                    } label: {
                        Text(reply)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.pulseMintDark)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.pulseMintSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                }
                Spacer()
                Button {
                    store.openAgentInsightFollowUp()
                } label: {
                    Label(L("insights.continueChat"), systemImage: "arrow.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseMuted)
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
            }
        }
        .padding(14)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).stroke(Color.pulseLine) }
    }

    /// 纯本机的一次性评价，不发给任何服务器、不影响下次怎么生成分析。
    /// 只在真的有一条云端分析时出现——本机规则拼的句子没有"评价"这个概念。
    @ViewBuilder
    private var insightFeedbackRow: some View {
        if let snapshot = store.agentInsightSnapshot {
            HStack(spacing: 10) {
                Text(L("insights.feedbackPrompt"))
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
                Button {
                    store.rateAgentInsight(.helpful)
                } label: {
                    Image(
                        systemName: snapshot.rating == .helpful
                            ? "hand.thumbsup.fill" : "hand.thumbsup"
                    )
                    .foregroundStyle(
                        snapshot.rating == .helpful
                            ? Color.pulseMintDark : Color.pulseMuted
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("insights.helpful"))
                Button {
                    store.rateAgentInsight(.notHelpful)
                } label: {
                    Image(
                        systemName: snapshot.rating == .notHelpful
                            ? "hand.thumbsdown.fill" : "hand.thumbsdown"
                    )
                    .foregroundStyle(
                        snapshot.rating == .notHelpful
                            ? Color.pulseCoralDark : Color.pulseMuted
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("insights.notHelpful"))
                Spacer()
            }
        }
    }

    private var patternTitle: String {
        store.state.recovery.score >= 75 ? L("insights.patternTitleGood") : L("insights.patternTitleLow")
    }

    private var patternBody: String {
        if store.state.recovery.score >= 75 {
            L("insights.patternBodyGood")
        } else {
            L("insights.patternBodyLow")
        }
    }

    private func recordMetric(
        value: String,
        label: String,
        symbol: String
    ) -> some View {
        VStack(spacing: 7) {
            Image(systemName: symbol)
                .foregroundStyle(Color.pulseMintDark)
            Text(value)
                .font(.title3.bold())
                .foregroundStyle(Color.pulseInk)
            Text(label)
                .font(.caption2)
                .foregroundStyle(Color.pulseMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 15)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 17))
        .overlay {
            RoundedRectangle(cornerRadius: 17)
                .stroke(Color.pulseLine)
        }
    }

    private func detailLink(
        _ title: String,
        _ symbol: String,
        _ color: Color
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: 30)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
        }
        .padding(14)
    }
}

private extension TimelineKind {
    var label: String {
        switch self {
        case .meal: L("insights.kindMeal")
        case .calendar: L("insights.kindCalendar")
        case .movement: L("insights.kindMovement")
        case .caffeine: L("insights.kindCaffeine")
        }
    }

    var symbol: String {
        switch self {
        case .meal: "fork.knife"
        case .calendar: "calendar"
        case .movement: "figure.walk"
        case .caffeine: "cup.and.saucer"
        }
    }
}
