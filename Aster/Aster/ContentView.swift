import SwiftUI

private struct RootTabBarHiddenPreferenceKey: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

extension View {
    func hidesRootTabBar() -> some View {
        preference(key: RootTabBarHiddenPreferenceKey.self, value: true)
    }
}

struct ContentView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("pulse.hasSeenFirstRunIntro") private var hasSeenFirstRunIntro = false
    @State private var showFirstRunIntro = false
    @State private var showDataSourceChoice = false
    @State private var isRootTabBarHidden = false

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                if store.showsMockAttribution, !store.isBaselineLearningPreview {
                    Label(
                        L("content.mock.banner"),
                        systemImage: "testtube.2"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseBlueDark)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .background(Color.pulseBlueSoft)
                    .accessibilityLabel(L("content.mock.banner.a11y"))
                    .fixedSize(horizontal: false, vertical: true)
                }

                selectedTabContent
                    .frame(width: proxy.size.width)
                // 普通 VStack 行，不走 safeAreaInset：iOS 26.5 真机上 inset 传不进
                // NavigationStack，每页底部都会被 tab 栏盖掉一行。普通行是纯几何
                // 让位，哪个系统版本都不会骗人。
                if !isRootTabBarHidden {
                    rootTabBar
                }
            }
            .frame(width: proxy.size.width)
            .background(Color.pulseBackground)
            .onPreferenceChange(RootTabBarHiddenPreferenceKey.self) {
                isRootTabBarHidden = $0
            }
            // 其他 tab 需要不透明状态栏底；首页自己的恢复色背景已经延伸到这里。
            .overlay(alignment: .top) {
                Color.clear
                    .frame(height: 0)
                    .background(
                        store.selectedTab == .home ? Color.clear : Color.pulseBackground,
                        ignoresSafeAreaEdges: .top
                    )
            }
            .onAppear {
                #if DEBUG
                // Deterministic simulator QA entry; this argument is not compiled
                // into Release and never changes normal user navigation.
                // 只处理 sheet 类入口。tab 类入口（--open-coach 等）由 AppStore.init
                // 处理一次——这里是 onAppear，语言切换用 .id 重建视图树后会再跑，
                // 在这儿设 tab 会把用户从当前页拽回去（切语言跳教练就是这么来的）。
                if ProcessInfo.processInfo.arguments.contains("--open-data-source-choice") {
                    showDataSourceChoice = true
                    return
                }
                #endif
                // Mock accounts are for QA walkthroughs; only real first launches
                // need the introduction.
                if !store.isMockAccount, !hasSeenFirstRunIntro {
                    showFirstRunIntro = true
                }
            }
            .task {
                await store.runVideoDemoPlayback()
            }
            .onChange(of: store.videoDemoPlaybackStep) { _, step in
                let nextTab: AppStore.Tab? = switch step {
                case .openTimeline: .timeline
                case .openInsights: .home
                case .openCoach: .coach
                case .openProfile: .profile
                default: nil
                }
                guard let nextTab else {
                    return
                }
                withAnimation(.easeInOut(duration: 0.35)) {
                    store.selectedTab = nextTab
                }
            }
            .sheet(isPresented: $showDataSourceChoice) {
                DataSourceChoiceView()
            }
            .sheet(isPresented: $showFirstRunIntro) {
                NavigationStack {
                    FirstRunIntroView(
                        onConnect: {
                            hasSeenFirstRunIntro = true
                            showFirstRunIntro = false
                            // 落到一页只讲数据来源的选择页，而不是整页设置。
                            showDataSourceChoice = true
                        },
                        onSkip: {
                            hasSeenFirstRunIntro = true
                            showFirstRunIntro = false
                        }
                    )
                }
                .interactiveDismissDisabled()
            }
        }
    }

    @ViewBuilder
    private var selectedTabContent: some View {
        switch store.selectedTab {
        case .home:
            NavigationStack { HomeView() }
        case .timeline:
            NavigationStack { TimelineView() }
        case .workout:
            NavigationStack { WorkoutHubView() }
        case .coach:
            NavigationStack { CoachView() }
        case .profile:
            NavigationStack { ProfileView() }
        }
    }

    private var rootTabBar: some View {
        HStack(spacing: 6) {
            rootTabButton(.home, title: L("tab.home"), symbol: "house.fill")
            rootTabButton(.timeline, title: L("tab.timeline"), symbol: "clock")
            rootTabButton(.workout, title: L("tab.workout"), symbol: "figure.run")
            rootTabButton(.coach, title: L("tab.coach"), symbol: "bubble.left")
            rootTabButton(.profile, title: L("tab.profile"), symbol: "person")
        }
        .padding(PulseDesignSystem.Spacing.sm)
        .frame(maxWidth: .infinity)
        .background(Color.pulseSurface)
        .overlay {
            RoundedRectangle(cornerRadius: PulseDesignSystem.Radius.pill)
                .stroke(Color.pulseLine)
        }
        .clipShape(RoundedRectangle(cornerRadius: PulseDesignSystem.Radius.pill))
        .padding(.horizontal, PulseDesignSystem.Spacing.lg)
        .padding(.vertical, PulseDesignSystem.Spacing.sm)
        .background(Color.pulseBackground)
    }

    private func rootTabButton(
        _ tab: AppStore.Tab,
        title: String,
        symbol: String
    ) -> some View {
        let isSelected = store.selectedTab == tab
        return Button {
            guard !isSelected else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                store.selectedTab = tab
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(isSelected ? Color.pulseMint : Color.pulseInk)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
                isSelected ? Color.pulseMintSoft : Color.clear,
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("rootTab_\(tab)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// First-launch introduction. A Fitbit refugee needs three answers within ten
/// seconds: does this support my device, where does each data stream come from,
/// and will it touch my data.
private struct FirstRunIntroView: View {
    @EnvironmentObject private var store: AppStore
    let onConnect: () -> Void
    let onSkip: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("content.intro.brand"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.pulseMintDark)
                    Text(L("content.intro.headline"))
                        .font(.title.bold())
                        .foregroundStyle(Color.pulseInk)
                }
                .padding(.top, 28)

                introCard(
                    symbol: "applewatch.radiowaves.left.and.right",
                    title: L("content.intro.card.source.title"),
                    body: L("content.intro.card.source.body")
                )

                VStack(alignment: .leading, spacing: 12) {
                    Text(L("content.intro.profile.title"))
                        .font(.headline)
                        .foregroundStyle(Color.pulseInk)
                    Text(L("content.intro.profile.detail"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)

                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10),
                        ],
                        spacing: 10
                    ) {
                        ForEach(WellnessProfile.allCases) { profile in
                            profileButton(profile)
                        }
                    }

                    // 选完之后卡片只是变个底色，没人看得出这一下改变了什么；
                    // 不选也能继续，那就把「不选会怎样」也一并说了。
                    Label(profileEffect, systemImage: "arrow.turn.down.right")
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                introCard(
                    symbol: "checkmark.seal",
                    title: L("content.intro.card.real.title"),
                    body: L("content.intro.card.real.body")
                )
                introCard(
                    symbol: "lock.shield",
                    title: L("content.intro.card.privacy.title"),
                    body: L("content.intro.card.privacy.body")
                )

                // AI 排在数据源之后：没有数据，教练和每日分析都没东西可聊。
                // 按钮也从 borderedProminent 降级——这一屏只该有一个主行动
                // （底部「选择数据来源」），两个同样醒目的绿色按钮会互相抢。
                VStack(alignment: .leading, spacing: 10) {
                    introCard(
                        symbol: "key.horizontal",
                        title: L("content.intro.card.ai.title"),
                        body: L("content.intro.card.ai.body")
                    )
                    NavigationLink {
                        AISettingsView()
                    } label: {
                        Label(
                            L("content.intro.card.ai.action"),
                            systemImage: "key.fill"
                        )
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                    .tint(Color.pulseMint)
                }
            }
            .padding(.horizontal, 24)
            // The sheet's bottom action bar is taller than the default safe
            // area on the simulator. Keep the final privacy card scrollable
            // instead of letting the bar cover its lower edge.
            .padding(.bottom, 132)
        }
        .background(Color.pulseBackground)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button(action: onConnect) {
                    // 使用方式只是排序偏好，不该拦住用户；未选择时按通用偏好继续。
                    Text(L("content.intro.connect"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.pulseMint)

                Button(L("content.intro.skip"), action: onSkip)
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseMuted)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            .background(.bar)
        }
    }

    private var profileEffect: String {
        guard let profile = store.wellnessProfile else {
            return L("content.intro.profile.effect.none")
        }
        return L("content.intro.profile.effect.selected", profile.title, profile.detail)
    }

    private func profileButton(_ profile: WellnessProfile) -> some View {
        let isSelected = store.wellnessProfile == profile
        return Button {
            store.selectWellnessProfile(profile)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Image(systemName: profile.systemImage)
                        .foregroundStyle(
                            isSelected ? Color.pulseMintDark : Color.pulseBlueDark
                        )
                    Spacer()
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(
                            isSelected ? Color.pulseMintDark : Color.pulseMuted
                        )
                }
                Text(profile.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                Text(profile.detail)
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
                    .multilineTextAlignment(.leading)
            }
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .background(
                isSelected ? Color.pulseMintSoft : Color.pulseSurface,
                in: RoundedRectangle(cornerRadius: 16)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(isSelected ? Color.pulseMint : Color.pulseLine)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("content.profile.a11y.label", profile.title, profile.detail))
        .accessibilityValue(isSelected ? L("content.profile.a11y.selected") : L("content.profile.a11y.unselected"))
    }

    private func introCard(
        symbol: String,
        title: String,
        body: String
    ) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color.pulseMintDark)
                .frame(width: 40, height: 40)
                .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Color.pulseInk)
                Text(body)
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.pulseLine)
        }
        .accessibilityElement(children: .combine)
    }
}

struct MockAccountInlineNotice: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        if store.showsMockAttribution {
            Label(
                L("content.mock.notice"),
                systemImage: "testtube.2"
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.pulseBlueDark)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.pulseBlueSoft, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityLabel(L("content.mock.notice.a11y"))
        }
    }
}
