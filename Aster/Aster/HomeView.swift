import Charts
import Foundation
import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var showInsightActions = false
    @State private var showMealLog =
        ProcessInfo.processInfo.arguments.contains("--open-meal")
        || ProcessInfo.processInfo.arguments.contains("--open-meal-camera")
    @State private var mealLogLaunchMode: MealLogLaunchMode =
        ProcessInfo.processInfo.arguments.contains("--open-meal-camera") ? .capture : .browse
    @State private var showSleepDetail =
        ProcessInfo.processInfo.arguments.contains("--open-sleep")
    @State private var showNutritionDetail =
        ProcessInfo.processInfo.arguments.contains("--open-nutrition")
    @State private var showBiomarkers =
        ProcessInfo.processInfo.arguments.contains("--open-biomarkers")
    @State private var showBodyAge =
        ProcessInfo.processInfo.arguments.contains("--open-body-age")
    @State private var showFunctionalAge =
        ProcessInfo.processInfo.arguments.contains("--open-functional-age")
    @State private var showStepsHistory =
        ProcessInfo.processInfo.arguments.contains("--open-steps-history")
    @State private var showSedentaryDetail =
        ProcessInfo.processInfo.arguments.contains("--open-sedentary")
    @State private var showRecoveryExplanation =
        ProcessInfo.processInfo.arguments.contains("--open-recovery-explanation")
    @State private var showBaselineLearningExplanation =
        ProcessInfo.processInfo.arguments.contains("--open-baseline-learning-explanation")
    @State private var showWorkout =
        ProcessInfo.processInfo.arguments.contains("--open-workout")
        || ProcessInfo.processInfo.arguments.contains("--workout-preview")
        || ProcessInfo.processInfo.arguments.contains("--workout-summary-preview")
    @State private var showInsights =
        ProcessInfo.processInfo.arguments.contains("--open-insights")
    @State private var hasEntered = false
    @State private var expandedDigestCategories: Set<String> = []
    @State private var expandedDigestExplanations: Set<String> = []
    @State private var showSectionCaveats = false
    @State private var showDataSourceChoice = false
    @State private var showReminderInbox =
        ProcessInfo.processInfo.arguments.contains("--open-reminders")
        || ProcessInfo.processInfo.arguments.contains("--open-stretch")
    @State private var showBreathingSession = false
    @State private var showMoodCheckIn = false

    private static let videoDemoActionID = "video-demo-agent-insight"
    private static let mascotCardPreviewID = "mascot-card-preview"

    private var opensMascotCardPreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--open-mascot-cards")
            || previewsUnknownMascotCard
        #else
        false
        #endif
    }

    private var previewsUnknownMascotCard: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--open-mascot-unknown")
        #else
        false
        #endif
    }

    private var dayHeader: ChineseDayHeader {
        ChineseDayHeader.make()
    }

    private var motionPlan: HomeMotionPlan {
        HomeMotionPlan(reduceMotion: reduceMotion)
    }

    /// 右上角那只海星。判定在 `ReminderMascot`（Core，有单测），这里只做
    /// 资产名到私有姿势枚举的反查。和心情卡走 `MoodPalette.mascotAsset` 同一条路。
    private var reminderMascotPose: MascotPose {
        MascotPose(rawValue: ReminderMascot.asset(for: store.reminderHistory)) ?? .rest
    }

    private var unreadReminderCount: Int {
        store.unreadReminderCount
    }

    private var recoveryVisualState: RecoveryVisualState {
        RecoveryVisualState(score: store.state.recovery.score)
    }

    private var liveCoreMetrics: [HealthMetric] {
        // 判别走语义来源，不比对本地化文案——detail 是构造时语言的产物，
        // 切语言后和 L(...) 对不上，这一行会整个消失。
        store.state.metrics.filter {
            ($0.resolvedSource == .live || (store.isMockAccount && $0.resolvedSource == .mock)) && $0.value != "—"
        }
    }

    private var additionalGoogleHealthMetrics: [GoogleHealthMetricSummary] {
        let headlineIDs: Set<String> = [
            "sleep",
            "steps",
            "daily-heart-rate-variability",
            "daily-resting-heart-rate",
            "sedentary-period",
        ]
        return store.state.availableGoogleHealthMetrics.filter {
            !headlineIDs.contains($0.id)
        }
    }

    private var healthDigests: [HealthNarrative.CategoryDigest] {
        HealthNarrative.digests(from: additionalGoogleHealthMetrics)
    }

    private var sedentaryMetric: GoogleHealthMetricSummary? {
        store.state.googleHealthMetrics.first { $0.id == "sedentary-period" }
    }

    /// 模拟账户的时间戳是造出来的，标了反而像真的同步过。
    private var coreMetricSyncedAt: Date? {
        store.isMockAccount ? nil : store.state.googleHealthSyncedAt
    }

    /// 当天只报时刻，跨天补上日期——「14:32」在第二天早上会骗人。
    private static func syncStamp(
        _ date: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        calendar.isDateInToday(date)
            ? date.pulseFormatted(date: .omitted, time: .shortened)
            : date.pulseFormatted(date: .abbreviated, time: .shortened)
    }

    /// 自动刷新失败是静默的（token 过期、断网都不弹窗），旧时间戳挂在
    /// 那里会被当成新数据。超过两小时就明说「可能滞后」，并指向刷新
    /// 按钮。两小时 = Fitbit 全天同步节奏的宽松上限。
    private static func syncLabel(_ date: Date, now: Date = Date()) -> String {
        now.timeIntervalSince(date) > 2 * 60 * 60
            ? L("home.coreMetrics.syncStale", syncStamp(date))
            : L("home.coreMetrics.syncedAt", syncStamp(date))
    }

    private static func syncIsStale(_ date: Date, now: Date = Date()) -> Bool {
        now.timeIntervalSince(date) > 2 * 60 * 60
    }

    private var coreMetricColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 6),
            count: max(1, min(4, liveCoreMetrics.count))
        )
    }

    private var continuousMotionEnabled: Bool {
        motionPlan.continuousEffectsEnabled && scenePhase == .active && store.selectedTab == .home
    }

    private var recoveryMotionEnabled: Bool {
        motionPlan.recoveryColorBreathingEnabled && scenePhase == .active
            && store.selectedTab == .home
    }

    var body: some View {
        ZStack {
            ZStack {
                Color.pulseBackground
                // 背景必须是首页根视图的兄弟层，而不是 ScrollView 的
                // background；NavigationStack 会把后者裁在安全区以内。
                LinearGradient(
                    stops: [
                        .init(color: recoveryVisualState.softColor.opacity(0.72), location: 0),
                        .init(color: recoveryVisualState.softColor.opacity(0.34), location: 0.3),
                        .init(color: .clear, location: 0.56),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .ignoresSafeArea()
            .animation(
                reduceMotion ? nil : .easeInOut(duration: 0.65),
                value: recoveryVisualState
            )

            ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    header
                        .homeEntry(
                            isVisible: hasEntered,
                            delay: motionPlan.entryDelay(for: 0),
                            reduceMotion: reduceMotion
                        )

                    if let message = store.mealSavedMessage {
                        Label(message, systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.pulseMintDark)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 14))
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if store.state.hasRealHealthData {
                        ForEach(
                            Array(HomeHeroSection.displayOrder.enumerated()),
                            id: \.element
                        ) { index, section in
                            homeHeroSection(section, motionIndex: index + 1)
                        }

                        if showsBaselineLearningCard {
                            // App-kit groups secondary destinations into one
                            // quiet list surface instead of stacking cards.
                            //
                            // 两行都被收起时这个容器高度为 0，首页会白掉一整屏
                            // 而不给任何解释——用户分不清是没同步、是自己叉过、
                            // 还是 App 坏了。空了就说一句，并且就地给恢复入口。
                            if learningSectionIsEmpty {
                                dismissedCardsPlaceholder
                                    .homeEntry(
                                        isVisible: hasEntered,
                                        delay: motionPlan.entryDelay(for: 2),
                                        reduceMotion: reduceMotion
                                    )
                            } else {
                                homeLearningSection
                                    .homeEntry(
                                        isVisible: hasEntered,
                                        delay: motionPlan.entryDelay(for: 2),
                                        reduceMotion: reduceMotion
                                    )
                            }
                        } else if guidanceCardsAreEmpty {
                            dismissedCardsPlaceholder
                                .homeEntry(
                                    isVisible: hasEntered,
                                    delay: motionPlan.entryDelay(for: 2),
                                    reduceMotion: reduceMotion
                                )
                        } else {
                            if !store.isHomeCardDismissed(.bodyAge) {
                                bodyAgeCard
                                    .homeEntry(
                                        isVisible: hasEntered,
                                        delay: motionPlan.entryDelay(for: 2),
                                        reduceMotion: reduceMotion
                                    )
                            }

                            if !store.isHomeCardDismissed(.functionalAge) {
                                functionalAgeCard
                                    .homeEntry(
                                        isVisible: hasEntered,
                                        delay: motionPlan.entryDelay(for: 2),
                                        reduceMotion: reduceMotion
                                    )
                            }

                            if !store.isHomeCardDismissed(.exerciseReadiness) {
                                dailyLoadCard
                                    .id(Self.mascotCardPreviewID)
                                    .homeEntry(
                                        isVisible: hasEntered,
                                        delay: motionPlan.entryDelay(for: 2),
                                        reduceMotion: reduceMotion
                                    )
                            }

                            if !store.isHomeCardDismissed(.stressLoad) {
                                stressLoadCard
                                    .homeEntry(
                                        isVisible: hasEntered,
                                        delay: motionPlan.entryDelay(for: 2),
                                        reduceMotion: reduceMotion
                                    )
                            }
                        }

                        // 基线还在学习时照样显示：自评不需要任何基线，
                        // 恰恰是前几天唯一能记下来的东西。
                        if !store.isHomeCardDismissed(.moodCheckIn) {
                            moodCheckInCard
                                .homeEntry(
                                    isVisible: hasEntered,
                                    delay: motionPlan.entryDelay(for: 2),
                                    reduceMotion: reduceMotion
                                )
                        }

                        if !store.isHomeCardDismissed(.moodLoadOverlap) {
                            moodLoadOverlapCard
                                .homeEntry(
                                    isVisible: hasEntered,
                                    delay: motionPlan.entryDelay(for: 3),
                                    reduceMotion: reduceMotion
                                )
                        }

                        if let sedentaryMetric {
                            let summary = store.state.sedentaryDaySummary()
                            SedentarySummaryCard(
                                summary: summary,
                                metric: sedentaryMetric,
                                onOpenDetail: { showSedentaryDetail = true },
                                onAskCoach: {
                                    store.openCoach(
                                        with: CoachLaunchContext.sedentary(summary)
                                    )
                                }
                            )
                            .homeEntry(
                                isVisible: hasEntered,
                                delay: motionPlan.entryDelay(for: 3),
                                reduceMotion: reduceMotion
                            )
                        }

                        if store.state.googleHealthCoverage.modelMapped > 0 {
                            googleHealthMetricsSection
                                .homeEntry(
                                    isVisible: hasEntered,
                                    delay: motionPlan.entryDelay(for: 3),
                                    reduceMotion: reduceMotion
                                )
                        }

                    } else {
                        // 只留数据源引导。心情卡技术上不需要任何传感器，但这一屏
                        // 唯一该让人做的事就是接上数据源，多一张卡只会分走注意力；
                        // 而且在没有客观读数的时候，自评攒着也无从对照。
                        realDataGate
                            .homeEntry(
                                isVisible: hasEntered,
                                delay: motionPlan.entryDelay(for: 1),
                                reduceMotion: reduceMotion
                            )
                    }
                }
                .padding(.horizontal, 16)
                // The root tab bar floats over the scroll view; leave the
                // final card fully readable above it.
                .padding(.bottom, 24)
            }
            .navigationBarHidden(true)
            .navigationDestination(isPresented: $showMealLog) {
                MealLogView(launchMode: mealLogLaunchMode)
            }
            .navigationDestination(isPresented: $showSleepDetail) {
                SleepDetailView()
            }
            .navigationDestination(isPresented: $showNutritionDetail) {
                NutritionDetailView()
            }
            .navigationDestination(isPresented: $showBiomarkers) {
                BiomarkersView()
            }
            .navigationDestination(isPresented: $showBodyAge) {
                BodyAgeDetailView()
            }
            .navigationDestination(isPresented: $showFunctionalAge) {
                if ProcessInfo.processInfo.arguments.contains("--open-functional-demo") {
                    FunctionalTestDetailView(test: .pushups)
                } else {
                    FunctionalAgeDetailView()
                }
            }
            .navigationDestination(isPresented: $showStepsHistory) {
                HealthMetricHistoryView(initialMetric: .steps)
            }
            .navigationDestination(isPresented: $showSedentaryDetail) {
                if let sedentaryMetric {
                    SedentaryDetailView(
                        summary: store.state.sedentaryDaySummary(),
                        metric: sedentaryMetric,
                        syncedAt: store.state.googleHealthSyncedAt
                    )
                }
            }
            .navigationDestination(isPresented: $showWorkout) {
                WorkoutView(
                    activity: ProcessInfo.processInfo.arguments.contains("--workout-cycling")
                        ? .outdoorRide
                        : .outdoorRun
                )
            }
            .navigationDestination(isPresented: $showInsights) {
                InsightsView()
            }
            // 压力提醒的正文就是让人先慢下来一分钟，点开通知应该直接到这里。
            .navigationDestination(isPresented: $showBreathingSession) {
                BreathingSessionView()
            }
            .sheet(isPresented: $showRecoveryExplanation) {
                RecoveryExplanationView(
                    snapshot: store.state.recovery,
                    assessment: store.state.recoveryAssessment,
                    sourceNames: store.state.healthHistory.last?.sources ?? [],
                    isMockAccount: store.showsMockAttribution,
                    historyDayCount: store.state.healthHistory.count
                )
            }
            .sheet(isPresented: $showBaselineLearningExplanation) {
                BaselineLearningExplanationView(content: baselineLearningContent)
            }
            .sheet(isPresented: $showDataSourceChoice) {
                DataSourceChoiceView()
            }
            .sheet(isPresented: $showReminderInbox) {
                ReminderInboxView()
            }
            .sheet(isPresented: $showMoodCheckIn) {
                MoodCheckInSheet()
                    .environmentObject(store)
            }
            .onChange(of: store.pendingReminderDestination) { _, destination in
                guard let destination else {
                    return
                }
                switch destination {
                case .reminderInbox:
                    showReminderInbox = true
                case .breathingSession:
                    showReminderInbox = false
                    showBreathingSession = true
                }
                store.pendingReminderDestination = nil
            }
            .onChange(of: store.videoDemoPlaybackStep) { _, step in
                guard let step else {
                    return
                }
                handleVideoDemoPlayback(step, proxy: proxy)
            }
            .onAppear {
                if opensMascotCardPreview {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        proxy.scrollTo(Self.mascotCardPreviewID, anchor: .top)
                    }
                }
                guard !hasEntered else {
                    return
                }
                if reduceMotion {
                    hasEntered = true
                } else {
                    DispatchQueue.main.async {
                        hasEntered = true
                    }
                }
            }
            .refreshable {
                await store.refreshFromUserGesture()
            }
        }
        }
    }

    @ViewBuilder
    private func homeHeroSection(
        _ section: HomeHeroSection,
        motionIndex: Int
    ) -> some View {
        switch section {
        case .recovery:
            recoveryStatusSection
                .homeEntry(
                    isVisible: hasEntered,
                    delay: motionPlan.entryDelay(for: motionIndex),
                    reduceMotion: reduceMotion
                )
        case .insight:
            // 回应过的建议不再占首屏：加入计划的已经躺在时间线里，
            // 叉掉的今天不用再看第二遍。
            if !store.isBaselineLearningPreview,
                store.state.insightFeedback == .pending,
                store.agentInsightIsLive || store.isMockAccount
            {
                agentInsight
                    .id(Self.videoDemoActionID)
                    .homeEntry(
                        isVisible: hasEntered,
                        delay: motionPlan.entryDelay(for: motionIndex),
                        reduceMotion: reduceMotion
                    )
            }
        }
    }

    private var recoveryStatusSection: some View {
        VStack(spacing: 0) {
            // 恢复分不给叉：它是这一屏的主角，而且和四格核心读数同在
            // 一张卡里——叉掉它就等于顺手带走四个原始读数。另外两张状态卡
            // 是它的解读，叉掉解读不影响读数。
            if store.state.hasRecoveryScore {
                Button {
                    showRecoveryExplanation = true
                } label: {
                    RecoveryCard(
                        snapshot: store.state.recovery,
                        visualState: recoveryVisualState,
                        motionEnabled: recoveryMotionEnabled,
                        reduceMotion: reduceMotion,
                        isMockData: store.showsMockAttribution,
                        baselineReady: baselineReady
                    )
                }
                .buttonStyle(HomePressButtonStyle())
                .accessibilityHint(L("home.recovery.hint"))
            } else {
                Label(
                    L("home.recovery.needMoreData"),
                    systemImage: "waveform.path.ecg"
                )
                .font(.subheadline)
                .foregroundStyle(Color.pulseMuted)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !liveCoreMetrics.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    // 标题去掉了：每个格子自己就带着图标和名字，
                    // 「今日核心指标」是把一行高度花在复述上。同步时刻
                    // 搬去了顶部问候语那一组，它管的是整屏而不只是这四格。
                    if store.showsMockAttribution {
                        Text(L("home.badge.mock"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.pulseBlueDark)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.pulseBlueSoft, in: Capsule())
                    }

                    LazyVGrid(columns: coreMetricColumns, spacing: 0) {
                        ForEach(
                            Array(liveCoreMetrics.enumerated()),
                            id: \.element.id
                        ) { index, metric in
                            NavigationLink {
                                // 睡眠有专门的详情页（分期图、深睡/REM、小睡说明），
                                // 通用指标历史页只画得出一条折线；顶部这张卡直接去详情页，
                                // 趋势仍在详情页右上角的「历史」里。
                                if metric.id == .sleep {
                                    SleepDetailView()
                                } else {
                                    HealthMetricHistoryView(initialMetric: metric.id)
                                }
                            } label: {
                                MetricCard(metric: metric, cardIndex: index)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint(
                                metric.id == .sleep
                                    ? L("home.metric.sleepHint")
                                    : L("home.metric.hint", metric.displayTitle)
                            )
                        }
                    }
                }
                .padding(12)
                .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
            }
        }
        // 状态色不在这里画。圆角矩形是"一张卡"的形状，而恢复分不是卡片里
        // 的一条内容——它是这一屏的底色。装进 22 圆角等于给云朵画了个盒子，
        // 而且盒子边缘会在纯色页面上留一道看得见的接缝。
        //
        // 渐变整个搬去了 body 的页面背景：那里 ignoresSafeArea，能一直铺到
        // 状态栏底下和屏幕左右边缘，不受这一段 16pt 水平留白的限制。
    }

    private func handleVideoDemoPlayback(
        _ step: VideoDemoPlaybackStep,
        proxy: ScrollViewProxy
    ) {
        switch step {
        case .focusAction:
            withAnimation(.easeInOut(duration: 0.7)) {
                proxy.scrollTo(Self.videoDemoActionID, anchor: .center)
            }
        case .expandAction:
            // 建议卡不再有展开抽屉（叉号和主按钮都摆在明面上），这一拍只
            // 保留镜头对焦。
            withAnimation(.spring(duration: 0.48, bounce: 0.12)) {
                proxy.scrollTo(Self.videoDemoActionID, anchor: .center)
            }
        case .acceptAction:
            withAnimation(.easeInOut(duration: 0.3)) {
                store.respondToInsight(.accepted)
            }
        case .openInsights:
            showInsights = true
        case .openTimeline, .openCoach, .openProfile:
            break
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(store.greetingLine)
                    .font(.headline)
                    .foregroundStyle(Color.pulseInk)
                // 这一块永远只有两行：问候语，然后「这是什么时候的数」。
                // 日期打底，同步时刻和刷新失败都挂在它后面——三者说的是同
                // 一件事，各占一行会把标题堆到四行高，把恢复分挤出首屏。
                //
                // 两者同时成立时失败优先：数据经云端同步而来，从来不是实时
                // 读数，此刻标一个「已同步」比不标更骗人。时刻未知时不标。
                HStack(spacing: 6) {
                    if store.state.hasRealHealthData || store.isMockAccount,
                       let status = store.refreshStatus,
                       status.isFailure {
                        // 失败时整行都给它，日期让位。「读取失败，显示的是上次
                        // 数据 · 08:45」接在日期后面放不下，会被截成省略号——
                        // 而这一行存在的意义就是回答「这是什么时候的数」，
                        // 失败提示已经把这个问题答完了，日期反而是噪音。
                        Label {
                            Text(status.message)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                        }
                        .foregroundStyle(Color.pulseCoralDark)
                        .accessibilityLabel(status.message)
                    } else {
                        Text(dayHeader.dateText)

                        if let syncedAt = coreMetricSyncedAt {
                            Text(Self.syncLabel(syncedAt))
                                .foregroundStyle(
                                    Self.syncIsStale(syncedAt)
                                        ? Color.pulseAmberDark
                                        : Color.pulseMuted
                                )
                        }
                    }

                    if store.googleHealthConnection == .connected,
                       !store.isMockAccount {
                        Button {
                            Task {
                                await store.refreshFromUserGesture()
                            }
                        } label: {
                            Group {
                                if store.isRefreshingHealthData {
                                    ProgressView()
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                }
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.pulseMuted)
                        .disabled(store.isRefreshingHealthData)
                        .accessibilityLabel(L("home.refresh.button"))
                    }
                }
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                // 「可能滞后，点刷新按钮」那一版最长。宁可整行缩一点字号，
                // 也不要把出口截成省略号。
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }

            Spacer()

            Button {
                showReminderInbox = true
            } label: {
                // 海星的姿势由**未读**那条提醒决定（`ReminderMascot`）：压力来了是
                // 抱抱那只，久坐是指路那只，读完就回安静那只。红点同理，只在真的
                // 有没看过的提醒时才出现——没有未读却挂一个红点，等于骗用户点进来。
                // 资产缺失时 `MascotIcon` 退回原来的铃铛，观感不变。
                MascotIcon(
                    pose: reminderMascotPose,
                    fallbackSymbol: unreadReminderCount > 0 ? "bell.badge" : "bell",
                    tint: Color.pulseCoral
                )
                .overlay(alignment: .topTrailing) {
                    if unreadReminderCount > 0 {
                        Circle()
                            .fill(Color.pulseCoral)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Color.pulseSurface, lineWidth: 2))
                    }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(
                unreadReminderCount > 0
                    ? L("home.reminders.labelUnread", unreadReminderCount)
                    : L("home.reminders.label")
            )
            .accessibilityHint(L("home.reminders.hint"))
        }
        .padding(.top, 10)
    }

    private var realDataGate: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "lock.shield.fill")
                    .font(.title2)
                    .foregroundStyle(Color.pulseMintDark)
                Spacer()
                Text(L("home.gate.realDataBadge"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.pulseMintDark)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.pulseMintSoft, in: Capsule())
            }
            Text(L("home.gate.title"))
                .font(.title2.bold())
                .foregroundStyle(Color.pulseInk)
            Text(L("home.gate.body"))
                .font(.subheadline)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showDataSourceChoice = true
            } label: {
                Label(L("home.gate.cta"), systemImage: "arrow.right.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.pulseMint)
        }
        .padding(18)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .stroke(Color.pulseMint.opacity(0.28))
        }
        .shadow(color: Color.pulseInk.opacity(0.06), radius: 18, y: 8)
    }

    private var googleHealthMetricsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // No section header: each digest card already names its own metric,
            // and the mock-account case is covered by the app-wide banner in
            // ContentView, so a title plus a source line was pure restatement.
            ForEach(healthDigests) { digest in
                digestCard(digest)
            }

            // Keep one compact line of the load-bearing caveat (these are
            // single readings, not trends) and fold the longer coverage prose
            // in with it, rather than stacking two paragraphs on every visit.
            DisclosureGroup(isExpanded: $showSectionCaveats) {
                VStack(alignment: .leading, spacing: 6) {
                    if let footnote = HealthNarrative.coverageFootnote(
                        for: store.state.googleHealthCoverage
                    ) {
                        Text(footnote)
                    }
                    Text(HealthNarrative.snapshotDisclaimer)
                }
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
            } label: {
                Label(L("home.googleHealth.snapshotToggle"), systemImage: "questionmark.circle")
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
            }
            .tint(Color.pulseMuted)

            // 每张分类卡已逐项列出读数与状态，再挂一个诊断入口只是重复；
            // 完整明细仍可从「我的 → Google Fitbit」进入。
        }
        .padding(14)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.pulseLine)
        }
    }

    private static let collapsedDigestRowCount = 3

    /// 徽章配色跟着语义走：只有真正"都正常"才用正向绿，
    /// "这组没有通用参考范围"是中性说明。
    private func rangeSummaryForeground(
        _ tone: HealthNarrative.RangeSummary.Tone
    ) -> Color {
        switch tone {
        case .attention: Color.pulseAmberDark
        case .normal: Color.pulseMintDark
        case .neutral: Color.pulseMuted
        }
    }

    private func rangeSummaryBackground(
        _ tone: HealthNarrative.RangeSummary.Tone
    ) -> Color {
        switch tone {
        case .attention: Color.pulseAmberSoft
        case .normal: Color.pulseMintSoft
        case .neutral: Color.pulseSurfaceRaised
        }
    }

    private func digestCard(_ digest: HealthNarrative.CategoryDigest) -> some View {
        let expanded = expandedDigestCategories.contains(digest.id)
        let visibleMetrics =
            expanded
            ? digest.metrics
            : Array(digest.metrics.prefix(Self.collapsedDigestRowCount))
        let hiddenCount = digest.metrics.count - visibleMetrics.count

        let explained = expandedDigestExplanations.contains(digest.id)

        // 每行不再各印一次"常见范围内"，改由这里一句话交代整组情况。
        // 判定口径在 HealthNarrative.rangeSummary 里，跟着 Swift 测试走。
        let rangeSummary = HealthNarrative.rangeSummary(
            for: digest.metrics,
            context: store.state.availableGoogleHealthMetrics
        )

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(digest.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                if let rangeSummary {
                    Text(rangeSummary.text)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(rangeSummaryForeground(rangeSummary.tone))
                        .padding(.horizontal, PulseDesignSystem.Spacing.sm)
                        .padding(.vertical, PulseDesignSystem.Spacing.xs)
                        .background(
                            rangeSummaryBackground(rangeSummary.tone),
                            in: Capsule()
                        )
                }
                Spacer()
                // The rows already state each value; the prose is optional
                // context, so it lives behind this toggle instead of doubling
                // the height of every card.
                Button {
                    withAnimation(
                        reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.1)
                    ) {
                        if explained {
                            expandedDigestExplanations.remove(digest.id)
                        } else {
                            expandedDigestExplanations.insert(digest.id)
                        }
                    }
                } label: {
                    Image(
                        systemName: explained
                            ? "questionmark.circle.fill"
                            : "questionmark.circle"
                    )
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseMintDark)
                    .frame(minWidth: 32, minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(explained ? L("home.digest.collapseExplanation", digest.title) : L("home.digest.showExplanation", digest.title))
            }

            if explained {
                Text(digest.lead)
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseInk.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                ForEach(visibleMetrics) { metric in
                    NavigationLink {
                        GoogleHealthMetricDetailView(metric: metric)
                    } label: {
                        DigestMetricRow(
                            metric: metric,
                            assessment: HealthNarrative.assessment(
                                for: metric,
                                context: store.state.availableGoogleHealthMetrics
                            ),
                            showsExplanation: explained
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(L("home.digest.rowHint", metric.displayTitle))
                    if metric.id != visibleMetrics.last?.id {
                        Divider()
                    }
                }
            }

            if hiddenCount > 0 || expanded {
                Button {
                    withAnimation(
                        reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.1)
                    ) {
                        if expanded {
                            expandedDigestCategories.remove(digest.id)
                        } else {
                            expandedDigestCategories.insert(digest.id)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(expanded ? L("home.digest.collapse") : L("home.digest.expandMore", hiddenCount))
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.bold))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseMintDark)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(PulseDesignSystem.Spacing.lg)
        .background(
            Color.pulseSurface,
            in: RoundedRectangle(cornerRadius: PulseDesignSystem.Radius.card)
        )
        .overlay {
            RoundedRectangle(cornerRadius: PulseDesignSystem.Radius.card)
                .stroke(Color.pulseLine)
        }
    }

    /// 模型抛回来的那句追问，跟着卡片一起长在首页。
    ///
    /// 它本来只在「今日洞察」里——但这条卡片才是用户点开通知后落到的
    /// 地方，追问留在另一屏等于没问。点一个快捷回答直接把这句话发进教练
    /// 对话，省得打字。
    @ViewBuilder
    private var insightFollowUp: some View {
        if let question = store.agentInsightFollowUpQuestion,
           !store.agentInsightQuickReplies.isEmpty
        {
            VStack(alignment: .leading, spacing: 8) {
                Text(question)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { quickReplyButtons }
                    VStack(alignment: .leading, spacing: 8) { quickReplyButtons }
                }
            }
            .padding(.top, 2)
        }
    }

    @ViewBuilder
    private var quickReplyButtons: some View {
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
    }

    private var agentInsight: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(Color.pulseMintDark)
                            .accessibilityHidden(true)
                        Text(L("home.insight.title"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pulseMintDark)
                        Spacer()
                        Text(L("home.insight.badge"))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.pulseMintDark)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.pulseMintSoft, in: Capsule())
                        // 「今天不了」以前藏在展开的抽屉里，得先点一下卡片才
                        // 看得到。不想做的人要的是一个能立刻叉掉的按钮。
                        Button {
                            withAnimation(
                                reduceMotion ? nil : .easeInOut(duration: 0.24)
                            ) {
                                store.respondToInsight(.dismissed)
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color.pulseMuted)
                                .frame(width: 30, height: 30)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("home.insight.dismissLabel"))
                        .accessibilityHint(L("home.insight.dismissHint"))
                    }

                    // 建议"从 5 分钟呼吸开始"却让用户自己去翻那一屏，
                    // 等于没建议。规则声明了落点时，整段正文都可点。
                    Group {
                        if let primaryAction = store.agentInsightActions.first {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(primaryAction.title)
                                    .font(.title3.bold())
                                    .foregroundStyle(Color.pulseInk)
                                if let detail = primaryAction.detail, !detail.isEmpty {
                                    Text(detail)
                                        .font(.subheadline)
                                        .foregroundStyle(Color.pulseMuted)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        } else {
                            Text(store.agentInsightBody)
                                .font(.subheadline)
                                .foregroundStyle(Color.pulseInk.opacity(0.9))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        navigateToInsightDestination()
                    }
                    // 现在每种落点（包括 nil → 教练页）点了都有去处，
                    // 所以一律是按钮。
                    .accessibilityAddTraits(.isButton)

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            ForEach(store.agentInsightEvidence.prefix(3), id: \.self) { evidence in
                                EvidencePill(
                                    title: evidence,
                                    symbol: evidenceSymbol(for: evidence)
                                )
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(store.agentInsightEvidence.prefix(3), id: \.self) { evidence in
                                EvidencePill(
                                    title: evidence,
                                    symbol: evidenceSymbol(for: evidence)
                                )
                            }
                        }
                    }

                    insightFollowUp
                }
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, 14)

            if store.agentInsightActions.first != nil {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        _ = store.acceptInsightIntoPlan()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Spacer()
                        Text(L("home.insight.accept"))
                            .font(.subheadline.weight(.semibold))
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.bold))
                            .accessibilityHidden(true)
                        Spacer()
                    }
                    .foregroundStyle(Color.pulseMintDark)
                    .padding(.vertical, 12)
                    .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(HomePressButtonStyle())
                .accessibilityHint(L("home.insight.acceptHint"))
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
        }
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .stroke(Color.pulseLine)
        }
        .shadow(color: Color.pulseInk.opacity(0.06), radius: 16, y: 7)
        .padding(.top, 2)
    }

    /// 落到规则声明的那一屏。没有落点时点击不做事——模型生成的洞察
    /// 没有 destination，它不该替用户决定跳去哪。
    private func navigateToInsightDestination() {
        switch store.agentInsightDestination {
        case .breathingSession:
            showBreathingSession = true
        case .workout:
            store.selectedTab = .workout
        case .mealLog:
            store.selectedTab = .timeline
        case nil:
            // destination 字段之前写下的旧存档解码出 nil；模型生成的洞察
            // 也没有落点。这两种卡点了都不能毫无反应——落到教练页，
            // 让用户就这条建议继续问下去。
            store.selectedTab = .coach
        }
    }

    private var exerciseReadiness: ExerciseReadinessAssessment {
        if previewsUnknownMascotCard {
            return ExerciseReadinessAssessment(
                level: .unknown,
                guidance: L("home.readiness.unknownGuidance"),
                evidence: []
            )
        }
        return ExerciseReadinessEstimator.assess(
            history: store.state.healthHistory,
            trainingLoads: store.appleTrainingLoads
                + store.state.workouts.map {
                    TrainingLoadSample.inferred(from: $0)
                }
        )
    }

    private var stressLoad: DailyLoadAssessment {
        DailyLoadEstimator.assess(history: store.state.healthHistory)
    }

    /// 参考图里身体年龄是单独一行：左边图标，中间大数字，右边一个
    /// 「↑2 需加强锻炼」的结论徽章。差值只在误差范围之外才敢下结论。
    private var bodyAgeCard: some View {
        ageCard(
            dismiss: .bodyAge,
            dismissLabel: L("home.bodyAge.dismissLabel"),
            hint: L("home.bodyAge.hint")
        ) {
            BodyAgeDetailView()
        } row: {
            bodyAgeRow(showsChevron: false)
        }
    }

    /// ✕ 得留在 NavigationLink 外面：塞进 label 里，整块都是链接的点击区，
    /// 叉号按不动。所以卡片是「链接 + 按钮」并排，边框画在两者外层。
    private func ageCard<Destination: View, Row: View>(
        dismiss card: AppStore.DismissibleHomeCard,
        dismissLabel: String,
        hint: String,
        @ViewBuilder destination: @escaping () -> Destination,
        @ViewBuilder row: () -> Row
    ) -> some View {
        HStack(spacing: 0) {
            NavigationLink(destination: destination) {
                row()
                    .padding(.leading, 16)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(HomePressButtonStyle())
            .accessibilityHint(hint)

            dismissCardButton(
                card,
                label: dismissLabel,
                hint: L("home.card.dismissKeptHint")
            )
            .padding(.trailing, 2)
        }
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22).stroke(Color.pulseLine)
        }
    }

    private func bodyAgeRow(showsChevron: Bool = true) -> some View {
        HStack(spacing: 12) {
                MascotIcon(
                    pose: .peek,
                    fallbackSymbol: "figure.mind.and.body",
                    tint: .pulseBlueDark
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(L("home.bodyAge.title"))
                        .font(.subheadline)
                        .foregroundStyle(Color.pulseMuted)
                    // 与详情页共用同一个写法（「约 33 岁」而不是 33.2）：
                    // 估算区间最窄也有 ±2.5 岁，一位小数是假精度。
                    Text(store.bodyAgeSummary)
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.pulseInk)
                }

                Spacer(minLength: 8)

                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseMuted)
                }
            }
        }

    /// 功能年龄和身体年龄同构：同一行布局、同一套「缺什么」文案，
    /// 差别只在图标颜色和点进去的那一页。
    private var functionalAgeCard: some View {
        ageCard(
            dismiss: .functionalAge,
            dismissLabel: L("home.functionalAge.dismissLabel"),
            hint: L("home.functionalAge.hint")
        ) {
            FunctionalAgeDetailView()
        } row: {
            functionalAgeRow(showsChevron: false)
        }
    }

    private func functionalAgeRow(showsChevron: Bool = true) -> some View {
        HStack(spacing: 12) {
            MascotIcon(
                pose: .point,
                fallbackSymbol: "figure.strengthtraining.functional",
                tint: .pulseMintDark
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(L("home.functionalAge.title"))
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseMuted)
                Text(store.functionalAgeSummary)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.pulseInk)
            }

            Spacer(minLength: 8)

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)
            }
        }
    }

    private var showsBaselineLearningCard: Bool {
        exerciseReadiness.level == .unknown && stressLoad.level == .unknown
    }

    /// 学习模式那一支里只有这两行。两行都收起来，容器就是空的。
    private var learningSectionIsEmpty: Bool {
        Self.learningSectionCards.allSatisfy(store.isHomeCardDismissed)
    }

    /// 非学习模式那一支里的四张卡。
    private var guidanceCardsAreEmpty: Bool {
        Self.guidanceCards.allSatisfy(store.isHomeCardDismissed)
    }

    /// 两份名单和 body 里的 `if !isHomeCardDismissed(...)` 一一对应。
    /// 加卡片时两处一起改——这里少一条，首页就会在该兜底的时候继续留白。
    private static let learningSectionCards: [AppStore.DismissibleHomeCard] = [
        .bodyAge, .functionalAge,
    ]
    private static let guidanceCards: [AppStore.DismissibleHomeCard] = [
        .bodyAge, .functionalAge, .exerciseReadiness, .stressLoad,
    ]

    /// 卡片全被收起时的兜底：说清楚发生了什么，并且就地放回，
    /// 而不是让用户自己去「我的」里翻。
    private var dismissedCardsPlaceholder: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("home.dismissedAll.title"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
            Text(L("home.dismissedAll.detail"))
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                for card in Self.guidanceCards where store.isHomeCardDismissed(card) {
                    store.restoreHomeCard(card)
                }
            } label: {
                Label(L("home.dismissedAll.restore"), systemImage: "pin")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseMintDark)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("homeRestoreDismissedCards")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine)
        }
    }

    /// 恢复分的文案能不能提「基线」，跟着学习卡用的是同一个天数门槛——
    /// 否则会出现同屏一边说「还差 3 天形成基线」、一边说「略低于基线」。
    private var baselineReady: Bool {
        stressLoad.baselineDayCount >= BaselineLearningCardContent.minimumBaselineDays
    }

    private var baselineLearningContent: BaselineLearningCardContent {
        BaselineLearningCardContent(
            baselineDayCount: stressLoad.baselineDayCount
        )
    }

    private var homeLearningSection: some View {
        VStack(spacing: 0) {
            if !store.isHomeCardDismissed(.bodyAge) {
                HStack(spacing: 0) {
                    NavigationLink {
                        BodyAgeDetailView()
                    } label: {
                        bodyAgeRow(showsChevron: false)
                            .padding(.leading, 14)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(HomePressButtonStyle())
                    .accessibilityHint(L("home.bodyAge.hint"))

                    dismissCardButton(
                        .bodyAge,
                        label: L("home.bodyAge.dismissLabel"),
                        hint: L("home.card.dismissKeptHint")
                    )
                    .padding(.trailing, 2)
                }

                Divider()
                    .padding(.leading, 70)
            }

            if !store.isHomeCardDismissed(.functionalAge) {
                HStack(spacing: 0) {
                    NavigationLink {
                        FunctionalAgeDetailView()
                    } label: {
                        functionalAgeRow(showsChevron: false)
                            .padding(.leading, 14)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(HomePressButtonStyle())
                    .accessibilityHint(L("home.functionalAge.hint"))

                    dismissCardButton(
                        .functionalAge,
                        label: L("home.functionalAge.dismissLabel"),
                        hint: L("home.card.dismissKeptHint")
                    )
                    .padding(.trailing, 2)
                }

                Divider()
                    .padding(.leading, 70)
            }

            baselineLearningRow
        }
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.pulseLine)
        }
    }

    private var baselineLearningRow: some View {
        let content = baselineLearningContent

        return Button {
                showBaselineLearningExplanation = true
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "chart.bar.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.pulseMuted)
                        .frame(width: 42, height: 42)
                        .background(Color.pulseSoft, in: Circle())
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 5) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                Text(content.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.pulseInk)
                                baselineLearningStatus(content.status)
                            }

                            VStack(alignment: .leading, spacing: 5) {
                                Text(content.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.pulseInk)
                                baselineLearningStatus(content.status)
                            }
                        }

                        Text(content.detail)
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                            .fixedSize(horizontal: false, vertical: true)

                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(HomePressButtonStyle())
            .accessibilityLabel("\(content.title)，\(content.status)。\(content.detail)")
            .accessibilityHint(content.actionTitle)
    }

    private func baselineLearningStatus(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.bold))
            .foregroundStyle(Color.pulseMuted)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.pulseSoft, in: Capsule())
    }

    /// 三张状态卡右上角的 ✕。它们讲的是「今天怎么样」，所以只叉掉今天——
    /// 明天是新的一天数据，卡片理应回来，否则用户等于永久关掉了一个指标。
    private func dismissCardButton(
        _ card: AppStore.DismissibleHomeCard,
        label: String,
        hint: String = L("home.card.dismissHint")
    ) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                store.dismissHomeCard(card)
            }
        } label: {
            Image(systemName: "xmark")
                .font(.caption2.weight(.bold))
                .foregroundStyle(Color.pulseMuted)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint(hint)
    }

    private var stressLoadCard: some View {
        HStack(alignment: .center, spacing: 12) {
            MascotIcon(
                pose: stressMascotPose,
                fallbackSymbol: "bolt.heart.fill",
                tint: stressLoadTint
            )
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(L("home.stress.title"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                    Text(stressLoad.level.title)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(stressLoadTint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(stressLoadTint.opacity(0.13), in: Capsule())
                    Spacer(minLength: 0)
                    dismissCardButton(.stressLoad, label: L("home.stress.dismissLabel"))
                }
                Text(stressLoad.detail)
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L("home.stress.caveat"))
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if let profile = store.wellnessProfile {
                    Label(
                        L("home.stress.focus", profile.title, profile.homeFocusTitle),
                        systemImage: profile.systemImage
                    )
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.pulseMintDark)
                }
                Button {
                    store.openCoach(with: stressLoad.coachLaunchContext)
                } label: {
                    Label(L("coach.context.ask"), systemImage: "bubble.left.and.bubble.right")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44, alignment: .leading)
                .foregroundStyle(Color.pulseMintDark)
                .accessibilityLabel(
                    L("coach.context.askReminder", L("home.stress.title"))
                )
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine)
        }
        .accessibilityElement(children: .contain)
    }

    /// 主观心情打卡入口。
    ///
    /// 紧挨着「压力与恢复」放：那张卡讲的是手表量到的身体负荷，这张卡收的是
    /// 手表量不到的那一半。两张卡并排，用户才看得出它们不是同一件事。
    /// 首页心情卡和打卡表共用同一张脸——同一天的心情在两处不该长得不一样。
    private func moodMascotPose(_ valence: MoodValence?) -> MascotPose {
        valence.flatMap { MascotPose(rawValue: MoodPalette.mascotAsset(for: $0)) } ?? .greet
    }

    private var moodCheckInCard: some View {
        let digest = store.moodDigest
        // 刚发过压力提醒还没答的时候整张卡换成琥珀色：这一刻问出来的答案
        // 才给那条判定贴上标签，晚几小时再问就是在考记忆力了。
        let followUp = digest.followUp
        let tint = followUp != nil
            ? Color.pulseAmberDark
            : digest.latest.map { MoodPalette.tint(for: $0.valence) }
                ?? Color.pulseMuted
        return HStack(alignment: .center, spacing: 12) {
            // 打卡过就用当天心情对应的那只海星，和打卡表里滑杆上的是同一张；
            // 还没打卡（或有待答的回访）就用招手那只，别用一张脸替用户表态。
            MascotIcon(
                pose: followUp == nil ? moodMascotPose(digest.latest?.valence) : .greet,
                fallbackSymbol: followUp != nil
                    ? "bolt.heart.fill"
                    : digest.latest.map { MoodPalette.symbol(for: $0.valence) }
                        ?? "face.dashed",
                tint: tint
            )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(L("home.mood.title"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                    if followUp == nil, digest.hasCheckInToday {
                        Text(digest.title)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(tint.opacity(0.13), in: Capsule())
                    }
                    Spacer(minLength: 0)
                    dismissCardButton(.moodCheckIn, label: L("home.mood.dismissLabel"))
                }
                Text(followUp?.title ?? (digest.hasCheckInToday ? digest.detail : digest.title))
                    .font(.caption)
                    .foregroundStyle(followUp != nil ? tint : Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if let followUp {
                    Text(followUp.detail)
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !digest.hasCheckInToday {
                    Text(digest.detail)
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 16) {
                    Button {
                        showMoodCheckIn = true
                    } label: {
                        Label(
                            followUp != nil ? L("home.mood.followUpAction") : digest.actionTitle,
                            systemImage: "square.and.pencil"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(followUp != nil ? tint : Color.pulseBlueDark)
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)

                    Button {
                        store.openCoach(with: digest.coachLaunchContext)
                    } label: {
                        Label(
                            L("coach.context.ask"),
                            systemImage: "bubble.left.and.bubble.right"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseMintDark)
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .accessibilityLabel(
                        L("coach.context.askReminder", L("home.mood.title"))
                    )
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(followUp != nil ? tint.opacity(0.45) : Color.pulseLine)
        }
    }

    /// 主观 × 客观的同期对照。
    ///
    /// 只在真的攒够对照天数之后才出现——在那之前它没有任何内容可讲，
    /// 一张写着「暂无数据」的卡片比没有这张卡更糟。
    @ViewBuilder
    private var moodLoadOverlapCard: some View {
        let overlap = store.moodLoadOverlap
        if overlap.isReady {
            HStack(alignment: .top, spacing: 12) {
                MascotIcon(
                    pose: .peek,
                    fallbackSymbol: "arrow.triangle.2.circlepath",
                    tint: .pulseBlueDark
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(L("home.moodOverlap.title"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pulseInk)
                        Spacer(minLength: 0)
                        dismissCardButton(
                            .moodLoadOverlap,
                            label: L("home.moodOverlap.dismissLabel")
                        )
                    }
                    Text(overlap.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseBlueDark)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(overlap.detail)
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(overlap.caveat)
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        store.openCoach(with: overlap.coachLaunchContext)
                    } label: {
                        Label(
                            L("coach.context.ask"),
                            systemImage: "bubble.left.and.bubble.right"
                        )
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44, alignment: .leading)
                    .foregroundStyle(Color.pulseMintDark)
                    .accessibilityLabel(
                        L("coach.context.askReminder", L("home.moodOverlap.title"))
                    )
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine)
            }
            .accessibilityElement(children: .contain)
        }
    }

    private var stressLoadTint: Color {
        switch stressLoad.level {
        case .elevated: .pulseAmberDark
        case .normal: .pulseBlueDark
        case .recovered: .pulseMintDark
        case .unknown: .pulseMuted
        }
    }

    private var dailyLoadCard: some View {
        HStack(alignment: .center, spacing: 12) {
            MascotIcon(
                pose: exerciseMascotPose,
                fallbackSymbol: "figure.run.circle.fill",
                tint: dailyLoadTint
            )
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(L("home.readiness.title"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                    Text(exerciseReadiness.level.title)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(dailyLoadTint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(dailyLoadTint.opacity(0.13), in: Capsule())
                    Spacer(minLength: 0)
                    dismissCardButton(.exerciseReadiness, label: L("home.readiness.dismissLabel"))
                }
                Text(exerciseReadiness.guidance)
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if let extraEvidence = distinctReadinessEvidence {
                    Text(extraEvidence)
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(L("home.readiness.caveat"))
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    store.openCoach(with: exerciseReadiness.coachLaunchContext)
                } label: {
                    Label(L("coach.context.ask"), systemImage: "bubble.left.and.bubble.right")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44, alignment: .leading)
                .foregroundStyle(Color.pulseMintDark)
                .padding(.top, 4)
                .accessibilityLabel(
                    L("coach.context.askReminder", L("home.readiness.title"))
                )
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine)
        }
        .accessibilityElement(children: .contain)
    }

    /// 运动建议的证据第一条就是压力卡正上方已经显示过的 `dailyLoad.detail`。
    /// 同屏把同一句话印两遍没有增量信息，这里挑第一条还没说过的。
    private var distinctReadinessEvidence: String? {
        exerciseReadiness.evidence.first { $0 != stressLoad.detail }
    }

    /// 状态 → 海星姿势。想换表情只改这里，不用碰卡片布局。
    ///
    /// 两张卡同时 unknown 时首页显示的是基线学习卡（见 `showsBaselineLearningCard`），
    /// 所以 `.peek` 不会在两张卡上同时出现。
    private var exerciseMascotPose: MascotPose {
        switch exerciseReadiness.level {
        case .ready: .point       // 适合正常训练：指一指，去练吧
        case .maintain: .greet    // 建议保持强度：元气满满打个招呼
        case .recover: .rest      // 建议恢复优先：累了趴一会
        case .unknown: .shy       // 数据不足：完整表情在小图标里更清楚
        }
    }

    private var stressMascotPose: MascotPose {
        switch stressLoad.level {
        case .elevated: .water    // 偏高：喝杯水，缓一缓
        case .normal: .hug        // 正常：温暖抱抱
        case .recovered: .shy     // 恢复良好：有点不好意思呢
        case .unknown: .peek      // 数据不足：在这里陪着你
        }
    }

    private var dailyLoadTint: Color {
        switch exerciseReadiness.level {
        case .recover: .pulseAmberDark
        case .maintain: .pulseBlueDark
        case .ready: .pulseMintDark
        case .unknown: .pulseMuted
        }
    }

    private func evidenceSymbol(for evidence: String) -> String {
        if evidence.contains("日历") || evidence.contains("会议") {
            return "calendar"
        }
        if evidence.contains("睡眠") {
            return "moon"
        }
        return "heart"
    }

    private var feedbackLabel: String {
        switch store.state.insightFeedback {
        case .pending:
            L("home.feedback.pending")
        case .accepted:
            L("home.feedback.accepted")
        case .dismissed:
            L("home.feedback.dismissed")
        }
    }

    private func feedbackButton(_ title: String, value: InsightFeedback) -> some View {
        Button(title) {
            store.respondToInsight(value)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(
            store.state.insightFeedback == value ? Color.pulseMintDark : Color.pulseMuted
        )
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            store.state.insightFeedback == value ? Color.pulseMintSoft : Color.pulseSurface,
            in: Capsule()
        )
        .overlay {
            Capsule().stroke(Color.pulseLine)
        }
        .buttonStyle(HomePressButtonStyle())
    }

    // 饮食记录已并入时间线主流（TimelineView），主页不再单列。
}

private struct RecoveryAuraView: View {
    let visualState: RecoveryVisualState
    let motionEnabled: Bool
    let reduceMotion: Bool

    private var isPaused: Bool {
        !motionEnabled
    }

    var body: some View {
        // No minimumInterval cap: a 30fps ceiling on a 60/120Hz display reads
        // as stutter. The subtree is Metal-rasterized via drawingGroup below,
        // so per-frame cost stays flat at native refresh rate.
        SwiftUI.TimelineView(.animation(paused: isPaused)) { timeline in
            GeometryReader { proxy in
                // `phase` wraps every cycle and is only fed to 2π-periodic
                // expressions (integer harmonics), so the loop is seamless.
                // Anything non-periodic — gradient rotation, particles —
                // runs off `time`, which never wraps. Mixing the two was the
                // old once-per-cycle visible hitch.
                let phase = animationPhase(at: timeline.date)
                let time = isPaused ? 0 : timeline.date.timeIntervalSinceReferenceDate
                let spatialPhase = reduceMotion ? 0.72 : phase
                let colorBreathing = (sin(phase) + 1) / 2
                let side = min(proxy.size.width, proxy.size.height)

                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    visualState.accentColor.opacity(0.24),
                                    visualState.secondaryColor.opacity(0.08),
                                    .clear,
                                ],
                                center: .center,
                                startRadius: side * 0.08,
                                endRadius: side * 0.50
                            )
                        )
                        .blur(radius: 14)
                        .scaleEffect(
                            reduceMotion
                                ? 0.98
                                : 0.98 + sin(phase) * visualState.morphAmplitude * 0.34
                        )
                        .opacity(reduceMotion ? 0.58 + colorBreathing * 0.28 : 1)

                    OrganicRecoveryShape(
                        phase: spatialPhase,
                        amplitude: visualState.morphAmplitude
                    )
                    .fill(
                        // No white stop: it swept a bright wedge through the
                        // center once per rotation and read as an artifact.
                        AngularGradient(
                            gradient: Gradient(colors: [
                                visualState.softColor.opacity(0.48),
                                visualState.accentColor.opacity(0.42),
                                visualState.secondaryColor.opacity(0.30),
                                visualState.softColor.opacity(0.48),
                            ]),
                            center: .center,
                            startAngle: .degrees(gradientAngle(at: time)),
                            endAngle: .degrees(gradientAngle(at: time) + 360)
                        )
                    )
                    .opacity(reduceMotion ? 0.76 + colorBreathing * 0.20 : 1)
                    .overlay {
                        OrganicRecoveryShape(
                            phase: spatialPhase,
                            amplitude: visualState.morphAmplitude
                        )
                        .stroke(
                            LinearGradient(
                                colors: [
                                    .white.opacity(0.38),
                                    visualState.accentColor.opacity(0.48),
                                    visualState.secondaryColor.opacity(0.30),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.4
                        )
                    }

                    // Soft sheen instead of the old counter-phase white blob:
                    // a diffuse ellipse that drifts with the same phase reads
                    // as light moving across the surface, not a wobbling spot.
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    .white.opacity(0.16),
                                    visualState.secondaryColor.opacity(0.07),
                                    .clear,
                                ],
                                center: .center,
                                startRadius: side * 0.05,
                                endRadius: side * 0.30
                            )
                        )
                        .frame(width: side * 0.64, height: side * 0.64)
                        .blur(radius: 10)
                        .offset(
                            x: side * (-0.10 + (reduceMotion ? 0 : sin(phase) * 0.02)),
                            y: side * (-0.13 + (reduceMotion ? 0 : cos(phase) * 0.02))
                        )
                        .opacity(
                            reduceMotion
                                ? 0.40 + colorBreathing * 0.12 : 0.42 + colorBreathing * 0.14)

                    if !reduceMotion {
                        // Orbits are capped inside the shape's minimum radius,
                        // so the old per-frame mask pass is unnecessary.
                        RecoveryParticleField(
                            time: time,
                            cycleDuration: visualState.cycleDuration,
                            count: visualState.particleCount,
                            orbitTurnsPerCycle: visualState.particleOrbitTurnsPerCycle,
                            primary: visualState.accentColor,
                            secondary: visualState.secondaryColor
                        )
                    }
                }
                .frame(width: side, height: side)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                // Metal rasterization: blur + gradients + Canvas re-render
                // every frame; without this the Core Animation tree is
                // recomposed per frame and the morph visibly hitches.
                .drawingGroup()
            }
        }
        .accessibilityHidden(true)
    }

    private func animationPhase(at date: Date) -> Double {
        guard !isPaused else { return 0.72 }
        return RecoveryAnimationClock.phase(
            elapsed: date.timeIntervalSinceReferenceDate,
            cycleDuration: reduceMotion
                ? visualState.cycleDuration * 1.6
                : visualState.cycleDuration
        )
    }

    /// Continuous rotation from wall-clock time, wrapped at a full turn —
    /// 360° ≡ 0°, so the wrap is invisible. Driving this from the cycle
    /// phase used to snap the gradient back by a partial turn every cycle.
    private func gradientAngle(at time: Double) -> Double {
        guard !isPaused, !reduceMotion else { return 41 }
        let degreesPerSecond =
            360 * visualState.gradientTurnsPerCycle / visualState.cycleDuration
        return (time * degreesPerSecond).truncatingRemainder(dividingBy: 360)
    }
}

