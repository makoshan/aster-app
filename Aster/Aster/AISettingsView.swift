import SwiftUI

struct AISettingsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var kind: AIProviderKind = .local
    @State private var endpoint = ""
    @State private var model = ""
    @State private var apiKey = ""
    @State private var hasLoaded = false
    @State private var isTestingConnection = false
    @State private var configurationStatusMessage: String?
    @State private var configurationStatusIsError = false
    @State private var isConfirmingAgentDataClear = false
    @FocusState private var focusedField: Field?

    private enum Field {
        case endpoint
        case model
        case apiKey
    }

    var body: some View {
        Form {
            Section {
                Picker(L("ai.provider.picker"), selection: $kind) {
                    ForEach(AIProviderKind.availableInCurrentRelease) { provider in
                        Text(provider.title).tag(provider)
                    }
                }
                .onChange(of: kind) { _, newValue in
                    guard hasLoaded else { return }
                    applyPreset(for: newValue)
                    configurationStatusMessage = nil
                }
            } header: {
                Text(L("ai.byok.header"))
            } footer: {
                Text(L("ai.byok.footer"))
            }

            if kind != .local {
                Section(L("ai.endpoint.section")) {
                    TextField(L("ai.endpoint.url"), text: $endpoint)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .focused($focusedField, equals: .endpoint)
                    TextField(L("ai.endpoint.model"), text: $model)
                        .textInputAutocapitalization(.never)
                        .focused($focusedField, equals: .model)
                    SecureField(L("ai.endpoint.apiKey"), text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .focused($focusedField, equals: .apiKey)
                    if kind == .custom {
                        Button(L("ai.preset.button")) {
                            applyPreset(for: .custom)
                            configurationStatusMessage = nil
                        }
                    }
                    HStack {
                        Button(L("ai.test.button")) {
                            testConnection()
                        }
                        .disabled(!draftIsValid || isTestingConnection)
                        Spacer()
                        Button(L("ai.save.button")) {
                            saveConfiguration()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!draftIsValid || isTestingConnection)
                    }
                    if isTestingConnection {
                        ProgressView(L("ai.test.testing"))
                    } else if let configurationStatusMessage {
                        Label(
                            configurationStatusMessage,
                            systemImage: configurationStatusIsError
                                ? "xmark.circle"
                                : "checkmark.circle"
                        )
                        .font(.caption)
                        .foregroundStyle(
                            configurationStatusIsError
                                ? Color.pulseCoralDark
                                : Color.pulseMuted
                        )
                    }
                }

                if kind == .kimiCoding {
                    Section {
                        Label(
                            L("ai.kimi.defaultModel"),
                            systemImage: "bolt.horizontal.circle"
                        )
                        Label(
                            L("ai.kimi.imageCapability"),
                            systemImage: "photo"
                        )
                        Link(
                            L("ai.kimi.thirdPartyLink"),
                            destination: URL(
                                string: "https://www.kimi.com/help/kimi-code/third-party-agents"
                            )!
                        )
                    } header: {
                        Text(L("ai.kimi.header"))
                    } footer: {
                        Text(L("ai.kimi.footer"))
                    }
                }

                if kind == .gemini {
                    Section {
                        Label(
                            L("ai.gemini.endpoint"),
                            systemImage: "checkmark.shield"
                        )
                        Link(
                            L("ai.gemini.retentionLink"),
                            destination: URL(
                                string: "https://ai.google.dev/gemini-api/docs/zdr"
                            )!
                        )
                    } header: {
                        Text("Google Gemini")
                    } footer: {
                        Text(L("ai.gemini.footer"))
                    }
                }

                Section(L("ai.image.section")) {
                    Label(
                        configuredImageSupport
                            ? L("ai.image.supported")
                            : L("ai.image.textOnly"),
                        systemImage: configuredImageSupport
                            ? "checkmark.shield"
                            : "iphone.and.arrow.forward"
                    )
                    if kind == .qwen, !configuredImageSupport {
                        Text(L("ai.image.qwenHint"))
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                    }
                }

                // 自己配的模型：端点、模型、Key 都是用户自己的，数据直连他
                // 自己付费的服务商。这种情况下逐次勾选保护的是「别发错人」，
                // 而收件人已经由他自己指定——所以给一个默认全给的开关。
                //
                // 开关跟着这套配置走：换服务商、换端点、换模型都会作废它
                // （见 `AppStore.blanketGrantFingerprint`），不静默沿用到
                // 另一个收件人身上。
                if kind != .local {
                    Section {
                        Toggle(
                            L("ai.blanketGrant.toggle"),
                            isOn: Binding(
                                get: { store.blanketGrantEnabled },
                                set: { store.setBlanketGrant($0) }
                            )
                        )
                        .tint(Color.pulseMint)
                        if store.blanketGrantEnabled {
                            Label(L("ai.blanketGrant.scope"), systemImage: "tray.full")
                                .font(.footnote)
                            Label(L("ai.blanketGrant.stillLocal"), systemImage: "lock")
                                .font(.footnote)
                            Label(L("ai.blanketGrant.receipts"), systemImage: "list.bullet.rectangle")
                                .font(.footnote)
                        }
                    } header: {
                        Text(L("ai.blanketGrant.header"))
                    } footer: {
                        Text(L("ai.blanketGrant.footer"))
                    }
                }

                Section(L("ai.boundary.section")) {
                    Label(
                        L("ai.boundary.generalQuestion"),
                        systemImage: "text.bubble"
                    )
                    Label(
                        L("ai.boundary.perItemAuth"),
                        systemImage: "hand.raised"
                    )
                    Label(
                        L("ai.boundary.confirmBeforeSend"),
                        systemImage: "lock.shield"
                    )
                }
            }

            if store.aiProviderConfiguration.kind != .local {
                Section {
                    Toggle(
                        L("ai.auto.toggle"),
                        isOn: Binding(
                            get: { store.autoDailyInsightEnabled },
                            set: { store.setAutoDailyInsight($0) }
                        )
                    )
                    .tint(Color.pulseMint)
                    ForEach(autoInsightFields, id: \.self) { field in
                        Label(field, systemImage: "arrow.up.forward.circle")
                            .font(.footnote)
                    }
                    Label(
                        L("ai.auto.notSent"),
                        systemImage: "hand.raised"
                    )
                    .font(.footnote)
                    Label(
                        L("ai.auto.stressReminder"),
                        systemImage: "bell.badge"
                    )
                    .font(.footnote)
                    Toggle(
                        L("ai.briefing.toggle"),
                        isOn: Binding(
                            get: { store.dailyBriefingEnabled },
                            set: { store.setDailyBriefing($0) }
                        )
                    )
                    .tint(Color.pulseMint)
                    .disabled(!store.autoDailyInsightEnabled)
                    if store.dailyBriefingEnabled {
                        Label(
                            L("ai.briefing.location"),
                            systemImage: "location.circle"
                        )
                        .font(.footnote)
                        Label(
                            L("ai.briefing.cityName"),
                            systemImage: "mappin.and.ellipse"
                        )
                        .font(.footnote)
                        Label(
                            L("ai.briefing.timing"),
                            systemImage: "clock"
                        )
                        .font(.footnote)
                    }
                } header: {
                    Text(L("ai.auto.header"))
                } footer: {
                    Text(
                        L("ai.auto.footer", store.aiProviderConfiguration.kind.title)
                    )
                }
            }

            // Mini-Pi 透明区：监控了什么、攒了多少、怎么一键删掉。
            // 洞察卡要用户信得过，前提是这三个问题在设置里就有答案。
            Section(L("agent.settings.title")) {
                Label(L("agent.settings.scope"), systemImage: "eye")
                    .font(.footnote)
                Label(
                    L(
                        "agent.settings.status",
                        "\(store.state.agentEventLog.entries.count)",
                        "\(store.state.agentCards.count)"
                    ),
                    systemImage: "internaldrive"
                )
                .font(.footnote)
                Label(
                    L(
                        "agent.settings.runtimeStatus",
                        "\(miniPiSkillCount)",
                        "\(AgentToolRegistry.builtIn.descriptors.count)",
                        "\(store.state.agentToolAuditLog.entries.count)"
                    ),
                    systemImage: "point.3.connected.trianglepath.dotted"
                )
                .font(.footnote)
                NavigationLink {
                    MiniPiDiagnosticsView()
                } label: {
                    Label(
                        L("agent.settings.diagnostics"),
                        systemImage: "list.bullet.clipboard"
                    )
                }
                Button(L("agent.settings.clear"), role: .destructive) {
                    isConfirmingAgentDataClear = true
                }
                .confirmationDialog(
                    L("agent.settings.clearConfirmTitle"),
                    isPresented: $isConfirmingAgentDataClear,
                    titleVisibility: .visible
                ) {
                    Button(L("agent.settings.clearConfirmAction"), role: .destructive) {
                        store.clearAgentInsightData()
                    }
                } message: {
                    Text(L("agent.settings.clearConfirmDetail"))
                }
            }

            Section {
                Button(L("ai.reset.button"), role: .destructive) {
                    if store.resetAIConfiguration() {
                        dismiss()
                    }
                }
            } footer: {
                if kind != .local {
                    Text(L("ai.save.footer"))
                } else {
                    Text(L("ai.local.footer"))
                }
            }

            if let error = store.aiErrorMessage {
                Text(error).foregroundStyle(Color.pulseCoralDark)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(L("ai.nav.title"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: endpoint) { _, _ in configurationStatusMessage = nil }
        .onChange(of: model) { _, _ in configurationStatusMessage = nil }
        .onChange(of: apiKey) { _, _ in configurationStatusMessage = nil }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(L("ai.keyboard.done")) {
                    focusedField = nil
                }
                .fontWeight(.semibold)
            }
        }
        .onAppear {
            kind = store.aiProviderConfiguration.kind
            if kind != .local {
                endpoint = store.aiProviderConfiguration.baseURL.absoluteString
                model = store.aiProviderConfiguration.model
            }
            hasLoaded = true
        }
    }

    private func saveConfiguration() {
        focusedField = nil
        let saved = store.saveAIConfiguration(
            kind: kind,
            endpoint: endpoint,
            model: model,
            apiKey: apiKey
        )
        configurationStatusIsError = !saved
        configurationStatusMessage = saved ? L("ai.save.success") : nil
    }

    private func testConnection() {
        focusedField = nil
        isTestingConnection = true
        configurationStatusMessage = nil
        Task {
            let connected = await store.testAIConfiguration(
                kind: kind,
                endpoint: endpoint,
                model: model,
                apiKey: apiKey
            )
            isTestingConnection = false
            configurationStatusIsError = !connected
            configurationStatusMessage = connected
                ? L("ai.test.success")
                : L("ai.test.failure")
        }
    }

    private func applyPreset(for provider: AIProviderKind) {
        if provider == .local {
            focusedField = nil
            endpoint = ""
            model = ""
            return
        }
        endpoint = provider.defaultEndpoint ?? ""
        model = provider.defaultModel ?? ""
    }

    /// 逐条列出这次会发出去的字段名。没有数据的字段不列——列一个不会
    /// 发送的字段，和漏列一个会发送的字段一样是误导。
    private var autoInsightFields: [String] {
        let fields = AgentInsightInput.make(from: store.state).sharedFieldNames
        return fields.isEmpty ? [L("ai.auto.noData")] : fields
    }

    private var configuredImageSupport: Bool {
        guard kind != .local else { return false }
        return AIProviderConfiguration(
            kind: kind,
            endpoint: endpoint,
            model: model
        )?.supportsImageInput == true
    }

    private var draftIsValid: Bool {
        AIProviderConfiguration(
            kind: kind,
            endpoint: endpoint,
            model: model
        ) != nil
    }

    private var miniPiSkillCount: Int {
        (try? AgentSkillRegistry.builtIn().manifests.count) ?? 0
    }
}

private struct MiniPiDiagnosticsView: View {
    @EnvironmentObject private var store: AppStore

    private var manifests: [AgentSkillManifest] {
        (try? AgentSkillRegistry.builtIn().manifests) ?? []
    }

    var body: some View {
        List {
            Section(L("agent.diagnostics.skills")) {
                if manifests.isEmpty {
                    emptyRow
                } else {
                    ForEach(manifests, id: \.id) { manifest in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(skillLabel(manifest.id))
                                .font(.subheadline.weight(.semibold))
                            Text(
                                L(
                                    "agent.diagnostics.skillDetail",
                                    "\(manifest.version)",
                                    "\(manifest.maximumToolCalls)",
                                    manifest.allowedTools
                                        .sorted { $0.rawValue < $1.rawValue }
                                        .map(toolLabel)
                                        .sorted()
                                        .joined(separator: ", ")
                                )
                            )
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                        }
                    }
                }
            }

            Section(L("agent.diagnostics.events")) {
                if store.state.agentEventLog.entries.isEmpty {
                    emptyRow
                } else {
                    ForEach(store.state.agentEventLog.entries.reversed()) { event in
                        diagnosticRow(
                            title: eventLabel(event.kind),
                            detail: event.occurredAt.formatted(
                                date: .abbreviated, time: .shortened
                            ),
                            icon: "circle.dotted"
                        )
                    }
                }
            }

            Section(L("agent.diagnostics.tools")) {
                if store.state.agentToolAuditLog.entries.isEmpty {
                    emptyRow
                } else {
                    ForEach(store.state.agentToolAuditLog.entries.reversed()) { entry in
                        diagnosticRow(
                            title: toolLabel(entry.toolID),
                            detail: "\(toolStatusLabel(entry.status)) · \(skillLabel(entry.skillID))",
                            icon: entry.status == .succeeded
                                ? "checkmark.shield"
                                : "xmark.shield"
                        )
                    }
                }
            }

            Section(L("agent.diagnostics.runs")) {
                if store.state.miniPiRunSummaries.entries.isEmpty {
                    emptyRow
                } else {
                    ForEach(store.state.miniPiRunSummaries.entries.reversed()) { summary in
                        diagnosticRow(
                            title: skillLabel(summary.skillID),
                            detail: L(
                                "agent.diagnostics.runDetail",
                                runOutcome(summary.outcome),
                                summary.providerLabel,
                                toolSummary(summary),
                                summary.completedAt.pulseFormatted(date: .abbreviated, time: .shortened),
                                summary.sharedFields.isEmpty
                                    ? L("agent.diagnostics.sharedNothing")
                                    : summary.sharedFields.joined(separator: ", "),
                                summary.fallbackReason.map(fallbackReason) ?? ""
                            ),
                            icon: summary.outcome == .modelCard
                                ? "checkmark.circle"
                                : "arrow.uturn.backward.circle"
                        )
                    }
                }
            }

            Section(L("agent.diagnostics.cards")) {
                if store.state.agentCards.isEmpty {
                    emptyRow
                } else {
                    ForEach(store.state.agentCards.reversed()) { card in
                        diagnosticRow(
                            title: skillLabel(card.skillID),
                            detail: "\(card.createdAt.pulseFormatted(date: .abbreviated, time: .shortened))",
                            icon: "rectangle.stack.badge.person.crop"
                        )
                    }
                }
            }
        }
        .navigationTitle(L("agent.diagnostics.title"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var emptyRow: some View {
        Text(L("agent.diagnostics.empty"))
            .font(.footnote)
            .foregroundStyle(Color.pulseMuted)
    }

    private func diagnosticRow(
        title: String,
        detail: String,
        icon: String
    ) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            }
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(Color.pulseBlueDark)
        }
    }

    private func runOutcome(_ outcome: MiniPiRunOutcome) -> String {
        switch outcome {
        case .modelCard: L("agent.diagnostics.outcome.model")
        case .localFallback: L("agent.diagnostics.outcome.fallback")
        case .noCandidate: L("agent.diagnostics.outcome.none")
        }
    }

    private func fallbackReason(_ reason: MiniPiFallbackReason) -> String {
        L("agent.diagnostics.fallback.\(reason.rawValue)")
    }

    private func toolSummary(_ summary: MiniPiRunSummary) -> String {
        guard !summary.toolNames.isEmpty else {
            return L("agent.diagnostics.toolNone")
        }
        let denied = summary.fallbackReason == .grantDenied ? 1 : 0
        return L(
            "agent.diagnostics.toolList",
            summary.toolNames.map(miniPiToolLabel).joined(separator: ", "),
            "\(denied)"
        )
    }

    private func skillLabel(_ id: String?) -> String {
        guard let id else { return L("agent.diagnostics.skillUnknown") }
        switch id {
        case "sleep-recovery": return L("agent.diagnostics.skill.sleepRecovery")
        case "reminder-fatigue", "mini-pi.reminder-fatigue.v1": return L("agent.diagnostics.skill.reminderFatigue")
        case "recovery-training": return L("agent.diagnostics.skill.recoveryTraining")
        case "mood-streak", "mini-pi.mood-streak.v1": return L("agent.diagnostics.skill.moodStreak")
        case "stress-signal": return L("agent.diagnostics.skill.stressSignal")
        case "activity-gap", "mini-pi.activity-gap.v1": return L("agent.diagnostics.skill.activityGap")
        default: return L("agent.diagnostics.skillUnknown")
        }
    }

    private func toolLabel(_ tool: AgentToolID) -> String {
        L("agent.diagnostics.tool.\(tool.rawValue)")
    }

    private func miniPiToolLabel(_ name: String) -> String {
        switch name {
        case "load_skill": L("agent.diagnostics.miniPiTool.loadSkill")
        case "read_health_summary": L("agent.diagnostics.miniPiTool.readHealthSummary")
        case "compare_health_baseline": L("agent.diagnostics.miniPiTool.compareHealthBaseline")
        case "read_recent_activity": L("agent.diagnostics.miniPiTool.readRecentActivity")
        case "read_recent_mood": L("agent.diagnostics.miniPiTool.readRecentMood")
        case "read_weather_constraint": L("agent.diagnostics.miniPiTool.readWeatherConstraint")
        default: L("agent.diagnostics.toolUnknown")
        }
    }

    private func toolStatusLabel(_ status: AgentToolAuditStatus) -> String {
        L("agent.diagnostics.toolStatus.\(status.rawValue)")
    }

    private func eventLabel(_ event: DomainEventKind) -> String {
        L("agent.diagnostics.event.\(event.rawValue)")
    }
}
