import PhotosUI
import SwiftUI
import UIKit

struct CoachView: View {
    private static let messageBottomID = "coach-message-bottom"

    @EnvironmentObject private var store: AppStore
    @StateObject private var speech = SpeechInputService()
    @State private var prompt = ""
    @State private var appliedCoachLaunchContext: CoachLaunchContext?
    @State private var photoItem: PhotosPickerItem?
    /// 医疗文档走单独的选择器，因为它和「附加图片」是两件不同的事：
    /// 这条路径下照片本身永远不会离开设备，只有识别出的文字会——所以
    /// 不能复用同一个 `photoItem`，那样没法区分该走哪条处理逻辑。
    @State private var documentPhotoItem: PhotosPickerItem?
    @State private var showMedicalDocumentPicker = false
    @State private var isReadingImage = false
    @State private var pendingImageAttachment: AIImageAttachment?
    @State private var pendingImagePreview: UIImage?
    @State private var pendingHealthDataGrant: AIHealthDataGrant?
    @State private var isDataScopeExpanded = false
    @State private var showHealthDataAuthorization = false
    @State private var showImageUploadConfirmation = false
    @State private var showClearHistoryConfirmation = false
    /// 按下麦克风那一刻输入框里已有的文字。语音结果追加在它后面，
    /// 而不是整段覆盖——先打了半句再改用口述，不该把打好的字吃掉。
    @State private var promptBeforeDictation = ""
    #if DEBUG
    @State private var didRunQACoachRequest = false
    #endif
    /// 底部哨兵可见 = 用户停在底部。不可见就说明他在翻历史，别自动滚。
    /// 滚动策略是正式功能，不能锁在 DEBUG 里——Release 归档会编不过。
    @State private var isAtTranscriptBottom = true
    @State private var hasRenderedTranscript = false
    @FocusState private var isPromptFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            messages
            if let action = store.pendingAgentAction {
                actionConfirmation(action)
            } else if let receipt = store.lastAgentActionReceipt {
                actionReceipt(receipt)
            }
            inputBar
        }
        .background(Color.pulseSoft)
        .navigationBarHidden(true)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(L("coach.dismissKeyboard")) {
                    isPromptFocused = false
                }
                .fontWeight(.semibold)
            }
        }
        .onChange(of: speech.transcript) { _, value in
            guard !value.isEmpty else { return }
            prompt = DictationInput.merged(
                base: promptBeforeDictation,
                dictation: value
            )
        }
        .onChange(of: prompt) { _, value in
            guard let pendingHealthDataGrant else { return }
            if !pendingHealthDataGrant.authorizes(
                prompt: value,
                recipient: store.aiProviderConfiguration.kind
            ) {
                self.pendingHealthDataGrant = nil
            }
        }
        .onAppear {
            if store.consumeMedicalDocumentPickerRequest() {
                showMedicalDocumentPicker = true
            }
            applyCoachLaunchContext()
            if ProcessInfo.processInfo.arguments.contains("--focus-coach-input") {
                isPromptFocused = true
            }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--qa-coach-sleep-request"),
               !didRunQACoachRequest
            {
                didRunQACoachRequest = true
                let qaPrompt = L("coach.qa.sleepPrompt")
                // QA launches are intentionally repeatable. Clear the prior
                // QA transcript so the simulator never looks like it sent
                // the same question three times.
                if store.state.coachMessages.contains(where: {
                    $0.role == .user && $0.content == qaPrompt
                }) {
                    store.clearCoachHistory()
                }
                prompt = qaPrompt
                Task {
                    try? await Task.sleep(for: .milliseconds(700))
                    send()
                }
            }
            #endif
        }
        .onChange(of: store.coachLaunchContext?.id) { _, _ in
            applyCoachLaunchContext()
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { await readImage(item) }
        }
        .onChange(of: documentPhotoItem) { _, item in
            guard let item else { return }
            Task { await readMedicalDocument(item) }
        }
        .photosPicker(
            isPresented: $showMedicalDocumentPicker,
            selection: $documentPhotoItem,
            matching: .images
        )
        .sheet(isPresented: $showHealthDataAuthorization) {
            let request = store.pendingAIHealthDataRequest
            NavigationStack {
                AIHealthDataAuthorizationView(
                    recipient: request?.recipient
                        ?? store.aiProviderConfiguration.kind,
                    prompt: request?.originalPrompt ?? prompt,
                    capabilities: HealthEvidencePacket.make(from: store.state)
                        .availableAICapabilities,
                    initialSelection: request?.requestedCapabilities
                        ?? store.coachLaunchContext?.requestedCapabilities
                        ?? []
                ) { grant in
                    showHealthDataAuthorization = false
                    if request != nil {
                        Task {
                            _ = await store.approvePendingAIHealthDataRequest(
                                with: grant
                            )
                        }
                    } else {
                        pendingHealthDataGrant = grant
                    }
                }
            }
        }
        .alert(
            L("coach.sendImageAlertTitle", store.aiProviderConfiguration.kind.title),
            isPresented: $showImageUploadConfirmation
        ) {
            Button(L("coach.cancel"), role: .cancel) {}
            Button(L("coach.sendThisTimeOnly")) {
                performSend()
            }
        } message: {
            Text(L("coach.imageUploadMessage"))
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image("MascotGreet")
                .resizable()
                .scaledToFit()
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("coach.title"))
                    .font(.title2.bold())
                    .foregroundStyle(Color.pulseInk)
                Label(
                    store.aiProviderConfiguration.kind == .custom
                        ? L("coach.customProviderConnected")
                        : store.aiProviderConfiguration.kind.title,
                    systemImage: store.aiProviderConfiguration.kind == .local
                        ? "iphone.and.arrow.forward"
                        : "cloud"
                )
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
            }
            Spacer()
            // 头部只保留固定的两个位置：清除对话（有历史时出现）和设置。
            // 不再放随焦点出现的"收起键盘"按钮——键盘工具条里已有"收起"，
            // 头部图标位置来回换会让破坏性的垃圾桶更容易被误触。
            if !store.state.coachMessages.isEmpty {
                Button {
                    showClearHistoryConfirmation = true
                } label: {
                    Image(systemName: "trash")
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityLabel(L("coach.clearHistory"))
                .confirmationDialog(
                    L("coach.clearHistoryConfirmTitle"),
                    isPresented: $showClearHistoryConfirmation,
                    titleVisibility: .visible
                ) {
                    Button(L("coach.clearHistory"), role: .destructive) {
                        store.clearCoachHistory()
                    }
                    Button(L("coach.keep"), role: .cancel) {}
                } message: {
                    Text(L("coach.clearHistoryMessage"))
                }
            }
            NavigationLink {
                AISettingsView()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.title3)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(L("coach.aiSettings"))
        }
        .foregroundStyle(Color.pulseInk)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color.pulseSurface)
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    if let context = store.coachLaunchContext {
                        coachLaunchContextCard(context)
                    }
                    if let primaryAction = store.agentInsightActions.first {
                        currentActionContext(primaryAction)
                    }
                    // Mini-Pi 本机洞察卡：只显示最新一张。规则产 facts、
                    // 模板改写、频控放行——全程不出本机。
                    if let card = store.state.agentCards.last {
                        agentCardView(card)
                    }
                    if store.state.coachMessages.isEmpty,
                       store.streamingCoachMessage == nil,
                       store.coachLaunchContext == nil {
                        welcome
                    }
                    ForEach(store.state.coachMessages) { message in
                        messageBubble(message)
                            .id(message.id)
                    }
                    if let message = store.streamingCoachMessage {
                        messageBubble(message, parsesMarkdown: false, isStreaming: true)
                            .id(message.id)
                    }
                    if let request = store.pendingAIHealthDataRequest {
                        healthDataRequestCard(request)
                    }
                    if store.isSendingCoachMessage, store.streamingCoachMessage == nil {
                        HStack {
                            ProgressView()
                            Text(L("coach.generating"))
                            Spacer()
                        }
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .padding(14)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier(Self.thinkingIndicatorIdentifier)
                    }
                    if let error = store.aiErrorMessage {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Color.pulseCoralDark)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .accessibilityIdentifier(Self.errorBannerIdentifier)
                            .background(
                                Color.pulseCoralSoft,
                                in: RoundedRectangle(cornerRadius: 14)
                            )
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(Self.messageBottomID)
                        .onAppear { isAtTranscriptBottom = true }
                        .onDisappear { isAtTranscriptBottom = false }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                guard !hasRenderedTranscript, !transcriptSnapshot.ids.isEmpty else { return }
                hasRenderedTranscript = true
                proxy.scrollTo(Self.messageBottomID, anchor: .bottom)
            }
            .onChange(of: transcriptSnapshot) { old, new in
                let decision = ChatScrollPolicy.decide(
                    old: old, new: new,
                    isAtBottom: isAtTranscriptBottom,
                    hasRendered: hasRenderedTranscript
                )
                hasRenderedTranscript = true
                guard decision != .none else { return }
                Task { @MainActor in
                    await Task.yield()
                    withAnimation(decision == .animated ? .easeOut(duration: 0.2) : nil) {
                        proxy.scrollTo(Self.messageBottomID, anchor: .bottom)
                    }
                }
            }
        }
    }

    /// 已完成的消息加上还在流的那条，合成一份给 `ChatScrollPolicy` 判定用的快照。
    private var transcriptSnapshot: ChatScrollPolicy.Snapshot {
        var ids = store.state.coachMessages.map(\.id)
        var lastLength = store.state.coachMessages.last?.content.count ?? 0
        if let streaming = store.streamingCoachMessage {
            ids.append(streaming.id)
            lastLength = streaming.content.count
        }
        return ChatScrollPolicy.Snapshot(ids: ids, lastContentLength: lastLength)
    }

    private func coachLaunchContextCard(_ context: CoachLaunchContext) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L("coach.context.ask"), systemImage: "bubble.left.and.bubble.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseMintDark)
                Spacer()
                Button {
                    if prompt == context.suggestedPrompt {
                        prompt = ""
                    }
                    appliedCoachLaunchContext = nil
                    store.clearCoachLaunchContext()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                }
                .frame(width: 44, height: 44)
                .accessibilityLabel(L("coach.context.dismiss"))
            }
            Text(context.title)
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            Text(context.detail)
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)
            Text(L("coach.context.localNote"))
                .font(.caption2)
                .foregroundStyle(Color.pulseMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 18))
    }

    private func currentActionContext(_ action: InsightAction) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(L("coach.topActionToday"), systemImage: "figure.walk")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.pulseMintDark)
            Text(action.title)
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            if let detail = action.detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            }
            HStack(spacing: 8) {
                actionQuestionButton(L("coach.whyThisAction"))
                actionQuestionButton(L("coach.adjustActionTime"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 18))
    }

    /// Mini-Pi 洞察卡。「来自本机规则」不是装饰：这张卡和云端 AI 无关，
    /// 用户该一眼分得清哪句话出过网、哪句没有。文案由 facts 按当前语言
    /// 重拼，切语言后旧卡跟着换，不回放生成时的快照。
    private func agentCardView(_ card: DeliveredAgentCard) -> some View {
        let draft = card.displayDraft()
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(L("coach.agentCard.origin"), systemImage: "lock.shield")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseBlueDark)
                Spacer()
                Button {
                    store.dismissAgentCard(id: card.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.pulseMuted)
                }
                .accessibilityLabel(L("coach.agentCard.dismiss"))
            }
            Text(draft.title)
                .font(.headline)
                .foregroundStyle(Color.pulseInk)
            Text(draft.body)
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
            if let actionLabel = draft.actionLabel {
                Button(actionLabel) {
                    routeAgentCard(card)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.pulseBlueDark)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.pulseSurface, in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.pulseBlueSoft, in: RoundedRectangle(cornerRadius: 18))
    }

    private func routeAgentCard(_ card: DeliveredAgentCard) {
        guard let effect = store.resolveAgentCardAction(card) else { return }
        switch effect {
        case .openProfile:
            store.selectedTab = .profile
        case .openWorkout:
            store.selectedTab = .workout
        case .prefillMoodQuestion:
            // 情绪与负荷对照：把问题填进输入框，让用户改完再发。
            prompt = L("coach.agentCard.moodPrompt")
            isPromptFocused = true
        }
    }

    private func actionQuestionButton(_ title: String) -> some View {
        Button(title) {
            prompt = title
            isPromptFocused = true
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(Color.pulseMintDark)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.pulseSurface, in: Capsule())
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("coach.keepMomentum"), systemImage: "sparkles")
                .font(.headline)
                .foregroundStyle(Color.pulseMintDark)
            if store.agentInsightActions.first != nil {
                // 建议正文已固定显示在页面顶部的 currentActionContext 里，
                // 这里只给切入问题，避免同屏重复同一条建议。
                Text(L("coach.startWithQuestions"))
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseInk)
            } else {
                Text(
                    store.aiProviderConfiguration.kind == .local
                        ? L("coach.localDefaultIntro")
                        : L(
                            "coach.cloudDefaultIntro",
                            store.aiProviderConfiguration.kind.title
                        )
                )
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseInk)
            }
            VStack(spacing: 8) {
                ForEach(coachSuggestions, id: \.self) { suggestion in
                    Button {
                        prompt = suggestion
                        isPromptFocused = true
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(suggestion)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 6)
                            Image(systemName: "arrow.up.left")
                                .font(.caption2)
                                .opacity(0.6)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseMintDark)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            Color.pulseMintSoft,
                            in: RoundedRectangle(cornerRadius: 14)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(L("coach.suggestionHint"))
                }
            }
            if !store.state.hasRealHealthData, !store.isMockAccount {
                Button {
                    store.selectedTab = .profile
                } label: {
                    Label(L("coach.connectPrompt"), systemImage: "link")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.pulseMint)
            }
            Label(L("coach.disclaimer"), systemImage: "cross.case")
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine) }
    }

    private var coachSuggestions: [String] {
        // 「能用说的补数据」是这里唯一猜不到的能力：其余几条都是提问，
        // 不给一个补记例句，忘戴手表的人只会以为那天的数据没救了。
        // 最后两条各示范一种「不给例句就永远想不到问」的能力：一条是
        // 关系型问题（拿两项数据对着算），一条是要求模型主动申请运动
        // 记录、给一份区别于最近记录的方案——两者都靠 request_health_data
        // 逐次授权兜底，不点这条建议永远不会自动发生。
        if store.agentInsightActions.first != nil {
            return [
                L("coach.suggestionForgotWatch"),
                L("coach.suggestionHowToStick"),
                L("coach.suggestionStressRHR"),
                L("coach.suggestionNewPlan"),
            ]
        }
        return [
            L("coach.suggestionAnalyzeSleep"),
            L("coach.suggestionForgotWatch"),
            L("coach.suggestionLunchSalad"),
            L("coach.suggestionStressRHR"),
            L("coach.suggestionNewPlan"),
        ]
    }

    /// UI 测试靠这些标识判断「服务端有推进」，不断言回复内容——内容不可预测。
    static let userBubbleIdentifier = "coachUserBubble"
    static let assistantBubbleIdentifier = "coachAssistantBubble"
    static let streamingBubbleIdentifier = "coachStreamingBubble"
    static let thinkingIndicatorIdentifier = "coachThinkingIndicator"
    static let errorBannerIdentifier = "coachErrorBanner"
    static let promptFieldIdentifier = "coachPromptField"
    static let sendButtonIdentifier = "coachSendButton"

    private func messageBubble(
        _ message: AIConversationMessage,
        parsesMarkdown: Bool = true,
        isStreaming: Bool = false
    ) -> some View {
        let identifier =
            isStreaming
            ? Self.streamingBubbleIdentifier
            : (message.role == .user
                ? Self.userBubbleIdentifier : Self.assistantBubbleIdentifier)
        return HStack(alignment: .bottom, spacing: 8) {
            if message.role == .user { Spacer(minLength: 42) }
            if message.role != .user {
                Image("MascotGreet")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 34, height: 34)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                formattedMessage(message, parsesMarkdown: parsesMarkdown)
                    .font(.body)
                    .foregroundStyle(Color.pulseInk)
                    .textSelection(.enabled)
                if let provider = message.displayProviderLabel {
                    Text(L("coach.messageSource", provider))
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                }
            }
            .padding(14)
            .background(
                message.role == .user ? Color.pulseBlueSoft : Color.pulseSurface,
                in: RoundedRectangle(cornerRadius: 18)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .stroke(
                        message.role == .user ? Color.clear : Color.pulseLine
                    )
            }
            if message.role != .user { Spacer(minLength: 42) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private func formattedMessage(
        _ message: AIConversationMessage,
        parsesMarkdown: Bool
    ) -> Text {
        guard
            parsesMarkdown,
            message.role != .user,
            // 默认的 markdown 解析会把单个换行并进上一行，本地教练的
            // 「观察/证据/缺失/可做」四段会被压成一团。保留空白符解析。
            let attributed = try? AttributedString(
                markdown: message.content,
                options: AttributedString.MarkdownParsingOptions(
                    interpretedSyntax: .inlineOnlyPreservingWhitespace
                )
            )
        else {
            return Text(message.content)
        }
        return Text(attributed)
    }

    private func actionConfirmation(_ action: PendingAgentAction) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L("coach.awaitingConfirmation"), systemImage: "hand.raised.fill")
                .font(.headline)
                .foregroundStyle(Color.pulseAmberDark)
            Text(action.title)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            // 每种补记落到的页面不一样：睡眠会动恢复分，时间线不会。
            // 只写一句笼统的「会更新身体指标」等于让人盲签。
            Text(action.effectSummary)
                .font(.caption)
                .foregroundStyle(Color.pulseInk)
                .fixedSize(horizontal: false, vertical: true)
            Text(L("coach.actionDisclaimer"))
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(L("coach.cancel"), role: .cancel) {
                    store.cancelPendingAgentAction()
                }
                .buttonStyle(.bordered)
                Button(L("coach.confirmWrite")) {
                    store.confirmPendingAgentAction()
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.pulseMintDark)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.pulseAmberSoft, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.pulseAmber.opacity(0.32))
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    private func healthDataRequestCard(
        _ request: PendingAIHealthDataRequest
    ) -> some View {
        let available = HealthEvidencePacket.make(from: store.state)
            .availableAICapabilities
        let requestedNames = available
            .filter { request.requestedCapabilities.contains($0.id) }
            .map(\.title)
        return VStack(alignment: .leading, spacing: 10) {
            Label(
                L("coach.recipientRequestsData", request.recipient.title),
                systemImage: "hand.raised.fill"
            )
            .font(.headline)
            .foregroundStyle(Color.pulseInk)
            Text(request.reason)
                .font(.subheadline)
                .foregroundStyle(Color.pulseInk)
            Text(L("coach.requestsUsingData", requestedNames.joined(separator: "、")))
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
            Text(L("coach.modelKnowsTypesOnly"))
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
            HStack {
                Button(L("coach.refuse"), role: .destructive) {
                    store.rejectPendingAIHealthDataRequest()
                }
                .buttonStyle(.bordered)
                Button(L("coach.reviewAndAuthorize")) {
                    showHealthDataAuthorization = true
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.pulseMintDark)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.pulseLine)
        }
    }

    private func actionReceipt(_ receipt: AgentActionReceipt) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.shield.fill")
                .foregroundStyle(Color.pulseMintDark)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("coach.written"))
                    .font(.subheadline.weight(.semibold))
                Text(receipt.title)
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .lineLimit(2)
            }
            Spacer()
            Button(L("coach.undoWrite")) {
                store.undoLastAgentAction()
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
            .accessibilityHint(L("coach.undoWriteHint"))
        }
        .padding(14)
        .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.pulseMint.opacity(0.3))
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    private var inputBar: some View {
        VStack(spacing: 9) {
            if pendingImagePreview != nil {
                imageAttachmentRow
            }
            if speech.isRecording {
                dictationRow
            }
            if store.aiProviderConfiguration.kind != .local {
                dataScopeRow
            }
            composerRow
            if let error = speech.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.pulseCoralDark)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(Color.pulseSurface)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.pulseLine)
                .frame(height: 1)
        }
        .animation(.easeOut(duration: 0.18), value: speech.isRecording)
        .animation(.easeOut(duration: 0.18), value: pendingHealthDataGrant?.id)
    }

    @ViewBuilder
    private var imageAttachmentRow: some View {
        if let image = pendingImagePreview {
            HStack(spacing: 10) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 46, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("coach.imageAttachment"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                    Text(L("coach.imageUploadOnSend", store.aiProviderConfiguration.kind.title))
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button {
                    pendingImageAttachment = nil
                    pendingImagePreview = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.pulseMuted)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(L("coach.removeImage"))
            }
            .padding(.leading, 8)
            .padding(.vertical, 6)
            .padding(.trailing, 2)
            .background(Color.pulseSoft, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).stroke(Color.pulseLine)
            }
        }
    }

    /// 录音时给一条明确的状态条。只有麦克风图标变红，用户看不出
    /// 系统到底在不在听，也不知道识别出来的字会落到哪里。
    private var dictationRow: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(Color.pulseCoral)
                .frame(width: 8, height: 8)
            Text(L("coach.listening"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.pulseCoralDark)
            Spacer(minLength: 6)
            Button(L("coach.stop")) {
                speech.stop()
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.pulseCoralDark)
            .frame(minHeight: 32)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pulseCoralSoft, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    /// 默认只占一行；详细范围和修改入口按需展开，避免挤压输入框。
    private var dataScopeRow: some View {
        // 「默认全给」开着时这次也是带数据发的，只是没走那张卡。条上写
        // 「本次不发送健康数值」就是在骗人——用户照着它判断，会以为模型
        // 手上什么都没有。
        let granted = pendingHealthDataGrant ?? store.blanketGrant(for: prompt)
        let names = granted.map(grantedCapabilityNames(for:)) ?? []
        return VStack(alignment: .leading, spacing: 7) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) {
                    isDataScopeExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(
                        systemName: granted == nil
                            ? "lock.shield"
                            : "checkmark.shield.fill"
                    )
                    Text(scopeSummary(granted: granted, names: names))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(
                        granted == nil
                            ? Color.pulseMuted
                            : Color.pulseMintDark
                    )
                    Spacer(minLength: 0)
                    Image(
                        systemName: isDataScopeExpanded
                            ? "chevron.up"
                            : "chevron.down"
                    )
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.pulseMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("coach.dataScopeDetails"))
            .accessibilityValue(
                granted == nil
                    ? L("coach.dataScopeCompactNoValues")
                    : L("coach.selectedDataSummary", "\(names.count)")
            )

            if isDataScopeExpanded {
                if granted == nil {
                    Text(L("coach.dataScopeNoValues"))
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(
                        L(
                            "coach.dataScopeWithValues",
                            "\(names.count)",
                            names.joined(separator: L("coach.listSeparator"))
                        )
                    )
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                Button {
                    guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        store.aiErrorMessage = L("coach.inputRequired")
                        return
                    }
                    isPromptFocused = false
                    showHealthDataAuthorization = true
                } label: {
                    Label(
                        granted == nil
                            ? L("coach.chooseDataToSend")
                            : L(
                                "coach.selectedDataSummary",
                                "\(granted?.selectedCapabilities.count ?? 0)"
                            ),
                        systemImage: granted == nil ? "plus.circle" : "slider.horizontal.3"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(
                        granted == nil ? Color.pulseInk : Color.pulseMintDark
                    )
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        granted == nil ? Color.pulseSoft : Color.pulseMintSoft,
                        in: Capsule()
                    )
                    .overlay {
                        Capsule().stroke(
                            granted == nil
                                ? Color.pulseLine
                                : Color.pulseMint.opacity(0.4)
                        )
                    }
                }
                .buttonStyle(.plain)
                if granted != nil {
                    Button {
                        pendingHealthDataGrant = nil
                    } label: {
                        Text(L("coach.withdraw"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.pulseCoralDark)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("coach.cancelDataAuth"))
                }
                Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var composerRow: some View {
        let readingImage = isReadingImage
        let canSend = !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || pendingImageAttachment != nil
        return HStack(alignment: .bottom, spacing: 6) {
            PhotosPicker(selection: $photoItem, matching: .images) {
                if readingImage {
                    ProgressView()
                } else {
                    Image(systemName: "photo")
                        .font(.title3)
                        .foregroundStyle(Color.pulseMuted)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel(
                store.aiProviderConfiguration.kind == .local
                    ? L("coach.importAndReadImage")
                    : L("coach.addImageToSend")
            )

            // 和上面那个「图片」按钮的区别：这条路径下照片本身永远
            // 不上传，只有本机识别出的文字会进输入框——发送前你还能
            // 像改一条普通消息一样先看一遍、删掉不想给的部分。
            PhotosPicker(selection: $documentPhotoItem, matching: .images) {
                if readingImage {
                    ProgressView()
                } else {
                    Image(systemName: "doc.text.viewfinder")
                        .font(.title3)
                        .foregroundStyle(Color.pulseMuted)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel(L("coach.parseReportHint"))

            TextField(L("coach.promptPlaceholder"), text: $prompt, axis: .vertical)
                .accessibilityIdentifier(Self.promptFieldIdentifier)
                .lineLimit(1...5)
                .focused($isPromptFocused)
                .submitLabel(.send)
                .onSubmit(send)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.pulseSoft, in: RoundedRectangle(cornerRadius: 18))
                .overlay {
                    RoundedRectangle(cornerRadius: 18)
                        .stroke(
                            isPromptFocused
                                ? Color.pulseMint.opacity(0.55)
                                : Color.pulseLine,
                            lineWidth: isPromptFocused ? 1.5 : 1
                        )
                }
                .animation(.easeOut(duration: 0.16), value: isPromptFocused)

            Button {
                if speech.isRecording {
                    speech.stop()
                } else {
                    promptBeforeDictation = prompt
                    Task { await speech.toggle() }
                }
            } label: {
                Image(systemName: speech.isRecording ? "stop.circle.fill" : "mic.fill")
                    .font(.title3)
                    .foregroundStyle(
                        speech.isRecording ? Color.pulseCoralDark : Color.pulseMuted
                    )
            }
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel(
                speech.isRecording ? L("coach.stopRecording") : L("coach.startVoiceInput")
            )

            Button {
                send()
            } label: {
                ZStack {
                    Circle()
                        .fill(canSend ? Color.pulseMintDark : Color.pulseSoft)
                        .frame(width: 34, height: 34)
                    if store.isSendingCoachMessage {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(
                                canSend ? Color.pulseSurface : Color.pulseMuted
                            )
                    }
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .disabled(!canSend || store.isSendingCoachMessage)
            .animation(.easeOut(duration: 0.16), value: canSend)
            .accessibilityLabel(L("coach.send"))
            .accessibilityIdentifier(Self.sendButtonIdentifier)
        }
    }

    /// 条上那一句。三种情形要说三种话：什么都不带、这一次手动勾了几项、
    /// 「默认全给」带着全部加 90 天记录出去。
    private func scopeSummary(granted: AIHealthDataGrant?, names: [String]) -> String {
        guard granted != nil else { return L("coach.dataScopeCompactNoValues") }
        if pendingHealthDataGrant == nil {
            return L("coach.dataScopeBlanket", names.count)
        }
        return L("coach.selectedDataSummary", "\(names.count)")
    }

    private func grantedCapabilityNames(for grant: AIHealthDataGrant) -> [String] {
        HealthEvidencePacket.make(from: store.state)
            .availableAICapabilities
            .filter { grant.selectedCapabilities.contains($0.id) }
            .map(\.title)
    }

    private var grantedCapabilityNames: [String] {
        pendingHealthDataGrant.map(grantedCapabilityNames(for:)) ?? []
    }

    private func send() {
        speech.stop()
        isPromptFocused = false
        if pendingImageAttachment != nil,
           store.aiProviderConfiguration.kind != .local
        {
            showImageUploadConfirmation = true
        } else {
            performSend()
        }
    }

    private func performSend() {
        let text = prompt
        let attachment = pendingImageAttachment
        // 用自己配的模型并打开了「默认全给」时，不再要求先点那张授权卡：
        // 收件人是他自己指定的，逐次勾选保护的「别发错人」已经由配置本身
        // 回答了。手动勾过的仍然优先——那是这一次的明确取舍。
        let grant = pendingHealthDataGrant ?? store.blanketGrant(for: text)
        // 点了发送，输入框当场清空。原来是等整轮请求回来才清，模型答得慢
        // 或者这一轮以「需要授权」收尾时，输入框里还留着原话——用户以为
        // 没发出去，再按一次，于是同一句话发了两遍（真机上就是这么发生的）。
        // 失败时把原文放回去，不让人重打一遍。
        prompt = ""
        Task {
            let sent = await store.sendCoachMessage(
                text,
                imageAttachment: attachment,
                healthDataGrant: grant
            )
            if sent {
                appliedCoachLaunchContext = nil
                store.clearCoachLaunchContext()
                pendingImageAttachment = nil
                pendingImagePreview = nil
                pendingHealthDataGrant = nil
            } else if prompt.isEmpty {
                // 用户在等待期间没有另起一句时才还原，否则会盖掉他新打的字。
                prompt = text
            }
        }
    }

    private func applyCoachLaunchContext() {
        guard let context = store.coachLaunchContext else { return }
        let canReplacePrompt = prompt
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty || prompt == appliedCoachLaunchContext?.suggestedPrompt
        guard canReplacePrompt else { return }
        prompt = context.suggestedPrompt
        appliedCoachLaunchContext = context
        isPromptFocused = true
        // 带着具体请求进来（例如「问这份报告」）就直接把授权卡抬起来，
        // 但卡上仍然只是预勾选，发不发还是用户按那一下。
        if !context.requestedCapabilities.isEmpty {
            showHealthDataAuthorization = true
        }
    }

    private func readImage(_ item: PhotosPickerItem) async {
        isReadingImage = true
        defer {
            isReadingImage = false
            photoItem = nil
        }
        guard
            let data = try? await item.loadTransferable(type: Data.self),
            let image = UIImage(data: data)
        else {
            store.aiErrorMessage = L("coach.imageReadFailed")
            return
        }

        if store.aiProviderConfiguration.kind == .local {
            guard
                let text = try? await OnDeviceTextRecognizer.recognize(image),
                !text.isEmpty
            else {
                store.aiErrorMessage = L("coach.imageTextMissing")
                return
            }
            prompt = L("coach.imageTextPrompt", text)
            return
        }

        guard store.aiProviderConfiguration.supportsImageInput else {
            store.aiErrorMessage = AIProviderServiceError.imageInputUnsupported
                .localizedDescription
            return
        }
        guard
            let jpegData = image.boundedJPEGData(
                maxDimension: 1_600,
                compressionQuality: 0.76
            ),
            let attachment = AIImageAttachment(jpegData: jpegData)
        else {
            store.aiErrorMessage = L("coach.imageTooLarge")
            return
        }
        pendingImageAttachment = attachment
        pendingImagePreview = image
        store.aiErrorMessage = nil
        if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            prompt = L("coach.imageAnalyzePrompt")
        }
    }

    /// 化验单/体检报告识别。和 `readImage` 的关键区别：不管当前配的是
    /// 本地隐私模式还是云端模型，这条路径都先在本机做文字识别，
    /// 从头到尾不生成 `AIImageAttachment`——照片本身没有机会被发送。
    /// 识别结果落进输入框，用户发送前能像改任何一条消息一样先看一遍、
    /// 删掉不想给的部分，不需要再单独弹一次"确认发送图片"。
    private func readMedicalDocument(_ item: PhotosPickerItem) async {
        // 这条路径只产出文字，之前如果通过另一个按钮挂了图片附件，
        // 两条意图不该混在一起发送。
        pendingImageAttachment = nil
        pendingImagePreview = nil
        isReadingImage = true
        defer {
            isReadingImage = false
            documentPhotoItem = nil
        }
        guard
            let data = try? await item.loadTransferable(type: Data.self),
            let image = UIImage(data: data)
        else {
            store.aiErrorMessage = L("coach.imageReadFailed")
            return
        }
        guard
            let text = try? await OnDeviceTextRecognizer.recognize(image),
            !text.isEmpty
        else {
            store.aiErrorMessage = L("coach.medicalImageTextMissing")
            return
        }
        store.aiErrorMessage = nil
        prompt = L("coach.medicalDocumentPrompt", text)
    }
}

private struct AIHealthDataAuthorizationView: View {
    @Environment(\.dismiss) private var dismiss
    let recipient: AIProviderKind
    let prompt: String
    let capabilities: [AIDataCapability]
    /// 模型点名要的项。用来在行上打标，让用户看得出哪几项是被请求的、
    /// 哪几项是自己额外加的——两者的责任不一样。
    let requestedCapabilities: Set<AIDataCapabilityID>
    let onGrant: (AIHealthDataGrant) -> Void
    @State private var selectedCapabilities: Set<AIDataCapabilityID>

    init(
        recipient: AIProviderKind,
        prompt: String,
        capabilities: [AIDataCapability],
        initialSelection: Set<AIDataCapabilityID> = [],
        onGrant: @escaping (AIHealthDataGrant) -> Void
    ) {
        self.recipient = recipient
        self.prompt = prompt
        self.capabilities = capabilities
        requestedCapabilities = initialSelection
        self.onGrant = onGrant
        _selectedCapabilities = State(initialValue: initialSelection)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                requestSummary
                capabilityList
                boundaryNotes
            }
            .padding(16)
            .padding(.bottom, 132)
        }
        .background(Color.pulseSoft)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) { grantBar }
        .navigationTitle(L("coach.dataAuthTitle"))
        .navigationBarTitleDisplayMode(.inline)
        // 默认导航栏半透明，列表上滚会透出指标行、和「取消」按钮叠字。
        // 授权页是要用户逐字读的表面，标题栏必须不透底。
        .toolbarBackground(Color.pulseSoft, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("coach.cancel")) { dismiss() }
            }
        }
    }

    /// 授权前先把"谁、为了什么、有效多久"摆在最上面。逐项勾选之所以
    /// 成立，前提是用户知道自己在给谁勾。
    private var requestSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "hand.raised.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseAmberDark)
                Text(L("coach.thisRequest"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                Spacer()
            }
            summaryRow(label: L("coach.recipient"), value: recipient.title)
            VStack(alignment: .leading, spacing: 5) {
                Text(L("coach.purpose"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                Text(prompt)
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseInk)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(
                        Color.pulseSoft,
                        in: RoundedRectangle(cornerRadius: 12)
                    )
            }
            HStack(spacing: 7) {
                badge(L("coach.badge.once"), systemImage: "1.circle")
                badge(L("coach.badge.validFor"), systemImage: "clock")
                badge(L("coach.badge.notStored"), systemImage: "externaldrive.badge.xmark")
            }
        }
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine)
        }
    }

    private func summaryRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
            Spacer(minLength: 12)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
        }
    }

    private func badge(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color.pulseMintDark)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.pulseMintSoft, in: Capsule())
    }

    private var capabilityList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("coach.chooseDataToSend"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                Spacer()
                if !capabilities.isEmpty {
                    Button(
                        allSelected ? L("coach.deselectAll") : L("coach.selectAll")
                    ) {
                        selectedCapabilities = allSelected
                            ? []
                            : Set(capabilities.map(\.id))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseMintDark)
                    .frame(minHeight: 32)
                }
            }
            if capabilities.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("coach.noSelectableData"))
                        .font(.subheadline)
                        .foregroundStyle(Color.pulseInk)
                    Text(L("coach.noSelectableDataDetail"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
                .overlay {
                    RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine)
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(capabilities) { capability in
                        capabilityRow(capability)
                    }
                }
            }
        }
    }

    private func capabilityRow(_ capability: AIDataCapability) -> some View {
        let isSelected = selectedCapabilities.contains(capability.id)
        let isRequested = requestedCapabilities.contains(capability.id)
        return Button {
            if isSelected {
                selectedCapabilities.remove(capability.id)
            } else {
                selectedCapabilities.insert(capability.id)
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: capability.id.pulseIconName)
                    .font(.subheadline)
                    .foregroundStyle(capability.id.pulseIconColor)
                    .frame(width: 32, height: 32)
                    .background(
                        capability.id.pulseIconColor.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 9)
                    )
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(capability.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pulseInk)
                        if isRequested {
                            Text(L("coach.modelRequest"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.pulseAmberDark)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.pulseAmberSoft, in: Capsule())
                        }
                    }
                    Text("\(capability.valuePreview) · \(capability.source)")
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(
                        isSelected ? Color.pulseMintDark : Color.pulseMuted.opacity(0.5)
                    )
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                isSelected ? Color.pulseMintSoft : Color.pulseSurface,
                in: RoundedRectangle(cornerRadius: 16)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(
                        isSelected ? Color.pulseMint.opacity(0.45) : Color.pulseLine,
                        lineWidth: isSelected ? 1.5 : 1
                    )
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    private var boundaryNotes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L("coach.unselectedDataNotSent"), systemImage: "hand.raised")
            Label(
                L("coach.selectedDataDirectSend", recipient.title),
                systemImage: "arrow.up.forward.circle"
            )
        }
        .font(.caption)
        .foregroundStyle(Color.pulseMuted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine)
        }
    }

    /// 底部常驻的确认条：先复述这次到底要发出去哪几项，再给按钮。
    private var grantBar: some View {
        VStack(spacing: 9) {
            Text(selectionSummary)
                .font(.caption)
                .foregroundStyle(
                    selectedCapabilities.isEmpty ? Color.pulseMuted : Color.pulseInk
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                onGrant(
                    AIHealthDataGrant(
                        recipient: recipient,
                        prompt: prompt,
                        selectedCapabilities: selectedCapabilities
                    )
                )
            } label: {
                Text(L("coach.authorizeOnce"))
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.pulseMintDark)
            .disabled(selectedCapabilities.isEmpty)
        }
        .padding(16)
        .background(Color.pulseSurface)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.pulseLine).frame(height: 1)
        }
    }

    private var selectionSummary: String {
        let names = capabilities
            .filter { selectedCapabilities.contains($0.id) }
            .map(\.title)
        guard !names.isEmpty else {
            return capabilities.isEmpty
                ? L("coach.noDataToSend")
                : L("coach.noDataSelected")
        }
        return L(
            "coach.sendingDataSummary",
            "\(names.count)",
            names.joined(separator: L("coach.listSeparator"))
        )
    }

    private var allSelected: Bool {
        !capabilities.isEmpty
            && capabilities.allSatisfy { selectedCapabilities.contains($0.id) }
    }

}