private struct OrganicRecoveryShape: Shape {
    let phase: Double
    let amplitude: Double

    func path(in rect: CGRect) -> Path {
        let pointCount = 48
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let baseRadius = Double(min(rect.width, rect.height)) * 0.405
        var points: [CGPoint] = []
        points.reserveCapacity(pointCount)

        for index in 0..<pointCount {
            let angle = Double(index) / Double(pointCount) * .pi * 2
            // Integer phase multiples only: the morph must be exactly
            // 2π-periodic or the shape snaps when the cycle phase wraps.
            let primaryWave = sin(angle * 3 + phase) * amplitude
            let secondaryWave =
                sin(angle * 5 - phase) * amplitude * 0.48
            let broadWave =
                cos(angle * 2 + phase * 2) * amplitude * 0.26
            let wave = primaryWave + secondaryWave + broadWave
            let radius = baseRadius * (1 + wave)
            points.append(
                CGPoint(
                    x: center.x + CGFloat(cos(angle) * radius),
                    y: center.y + CGFloat(sin(angle) * radius)
                )
            )
        }

        guard let first = points.first, let last = points.last else {
            return Path()
        }

        var path = Path()
        path.move(to: midpoint(last, first))
        for index in points.indices {
            let point = points[index]
            let next = points[(index + 1) % pointCount]
            path.addQuadCurve(to: midpoint(point, next), control: point)
        }
        path.closeSubpath()
        return path
    }

