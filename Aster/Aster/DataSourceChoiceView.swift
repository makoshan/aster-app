import SwiftUI

/// 引导流程的落点。以前这里直接把用户丢进整页「数据与权限」设置——
/// 刚点完"选择数据来源"就要面对偏好、五个数据源、iCloud、提醒、AI 模型、
/// 导出删除，既没有聚焦的下一步，也没有"完成"出口。这一页只回答一个问题：
/// 数据从哪来。连上之后再去设置页调其余的。
struct DataSourceChoiceView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var showGoogleConnectExplanation = false

    private var hasAnySource: Bool {
        store.googleHealthConnection == .connected ||
            store.healthConnection == .connected
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(
                    alignment: .leading,
                    spacing: PulseDesignSystem.Spacing.xl
                ) {
                    header

                    googleOption
                    appleHealthOption

                    if let message = store.integrationMessage {
                        Label(message, systemImage: store.integrationMessageSymbol)
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                            .padding(PulseDesignSystem.Spacing.md)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                Color.pulseSoft,
                                in: RoundedRectangle(cornerRadius: PulseDesignSystem.Radius.inlineCard)
                            )
                    }

                    Label(
                        L("dataSource.footnote.optional"),
                        systemImage: "checkmark.seal"
                    )
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(PulseDesignSystem.Spacing.xl)
            }
            .background(Color.pulseBackground.ignoresSafeArea())
            .navigationTitle(L("dataSource.title"))
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: PulseDesignSystem.Spacing.sm) {
                    Button {
                        dismiss()
                    } label: {
                        Text(hasAnySource ? L("dataSource.cta.done") : L("dataSource.cta.skip"))
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                        .padding(.vertical, PulseDesignSystem.Spacing.md)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(hasAnySource ? Color.pulseMint : Color.pulseSoft)
                    .foregroundStyle(hasAnySource ? Color.white : Color.pulseInk)

                    Text(L("dataSource.cta.footnote"))
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                }
                .padding(.horizontal, PulseDesignSystem.Spacing.xl)
                .padding(.bottom, PulseDesignSystem.Spacing.md)
                .background(.bar)
            }
            .sheet(isPresented: $showGoogleConnectExplanation) {
                GoogleConnectExplanationView {
                    showGoogleConnectExplanation = false
                    Task { await store.connectGoogleHealth() }
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: PulseDesignSystem.Spacing.sm) {
            Text(L("dataSource.header"))
                .font(.title2.weight(.bold))
                .foregroundStyle(Color.pulseInk)
            Text(L("dataSource.subheader"))
                .font(.subheadline)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var googleOption: some View {
        sourceCard(
            symbol: "waveform.path.ecg.rectangle",
            title: L("dataSource.google.title"),
            recommended: true,
            detail: L("dataSource.google.detail"),
            state: store.googleHealthConnection,
            busy: store.isConnectingGoogleHealth
        ) {
            if store.googleHealthConnection == .connected {
                Task { await store.connectGoogleHealth() }
            } else {
                showGoogleConnectExplanation = true
            }
        }
    }

    private var appleHealthOption: some View {
        sourceCard(
            symbol: "heart.text.square",
            title: L("dataSource.apple.title"),
            recommended: false,
            detail: L("dataSource.apple.detail"),
            state: store.healthConnection,
            busy: store.isConnectingHealth
        ) {
            Task { await store.connectHealthKit() }
        }
    }

    private func sourceCard(
        symbol: String,
        title: String,
        recommended: Bool,
        detail: String,
        state: AppStore.ConnectionState,
        busy: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isConnected = state == .connected

        let titleText = Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.pulseInk)
        // 徽章是块状标签，锁死单行、按内容取宽——它一旦被从词中间断开
        // 就不再是徽章了。
        let badge = Text(L("dataSource.badge.recommended"))
            .font(.caption2.weight(.bold))
            .foregroundStyle(Color.pulseMintDark)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.pulseMintSoft, in: Capsule())

        return Button(action: action) {
            HStack(alignment: .top, spacing: PulseDesignSystem.Spacing.md) {
                Image(systemName: symbol)
                    .font(.headline)
                    .foregroundStyle(Color.pulseMintDark)
                    .frame(width: 42, height: 42)
                    .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 13))

                VStack(alignment: .leading, spacing: 4) {
                    // 标题和徽章原来是死排在一行的，按中文长度调的：
                    // 「推荐」两个字跟在「Google Fitbit 云数据」后面绰绰有余。
                    // 英文 "Recommended" 十一个字符就放不下，徽章被从词中间
                    // 断开；把徽章锁成单行之后，换成标题被挤成三行。
                    //
                    // 两种语言要的排法本来就不同，所以别硬排：能并排就并排，
                    // 放不下就让徽章落到下一行。ViewThatFits 是系统能力，
                    // 不必自己量宽度。
                    if recommended {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) {
                                titleText
                                badge
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                titleText
                                badge
                            }
                        }
                    } else {
                        titleText
                    }
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 6)

                // 一行打勾、一行只有个 ">"，两种符号读起来像两类控件，而且
                // 光看 ">" 不知道点下去是授权还是翻页。未连接时直接写「连接」。
                if busy {
                    ProgressView()
                } else if isConnected {
                    HStack(spacing: 5) {
                        Text(L("dataSource.state.connected"))
                            .font(.caption.weight(.semibold))
                        Image(systemName: "checkmark.circle.fill")
                            .font(.subheadline)
                    }
                    .foregroundStyle(Color.pulseMintDark)
                } else {
                    Text(L("dataSource.cta.connect"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.pulseMint, in: Capsule())
                }
            }
            .padding(PulseDesignSystem.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.pulseSurface,
                in: RoundedRectangle(cornerRadius: PulseDesignSystem.Radius.card)
            )
            .overlay {
                RoundedRectangle(cornerRadius: PulseDesignSystem.Radius.card)
                    .stroke(
                        isConnected ? Color.pulseMint : Color.pulseLine,
                        lineWidth: isConnected ? 1.5 : 1
                    )
            }
        }
        .buttonStyle(.plain)
        .disabled(store.isMockAccount || busy)
        .accessibilityHint(isConnected ? L("dataSource.a11y.connected") : L("dataSource.a11y.connect"))
    }
}