private extension AIDataCapabilityID {
    /// 分类身份只体现在图标上：标题已经说明是什么数据，数值和文字保持中性。
    var pulseIconName: String {
        switch self {
        case .recoveryScore: "gauge.with.dots.needle.67percent"
        case .sleep: "bed.double.fill"
        case .hrv: "waveform.path.ecg"
        case .restingHeartRate: "heart.fill"
        case .steps: "figure.walk"
        case .meals: "fork.knife"
        case .weight: "scalemass"
        case .recentWorkouts: "figure.run"
        case .functionalAge: "figure.strengthtraining.functional"
        // 授权清单里每行都得认得出是哪项数据，和首页用同一套语义图标。
        case let .googleHealthMetric(id):
            PulseDesignSystem.Icon.googleHealthMetric(id: id)
        case .labReport: "doc.text.magnifyingglass"
        case .labIndex: "list.bullet.rectangle.portrait"
        }
    }

    var pulseIconColor: Color {
        switch self {
        case .recoveryScore, .steps: .pulseMint
        case .sleep, .hrv, .googleHealthMetric: .pulseBlue
        case .restingHeartRate: .pulseCoral
        case .meals, .weight, .recentWorkouts: .pulseAmber
        case .functionalAge: .pulseMint
        case .labIndex: .pulseCoral
        case .labReport: .pulseCoral
        }
    }
}