    private func midpoint(_ lhs: CGPoint, _ rhs: CGPoint) -> CGPoint {
        CGPoint(x: (lhs.x + rhs.x) / 2, y: (lhs.y + rhs.y) / 2)
    }
}

private struct RecoveryParticleField: View {
    let time: Double
    let cycleDuration: Double
    let count: Int
    let orbitTurnsPerCycle: Double
    let primary: Color
    let secondary: Color

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) * 0.42
            let baseAngularSpeed =
                orbitTurnsPerCycle * .pi * 2 / max(cycleDuration, 0.001)

            for index in 0..<count {
                let seed = Double(index) * 2.399_963
                // Orbits stay inside the morphing shape's minimum radius so
                // the particles never need a mask pass.
                let orbit = radius * (0.20 + pseudoRandom(index) * 0.55)
                // Continuous wall-clock rotation: no cycle wrap, no snap.
                let speed = baseAngularSpeed * (0.86 + Double(index % 5) * 0.07)
                let angle = seed + time * speed
                let drift = sin(time * 0.9 + seed) * radius * 0.035
                let diameter = 2.2 + pseudoRandom(index + 17) * 3.8
                let alpha = 0.20 + (sin(time * 1.6 + seed) + 1) * 0.18
                let point = CGPoint(
                    x: center.x + CGFloat(cos(angle) * orbit + drift),
                    y: center.y + CGFloat(sin(angle) * orbit - drift)
                )
                let rect = CGRect(
                    x: point.x - diameter / 2,
                    y: point.y - diameter / 2,
                    width: diameter,
                    height: diameter
                )
                context.fill(
                    Path(ellipseIn: rect),
                    with: .color((index.isMultiple(of: 3) ? secondary : primary).opacity(alpha))
                )
            }
        }
        .allowsHitTesting(false)
    }

    private func pseudoRandom(_ value: Int) -> Double {
        let raw = sin(Double(value) * 12.9898) * 43_758.5453
        return raw - floor(raw)
    }
}

private struct RecoveryCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let snapshot: RecoverySnapshot
    let visualState: RecoveryVisualState
    let motionEnabled: Bool
    let reduceMotion: Bool
    let isMockData: Bool
    let baselineReady: Bool
    @State private var displayedScore: Int

    init(
        snapshot: RecoverySnapshot,
        visualState: RecoveryVisualState,
        motionEnabled: Bool,
        reduceMotion: Bool,
        isMockData: Bool = false,
        baselineReady: Bool
    ) {
        self.snapshot = snapshot
        self.visualState = visualState
        self.motionEnabled = motionEnabled
        self.reduceMotion = reduceMotion
        self.isMockData = isMockData
        self.baselineReady = baselineReady
        let startingScore =
            reduceMotion
            ? snapshot.score
            : max(0, snapshot.score - min(abs(snapshot.deltaFromYesterday), 12))
        _displayedScore = State(initialValue: startingScore)
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                accessibleRecoverySummary
            } else {
                standardRecoverySummary
            }
        }
        .frame(maxWidth: .infinity)
        .animation(
            reduceMotion ? nil : .easeInOut(duration: 0.65),
            value: visualState
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L("home.recovery.scoreLabel", snapshot.score, snapshot.displayStatus))
        .onAppear {
            updateDisplayedScore(snapshot.score)
        }
        .onChange(of: snapshot.score) { _, nextScore in
            updateDisplayedScore(nextScore)
        }
    }

    // 光斑内部已经写了「恢复状态 / 分数 / 状态短语」，旁边再放一个同义
    // 标题（"需要关注"vs"身体需要留意"）只会让顶部拥挤。改为居中单列：
    // 光斑说状态，下面一行说原因，不再说第二遍。
    // 光斑是主角：放大占满视觉中心，下面只留一句弱化的短提示。
    // 数据来源（真实/模拟）的说明收进 info 详情页，不在首页反复声明。
    private var standardRecoverySummary: some View {
        VStack(spacing: 2) {
            ZStack {
                RecoveryAuraView(
                    visualState: visualState,
                    motionEnabled: motionEnabled,
                    reduceMotion: reduceMotion
                )
                .frame(width: 216, height: 202)

                recoveryText
            }
            .frame(width: 222, height: 208)

            Text(recoveryNarrative)
                .font(.caption2)
                .foregroundStyle(Color.pulseMuted.opacity(0.75))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
    }

    private var accessibleRecoverySummary: some View {
        ViewThatFits(in: .vertical) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("home.recovery.status"))
                        .font(.headline)
                    Text("\(displayedScore)")
                        .font(.largeTitle.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                        .contentTransition(.numericText(value: Double(displayedScore)))
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 8) {
                    Text(snapshot.displayStatus)
                        .font(.headline)
                        .foregroundStyle(visualState.accentDarkColor)
                    recoveryEvidence
                    Label(L("home.recovery.viewExplanation"), systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text(L("home.recovery.status"))
                    .font(.headline)
                Text("\(displayedScore) · \(snapshot.displayStatus)")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                recoveryEvidence
                Label(L("home.recovery.viewCalcExplanation"), systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var recoveryText: some View {
        VStack(spacing: 5) {
            Text(L("home.recovery.status"))
                .font(.subheadline)
            Text("\(displayedScore)")
                .font(.system(size: 44, weight: .medium, design: .rounded))
                .tracking(-2)
                .contentTransition(.numericText(value: Double(displayedScore)))
            Text(snapshot.displayStatus)
                .font(.caption.weight(.bold))
                .foregroundStyle(visualState.accentDarkColor)
        }
        .foregroundStyle(Color.pulseInk)
    }

    /// 基线还没攒够天数时，这四句话里的「低于基线」「指标偏低」都没有比较
    /// 对象——同一屏下方的学习卡正写着「还差约 3 天形成个人基线」。宁可先
    /// 只报分数，也不要给一个自己都不成立的结论。
    private var recoveryNarrative: String {
        guard baselineReady else {
            return L("home.recovery.narrative.baselineBuilding")
        }
        switch visualState {
        case .ready:
            return L("home.recovery.narrative.ready")
        case .steady:
            return L("home.recovery.narrative.steady")
        case .attention:
            return L("home.recovery.narrative.attention")
        case .rest:
            return L("home.recovery.narrative.rest")
        }
    }

    @ViewBuilder
    private var recoveryEvidence: some View {
        if snapshot.deltaFromYesterday == 0 {
            // 模拟账户下不宣称"真实指标"，与指标行的"模拟"标签保持一致口径。
            Label(
                isMockData ? L("home.recovery.evidenceMock") : L("home.recovery.evidenceReal"),
                systemImage: "checkmark.shield"
            )
            .font(.caption2)
            .foregroundStyle(Color.pulseMuted)
        } else {
            Label(
                L("home.recovery.deltaFromYesterday", snapshot.deltaFromYesterday.formatted(.number.sign(strategy: .always()))),
                systemImage: snapshot.deltaFromYesterday > 0 ? "arrow.up" : "arrow.down"
            )
            .font(.caption2)
            .foregroundStyle(Color.pulseMuted)
        }
    }

    private func updateDisplayedScore(_ score: Int) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.78, bounce: 0.08)) {
            displayedScore = score
        }
    }
}

extension RecoveryVisualState {
    fileprivate var accentColor: Color {
        switch self {
        case .ready: .pulseMint
        case .steady: .pulseBlue
        case .attention: .pulseAmber
        case .rest: .pulseCoral
        }
    }

    fileprivate var accentDarkColor: Color {
        switch self {
        case .ready: .pulseMintDark
        case .steady: .pulseBlueDark
        case .attention: .pulseAmberDark
        case .rest: .pulseCoralDark
        }
    }

    fileprivate var softColor: Color {
        switch self {
        case .ready: .pulseMintSoft
        case .steady: .pulseBlueSoft
        case .attention: .pulseAmberSoft
        case .rest: .pulseCoralSoft
        }
    }

    fileprivate var secondaryColor: Color {
        switch self {
        case .ready: .cyan
        case .steady: .indigo
        case .attention: .yellow
        case .rest: .pink
        }
    }

    fileprivate var hueRotation: Angle {
        switch self {
        case .ready: .degrees(0)
        case .steady: .degrees(52)
        case .attention: .degrees(-116)
        case .rest: .degrees(168)
        }
    }

    fileprivate var ringScale: Double {
        1 + (haloScale - 1) * 0.60
    }
}

private struct DigestMetricRow: View {
    let metric: GoogleHealthMetricSummary
    let assessment: HealthNarrative.Assessment
    var showsExplanation = false

    /// 颜色编码状态而不是分类：正常读数是中性 ink，只有超出常见
    /// 范围的读数用 amber 提醒。分类身份留给图标。
    private var valueColor: Color {
        assessment.tone == .attention ? .pulseAmberDark : .pulseInk
    }

    private var iconColor: Color {
        assessment.tone == .attention ? .pulseAmberDark : metric.homeColor
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: metric.homeSymbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(iconColor)
                .frame(width: 26, height: 26)
                .background(iconColor.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(metric.displayTitle)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                    Spacer(minLength: 6)
                    Text(metric.formattedValue ?? "—")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(valueColor)
                    Image(systemName: "chevron.right")
                        .font(.caption2.bold())
                        .foregroundStyle(Color.pulseMuted.opacity(0.7))
                }
                if showsExplanation {
                    Text(assessment.text)
                        .font(.caption)
                        .foregroundStyle(
                            assessment.tone == .attention
                                ? Color.pulseAmberDark
                                : Color.pulseMuted
                        )
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                } else if
                    assessment.tone == .attention,
                    let verdict = assessment.verdict
                {
                    // 只有需要留意的读数才带标签。十几行整齐的"常见范围内"
                    // 不携带增量信息，只会把唯一的异常项淹掉；正常项留白，
                    // 整体情况交给分组标题上的汇总。
                    Text(verdict)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.pulseAmberDark)
                }
            }
        }
        .padding(.vertical, showsExplanation ? 10 : 7)
        .contentShape(Rectangle())
    }
}

struct GoogleHealthMetricDetailView: View {
    @EnvironmentObject private var store: AppStore
    let metric: GoogleHealthMetricSummary

    private var narrative: HealthNarrative.Assessment {
        HealthNarrative.assessment(
            for: metric,
            context: store.state.availableGoogleHealthMetrics
        )
    }

    /// 只有心率这一条现在留了整条序列。别的指标仍是单点，画不出曲线，
    /// 也不该假装能画。
    private var heartRateSeries: [HeartRateSample] {
        metric.id == "heart-rate" ? store.state.heartRateSeries : []
    }

    /// 两个点才算走势。一个点连起来是个点，画出来只会让人以为
    /// 今天就测了这么一次。
    private var showsHeartRateCurve: Bool {
        heartRateSeries.count >= 2
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: metric.homeSymbol)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(metric.homeColor)
                        .frame(width: 48, height: 48)
                        .background(metric.homeColor.opacity(0.13), in: Circle())

                    Text(metric.categoryTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(metric.homeColor)

                    Text(metric.formattedValue ?? L("home.metric.noData"))
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.pulseInk)

                    if let range = heartRateSeries.beatsPerMinuteRange {
                        Text(
                            L(
                                "home.metricDetail.heartRateRange",
                                range.lowest,
                                range.highest
                            )
                        )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseMuted)
                        .monospacedDigit()
                    }

                    Text(metric.isAvailable ? narrative.text : metric.statusExplanation)
                        .font(.subheadline)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    if let hint = metric.plainLanguageHint {
                        Label(hint, systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    metric.homeColor.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 24)
                )

                if showsHeartRateCurve {
                    heartRateCurveCard
                }

                VStack(spacing: 0) {
                    detailRow(L("home.metricDetail.timeRange"), value: metric.periodTitle)
                    Divider()
                    detailRow(
                        L("home.metricDetail.recordedAt"),
                        value: metric.observedAt?.pulseFormatted(
                            date: .abbreviated,
                            time: .shortened
                        ) ?? L("home.metricDetail.noTime")
                    )
                    Divider()
                    detailRow(L("home.metricDetail.source"), value: metric.source ?? "Google Health")
                }
                .padding(.horizontal, 16)
                .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
                .overlay {
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color.pulseLine)
                }

                if let actionTitle = metric.recoveryActionTitle {
                    Button {
                        if metric.status == .error {
                            Task { await store.connectGoogleHealth() }
                        } else {
                            store.selectedTab = .profile
                        }
                    } label: {
                        Label(actionTitle, systemImage: "arrow.clockwise.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.pulseMint)
                }

                // 有全天曲线时这句就是错的——它说的是「只有一个读数」。
                if !showsHeartRateCurve {
                    Label(
                        L("home.metricDetail.singleReading"),
                        systemImage: "clock.arrow.circlepath"
                    )
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .padding(14)
                    .background(
                        Color.pulseSurfaceRaised,
                        in: RoundedRectangle(cornerRadius: 16)
                    )
                }

                Label(
                    store.showsMockAttribution
                        ? L("home.metricDetail.mockNote")
                        : L("home.metricDetail.realNote"),
                    systemImage: "checkmark.shield"
                )
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .padding(14)
                .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 16))
            }
            .padding(20)
        }
        .background(Color.pulseSoft.ignoresSafeArea())
        .navigationTitle(metric.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func detailRow(_ title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(Color.pulseMuted)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.pulseInk)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 13)
    }

    private var heartRateCurveCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("home.metricDetail.heartRateCurve"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                Spacer()
                Text(
                    L(
                        "home.metricDetail.heartRateSamples",
                        heartRateSeries.count
                    )
                )
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .monospacedDigit()
            }

            Chart(heartRateSeries, id: \.observedAt) { sample in
                LineMark(
                    x: .value(L("home.metricDetail.heartRateCurve"), sample.observedAt),
                    y: .value(metric.displayTitle, sample.beatsPerMinute)
                )
                .foregroundStyle(metric.homeColor)
                // 心率本来就是抖的。catmullRom 会把毛刺磨成漂亮的波浪，
                // 那是画出来的平滑，不是测出来的。
                .interpolationMethod(.linear)
            }
            .frame(height: 180)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisGridLine().foregroundStyle(Color.pulseLine)
                    // 轴标签跟界面语言走，不跟系统 locale——否则英文界面上
                    // 会冒出「6时」，跟 pulseFormatted 治的是同一个病。
                    AxisValueLabel(
                        format: Date.FormatStyle.dateTime.hour()
                            .locale(LocalizationStore.shared.locale)
                    )
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Color.pulseLine)
                    if let raw = value.as(Int.self) {
                        AxisValueLabel { Text("\(raw)") }
                    }
                }
            }
            .accessibilityLabel(L("home.metricDetail.heartRateCurve"))
            .accessibilityValue(
                heartRateSeries.beatsPerMinuteRange.map {
                    L("home.metricDetail.heartRateRange", $0.lowest, $0.highest)
                } ?? ""
            )

            Text(L("home.metricDetail.heartRatePartialDay"))
                .font(.caption2)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.pulseLine)
        }
    }
}

private struct RecoveryExplanationView: View {
    @Environment(\.dismiss) private var dismiss
    let snapshot: RecoverySnapshot
    let assessment: RecoveryAssessment
    let sourceNames: [String]
    let isMockAccount: Bool
    let historyDayCount: Int

    private var completenessPercent: Int {
        Int((assessment.completeness * 100).rounded())
    }

    /// A personal baseline needs roughly two weeks of history; until then the
    /// score is a single-day reading against generic reference ranges.
    private var baselineNote: String? {
        guard historyDayCount < 14 else {
            return nil
        }
        return historyDayCount <= 1
            ? L("home.recovery.baselineDay1")
            : L("home.recovery.baselineProgress", historyDayCount)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if isMockAccount {
                        Label(L("home.recovery.mockResultBadge"), systemImage: "testtube.2")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.pulseBlueDark)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.pulseBlueSoft, in: RoundedRectangle(cornerRadius: 12))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(snapshot.score)")
                                .font(.system(size: 54, weight: .bold, design: .rounded))
                            MetricInfoButton(topic: .recovery)
                            Spacer(minLength: 0)
                        }
                        Text(snapshot.displayStatus)
                            .font(.title3.weight(.semibold))
                        ProgressView(value: assessment.completeness)
                            .tint(Color.pulseMint)
                        Text(
                            L("home.recovery.completeness", completenessPercent, assessment.availableEvidenceCount, assessment.expectedEvidenceCount)
                        )
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 20))

                    Text(L("home.recovery.breakdownTitle"))
                        .font(.headline)

                    ForEach(assessment.contributions, id: \.kind) { contribution in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(contribution.title)
                                    .font(.subheadline.weight(.semibold))
                                MetricInfoButton(topic: MetricTopic(contribution.kind))
                                Text(contribution.observedValue)
                                    .font(.caption)
                                    .foregroundStyle(Color.pulseMuted)
                                Spacer()
                                Text("\(contribution.score)/100")
                                    .font(.subheadline.weight(.bold))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.pulseMintDark)
                            }
                            ProgressView(value: Double(contribution.score), total: 100)
                                .tint(Color.pulseMint)
                        }
                        .padding(14)
                        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 16))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.pulseLine)
                        }
                    }

                    if !assessment.missingEvidenceTitles.isEmpty {
                        Label(
                            L("home.recovery.missing", assessment.missingEvidenceTitles.joined(separator: L("home.listSeparator"))),
                            systemImage: "exclamationmark.circle"
                        )
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                    }

                    // 分数怎么来的说完之后，接着要问的是「那我能做什么」。
                    // 和统计页、睡眠详情页共用同一块。
                    MetricImprovementSection(
                        definition: MetricExplainer.definition(for: .recovery)
                    )

                    // 算法、基线、来源与免责说明默认折叠，页面只留分数
                    // 与各项观测值；缺数据警告保持常显。
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(assessment.contributions, id: \.kind) { contribution in
                                Text(L("home.recovery.contributionLine", contribution.title, contribution.explanation))
                            }
                            Text(L("home.recovery.formulaNote"))
                            if let baselineNote {
                                Text(baselineNote)
                            }
                            Text(
                                L("home.recovery.sourceLine", sourceNames.isEmpty ? L("home.recovery.noSource") : sourceNames.joined(separator: L("home.listSeparator")))
                            )
                            Text(L("home.recovery.disclaimer"))
                        }
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                    } label: {
                        Text(L("home.recovery.calcLabel"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.pulseMuted)
                    }
                    .tint(Color.pulseMuted)
                }
                .padding(20)
            }
            .background(Color.pulseSoft)
            .navigationTitle(L("home.recovery.navTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("home.done")) { dismiss() }
                }
            }
        }
    }
}

extension GoogleHealthMetricSummary {
    /// Google/Fitbit 的原始指标名直译成中文后，很多对普通用户是黑话：
    /// 「活动分钟」和「活动区间分钟」看起来像同一个东西。详情页用一句话
    /// 说清各自的口径。
    fileprivate var plainLanguageHint: String? {
        switch id {
        case "active-minutes":
            L("home.hint.activeMinutes")
        case "active-zone-minutes":
            L("home.hint.activeZoneMinutes")
        case "activity-level":
            L("home.hint.activityLevel")
        case "vo2-max", "daily-vo2-max", "run-vo2-max":
            L("home.hint.vo2Max")
        case "calories-in-heart-rate-zone":
            L("home.hint.caloriesInHrZone")
        case "time-in-heart-rate-zone":
            L("home.hint.timeInHrZone")
        case "daily-respiratory-rate", "respiratory-rate-sleep-summary":
            L("home.hint.respiratoryRate")
        default:
            nil
        }
    }

    fileprivate var homeSymbol: String {
        PulseDesignSystem.Icon.googleHealthMetric(id: id)
    }

    // 分类身份色只上图标（soft 底圆圈），全部取自 token；
    // 数值颜色由行视图按状态决定，不再跟分类走。
    fileprivate var homeColor: Color {
        switch category {
        case "活动与体能": .pulseMintDark
        case "健康指标": .pulseCoralDark
        case "睡眠": .pulseBlueDark
        case "营养": .pulseAmberDark
        default: .pulseBlueDark
        }
    }
}

private struct SedentarySummaryCard: View {
    let summary: SedentaryDaySummary?
    let metric: GoogleHealthMetricSummary
    let onOpenDetail: () -> Void
    let onAskCoach: () -> Void

    private var statusText: String {
        if let summary {
            return L("home.sedentary.statusCount", summary.periods.count)
        }
        return switch metric.status {
        case .empty:
            L("home.sedentary.empty")
        case .permissionRequired:
            L("home.sedentary.permission")
        case .error:
            L("home.sedentary.error")
        case .available:
            L("home.sedentary.noBreakdown")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onOpenDetail) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "chair.lounge.fill")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Color.pulseAmberDark)
                            .frame(width: 44, height: 44)
                            .background(Color.pulseAmberSoft, in: RoundedRectangle(cornerRadius: 14))
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 3) {
                            // 数据口径是"佩戴但未移动"，标题不夸大成"久坐"，
                            // 与底部"静止不等于坐姿"的说明保持一致。
                            Text(L("home.sedentary.title"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.pulseInk)
                            Text(statusText)
                                .font(.caption)
                                .foregroundStyle(Color.pulseMuted)
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.pulseMuted)
                    }

                    if let summary {
                        HStack(spacing: 0) {
                            sedentaryValue(
                                title: L("home.sedentary.total"),
                                value: Self.durationLabel(summary.totalMinutes)
                            )
                            Divider().frame(height: 34)
                            sedentaryValue(
                                title: L("home.sedentary.longest"),
                                value: Self.durationLabel(
                                    summary.longestPeriod?.durationMinutes ?? 0
                                )
                            )
                            Divider().frame(height: 34)
                            sedentaryValue(
                                title: L("home.sedentary.periods"),
                                value: L("home.sedentary.periodCount", summary.periods.count)
                            )
                        }
                    }

                    Label(L("home.sedentary.caveatShort"), systemImage: "info.circle")
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                }
                .padding(PulseDesignSystem.Spacing.lg)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(L("home.sedentary.hint"))

            Divider()
                .padding(.horizontal, PulseDesignSystem.Spacing.lg)

            Button(action: onAskCoach) {
                HStack {
                    Label(
                        L("coach.context.ask"),
                        systemImage: "bubble.left.and.bubble.right"
                    )
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .accessibilityHidden(true)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.pulseMintDark)
                .padding(.horizontal, PulseDesignSystem.Spacing.lg)
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                L("coach.context.askReminder", L("home.sedentary.title"))
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.pulseSurface,
            in: RoundedRectangle(cornerRadius: PulseDesignSystem.Radius.card)
        )
        .overlay {
            // 描边用中性色：久坐时段是一条普通的当日事实，原来的琥珀色
            // 描边把它变成整屏最抢眼的东西，读起来像在报警。
            RoundedRectangle(cornerRadius: PulseDesignSystem.Radius.card)
                .stroke(Color.pulseLine)
        }
        .accessibilityElement(children: .contain)
    }

    private func sedentaryValue(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(Color.pulseMuted)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func durationLabel(_ minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours == 0 { return L("home.duration.minutes", remainder) }
        if remainder == 0 { return L("home.duration.hours", hours) }
        return L("home.duration.hoursMinutes", hours, remainder)
    }
}

private struct SedentaryDetailView: View {
    let summary: SedentaryDaySummary?
    let metric: GoogleHealthMetricSummary
    let syncedAt: Date?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let summary {
                    summaryHeader(summary)

                    Text(L("home.sedentary.segmentsTitle"))
                        .font(.headline)
                        .foregroundStyle(Color.pulseInk)

                    VStack(spacing: 0) {
                        ForEach(Array(summary.periods.enumerated()), id: \.element.id) {
                            index,
                            period in
                            SedentaryPeriodRow(
                                period: period,
                                isLongest: period.id == summary.longestPeriod?.id
                            )
                            if index < summary.periods.count - 1 {
                                Divider().padding(.leading, 54)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20)
                            .stroke(Color.pulseLine)
                    }
                } else {
                    ContentUnavailableView(
                        L("home.sedentary.emptyTitle"),
                        systemImage: "chair.lounge",
                        description: Text(emptyDescription)
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Label(L("home.sedentary.howToRead"), systemImage: "info.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseAmberDark)
                    Text(L("home.sedentary.explanation"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                    if let syncedAt {
                        Text(L("home.sedentary.lastSync", syncedAt.pulseFormatted(date: .abbreviated, time: .shortened)))
                            .font(.caption2)
                            .foregroundStyle(Color.pulseMuted)
                    }
                }
                .padding(14)
                .background(
                    Color.pulseAmberSoft.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
            }
            .padding(16)
        }
        .background(Color.pulseBackground)
        .navigationTitle(L("home.sedentary.title"))
        .navigationBarTitleDisplayMode(.inline)
        .hidesRootTabBar()
    }

    private var emptyDescription: String {
        switch metric.status {
        case .permissionRequired:
            L("home.sedentary.emptyPermission")
        case .error:
            L("home.sedentary.emptyError")
        case .empty:
            L("home.sedentary.emptyNoData")
        case .available:
            L("home.sedentary.emptyNoSegments")
        }
    }

    private func summaryHeader(_ summary: SedentaryDaySummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("home.sedentary.todayTotal"))
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
            Text(SedentarySummaryCard.durationLabel(summary.totalMinutes))
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .foregroundStyle(Color.pulseInk)
                .monospacedDigit()
            HStack {
                Label(
                    L("home.sedentary.longestValue", SedentarySummaryCard.durationLabel(summary.longestPeriod?.durationMinutes ?? 0)),
                    systemImage: "hourglass"
                )
                Spacer()
                Text(L("home.sedentary.periodCount", summary.periods.count))
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.pulseAmberDark)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pulseAmberSoft, in: RoundedRectangle(cornerRadius: 22))
    }
}

private struct SedentaryPeriodRow: View {
    let period: SedentaryPeriod
    let isLongest: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(spacing: 3) {
                Circle()
                    .fill(isLongest ? Color.pulseCoral : Color.pulseAmber)
                    .frame(width: 10, height: 10)
                Rectangle()
                    .fill(Color.pulseLine)
                    .frame(width: 2, height: 32)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(timeRange)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                        .monospacedDigit()
                    Spacer()
                    if isLongest {
                        Text(L("home.sedentary.longestBadge"))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.pulseCoralDark)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.pulseCoralSoft, in: Capsule())
                    }
                }
                Text(
                    L("home.sedentary.periodDetail", SedentarySummaryCard.durationLabel(period.durationMinutes), period.source)
                )
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private var timeRange: String {
        let start = period.startedAt.pulseTimeText
        let end = period.endedAt.pulseTimeText
        return "\(start)–\(end)"
    }
}

private struct MetricCard: View {
    let metric: HealthMetric
    let cardIndex: Int

    private var color: Color {
        switch metric.id {
        case .sleep: .pulseBlueDark
        case .hrv, .restingHeartRate: .pulseCoralDark
        case .steps, .activeEnergy: .pulseMintDark
        }
    }

    /// HRV 原来也用心形，和静息心率两张卡并排时几乎分不出谁是谁；
    /// 改用心电波形，与统计页的 HRV 图标统一。
    private var symbol: String {
        switch metric.id {
        case .sleep: "moon.fill"
        case .hrv: "waveform.path.ecg"
        case .restingHeartRate: "heart.fill"
        case .steps: "shoeprints.fill"
        case .activeEnergy: "flame.fill"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(color)
                Text(metric.id.compactTitle)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Color.pulseMuted.opacity(0.6))
            }

            // 数值是这张卡唯一的主角，用大号圆体数字压过其余元素；
            // 中性色，彩色留给图标做身份识别，状态色只在
            // 异常时出现（DESIGN.md 第 1 节）。
            Text(metric.value)
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.pulseInk)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            // 这是最近个人范围里的相对位置，不冒充统一健康目标。
            ProgressView(value: metric.samples.last ?? 0)
                .tint(color)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        // 截断只对看得见的人管用：他们能看出后面还有字，点进去就是。
        // 读屏用户没有这个线索，所以标签念完整的 detail。标题也换成全称
        // ——compactTitle 是为那六七个字符宽的格子准备的，读屏没有宽度
        // 限制；且必须是 displayTitle，`title` 是随状态写盘的回落值。
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            metric.detail.isEmpty
                ? "\(metric.displayTitle)，\(metric.value)"
                : "\(metric.displayTitle)，\(metric.value)。\(metric.detail)"
        )
        .overlay(alignment: .leading) {
            if cardIndex > 0 {
                // 这里原来是 `Divider()`。Divider 在 HStack 之外没有方向可推断，
                // 会退回成一条横线——于是四张卡各自被一道横杠从数值中间划过，
                // 看着像每个数字下面拖了条长短不一的尾巴。分栏要的是竖线，
                // 就画一条明确的竖线。
                Rectangle()
                    .fill(Color.pulseLine)
                    .frame(width: 1)
                    .padding(.vertical, 5)
            }
        }
    }
}

/// 海星的动作合集。每个 case 对应 Assets.xcassets 里一张同名图（透明底、方形、居中）。
///
/// 资产没入库时 `MascotIcon` 会退回 SF Symbol，所以缺图不影响构建和现有观感。
private enum MascotPose: String {
    case greet = "MascotGreet"
    case peek = "MascotPeek"
    case hug = "MascotHug"
    case point = "MascotPoint"
    case rest = "MascotRest"
    case shy = "MascotShy"
    case water = "MascotWater"
    case sleep = "MascotSleep"

    var isAvailable: Bool { UIImage(named: rawValue) != nil }
}

/// 卡片左侧的陪伴角色：海星直接融入卡片；缺少资产时退回原来的 SF Symbol。
private struct MascotIcon: View {
    let pose: MascotPose
    let fallbackSymbol: String
    let tint: Color

    private let diameter: CGFloat = 44

    var body: some View {
        Group {
            if pose.isAvailable {
                Image(pose.rawValue)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: fallbackSymbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: Color.pulseInk.opacity(0.08), radius: 3, y: 2)
        .accessibilityHidden(true)
    }
}

private struct BaselineLearningCompanion: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Image("HomeActionStar")
            .resizable()
            .scaledToFit()
            .frame(
                width: dynamicTypeSize.isAccessibilitySize ? 62 : 54,
                height: dynamicTypeSize.isAccessibilitySize ? 44 : 38,
                alignment: .bottom
            )
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

private struct BaselineLearningExplanationView: View {
    @Environment(\.dismiss) private var dismiss

    let content: BaselineLearningCardContent

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(L("home.baseline.accumulated"))
                                .font(.subheadline)
                                .foregroundStyle(Color.pulseMuted)
                            Spacer()
                            Text(content.progressText)
                                .font(.headline)
                                .foregroundStyle(Color.pulseInk)
                        }

                        ProgressView(
                            value: Double(
                                min(
                                    content.baselineDayCount,
                                    BaselineLearningCardContent.minimumBaselineDays
                                )
                            ),
                            total: Double(BaselineLearningCardContent.minimumBaselineDays)
                        )
                        .tint(Color.pulseMint)
                    }
                    .padding(16)
                    .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 18))

                    Text(L("home.baseline.body"))
                        .font(.subheadline)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 12) {
                        baselineRequirement(
                            L("home.baseline.wearTitle"),
                            detail: L("home.baseline.wearDetail"),
                            symbol: "applewatch"
                        )
                        Divider()
                        baselineRequirement(
                            L("home.baseline.syncTitle"),
                            detail: L("home.baseline.syncDetail"),
                            symbol: "arrow.triangle.2.circlepath"
                        )
                    }
                    .padding(16)
                    .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18)
                            .stroke(Color.pulseLine)
                    }

                    Label(content.nextStep, systemImage: "calendar.badge.clock")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseBlueDark)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(L("home.baseline.disclaimer"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                }
                .padding(20)
                .padding(.bottom, 28)
            }
            .background(Color.pulseBackground)
            .navigationTitle(content.explanationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("home.done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func baselineRequirement(
        _ title: String,
        detail: String,
        symbol: String
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.pulseMintDark)
                .frame(width: 34, height: 34)
                .background(Color.pulseMintSoft, in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct EvidencePill: View {
    let title: String
    let symbol: String

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.caption2)
            .foregroundStyle(Color.pulseMuted)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .overlay {
                Capsule().stroke(Color.pulseLine)
            }
    }
}

private struct MealThumbnail: View {
    let image: String
    let title: String
    let time: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Image(image)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 92)
                    .clipped()

                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                    .padding(.horizontal, 9)
                    .padding(.top, 7)
                Text(time)
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
                    .padding(.horizontal, 9)
                    .padding(.top, 2)
                    .padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.pulseSurface)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.pulseLine)
            }
        }
        .buttonStyle(HomePressButtonStyle())
        .accessibilityLabel("\(title), \(time)")
    }
}

private struct HomeEntryModifier: ViewModifier {
    let isVisible: Bool
    let delay: Double
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let visible = reduceMotion || isVisible
        content
            .offset(y: visible ? 0 : 12)
            .scaleEffect(visible ? 1 : 0.985)
            .animation(
                reduceMotion
                    ? nil
                    : .spring(duration: 0.56, bounce: 0.14).delay(delay),
                value: isVisible
            )
    }
}

private struct HomePressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(
                reduceMotion ? nil : .spring(duration: 0.24, bounce: 0.18),
                value: configuration.isPressed
            )
    }
}

extension View {
    fileprivate func homeEntry(isVisible: Bool, delay: Double, reduceMotion: Bool) -> some View {
        modifier(
            HomeEntryModifier(
                isVisible: isVisible,
                delay: delay,
                reduceMotion: reduceMotion
            )
        )
    }
}
