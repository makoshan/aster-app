import EventKit
import Foundation
import SwiftUI
import os

/// 诊断日志。用 os.Logger 而不是 print：**OSLog 默认对字符串插值打码，print 不会**，
/// 裸 print 的内容会原样进上架版 stdout。错误详情走 `privacy: .private`——
/// DEBUG 下照常可读，Release 下自动打码，比逐处包 `#if DEBUG` 省事且不会漏。
let asterLog = Logger(subsystem: "org.example.aster", category: "store")

@MainActor
final class AppStore: ObservableObject {
    enum Tab: Hashable {
        case home
        case timeline
        case workout
        case coach
        case profile
    }

    enum ConnectionState: Equatable {
        case notRequested
        case connecting
        case configured
        case authorizationRequired
        case connected
        case unavailable

        var label: String {
            switch self {
            case .notRequested:
                L("store.connectionState.notRequested")
            case .connecting:
                L("store.connectionState.connecting")
            case .configured:
                L("store.connectionState.configured")
            case .authorizationRequired:
                L("store.connectionState.authorizationRequired")
            case .connected:
                L("store.connectionState.connected")
            case .unavailable:
                L("store.connectionState.unavailable")
            }
        }

        var tint: Color {
            switch self {
            case .connected:
                .pulseMintDark
            case .configured:
                .pulseBlueDark
            case .connecting, .authorizationRequired:
                .pulseAmberDark
            case .unavailable:
                .pulseCoralDark
            case .notRequested:
                .pulseMuted
            }
        }
    }

    @Published var state: AsterState
    @Published var selectedTab: Tab
    /// 生理指标页发来的一次性请求。只负责把用户送到现有的报告选择器，
    /// 不保存照片、OCR 文字或任何医疗结果。
    @Published private(set) var shouldPresentMedicalDocumentPicker = false
    @Published var isEditingMeal = false
    @Published var mealSavedMessage: String?
    @Published var healthConnection: ConnectionState = .notRequested
    @Published var googleHealthConnection: ConnectionState = .notRequested
    @Published var cenewBandConnection: ConnectionState = .notRequested

    /// 用户在 App 里断开过 Apple 健康。系统授权仍然握在 iOS 手上，
    /// 但这一位一旦为真，我们就不再读、也不再把读到的写下来。
    @Published private(set) var appleHealthDisconnected = false

    /// Apple 健康里最近样本的实际写入方。仅保存来源名称、
    /// 指标类型和最后样本时间，不包含健康数值。
    @Published private(set) var appleHealthOrigins: HealthDataOriginSnapshot?
    @Published var calendarConnection: ConnectionState = .notRequested
    /// Today's calendar entries, auto-merged into the timeline when the user
    /// has granted calendar access.
    @Published private(set) var calendarTimelineEvents: [CalendarTimelineEvent] = []
    @Published private(set) var dismissedHomeCards: Set<String> =
        AppStore.loadDismissedHomeCards()
    @Published var backendConnection: ConnectionState
    @Published var isConnectingData = false
    @Published var isConnectingGoogleHealth = false
    @Published private(set) var isRefreshingHealthData = false
    @Published var integrationMessage: String?
    @Published var mealAnalysisMessage: String?
    /// 一次刷新之后到底发生了什么。过去这四种情况长得一模一样——
    /// 都是"转一圈，界面纹丝不动"：读取失败但有旧数据、数据确实没变、
    /// 演示账户根本不联网、以及真的更新了。分不清就只能怀疑是坏了。
    @Published private(set) var refreshStatus: RefreshStatus?
    /// Google 那条路失败与否，`refreshGoogleHealthIfDue` 的返回值分不出来：
    /// 它对「失败」和「没到刷新时间」都返回 false。
    private var googleHealthRefreshFailure: GoogleHealthRefreshFailure?

    enum GoogleHealthRefreshFailure {
        /// 网络到不了 Google。在大陆这是常态而不是故障，所以不该每次刷新
        /// 都在首页压一条红字——Apple 健康那份数据是好的。
        case unreachable
        case other
    }

    struct RefreshStatus: Equatable {
        let message: String
        let isFailure: Bool
    }
    @Published var isAnalyzingMeal = false
    @Published var agentInsightTitle = L("store.insight.waitingTitle")
    @Published var agentInsightBody = L("store.insight.waitingBody")
    @Published var agentInsightEvidence = [L("store.insight.notAuthorizedEvidence")]
    @Published var agentInsightFindings: [InsightFinding] = []
    @Published var agentInsightActions: [InsightAction] = []
    /// 规则卡建议的落点。有值时首页那张卡可点，点了直接落到能做这件事的
    /// 那一屏。模型生成的洞察没有落点——它不该替用户决定跳去哪。
    @Published private(set) var agentInsightDestination: AgentActionDestination?
    @Published var agentInsightIsLive = false
    /// 模型主动抛回来的追问和快捷回答，随 `applyAgentInsight(_:)` 一起更新，
    /// 和 findings/actions 是同一份 `insight` 拆出来的镜像字段。
    @Published var agentInsightFollowUpQuestion: String?
    @Published var agentInsightQuickReplies: [String] = []
    /// 自动每日分析的总开关。默认关闭：打开它意味着 App 会在你没有
    /// 主动提问的情况下把当天的健康汇总发给你配置的云端模型。
    @Published private(set) var autoDailyInsightEnabled = false
    /// 用自己的模型时，是否默认把可授权的健康数据全给它，不再逐次勾选。
    ///
    /// 只对**自己配的模型**有效：端点、模型、API Key 都是用户自己的，数据
    /// 直连他自己付费的服务商。走后端中转那条路不适用——那不是「他的模型」。
    @Published private(set) var blanketGrantEnabled = false
    @Published private(set) var isRefreshingAgentInsight = false
    /// 每日简报的开关。它比自动分析多一层代价——会发系统通知，
    /// 而且为了写「今天天气如何」会把粗坐标发给天气服务。
    @Published private(set) var dailyBriefingEnabled = false
    @Published private(set) var latestWeather: WeatherSnapshot?
    @Published var agentInsightErrorMessage: String?
    @Published private(set) var wellnessProfile: WellnessProfile?
    @Published private(set) var stressRemindersEnabled: Bool
    @Published private(set) var hydrationRemindersEnabled: Bool
    @Published private(set) var sedentaryRemindersEnabled: Bool
    @Published private(set) var eveningRoutineRemindersEnabled: Bool
    @Published private(set) var healthNudgeRemindersEnabled: Bool
    /// 计划入睡时刻（当日分钟数）。只是选择器的可见值，开关打开前不构成
    /// 任何排程依据。
    @Published private(set) var preferredBedtimeMinutes: Int
    @Published private(set) var reminderUpdating: WellnessReminderKind?
    @Published var reminderMessage: String?
    @Published var reminderPermissionDenied = false
    /// 从通知点进来时要打开的那一屏。首页消费掉之后自己置回 nil。
    @Published var pendingReminderDestination: WellnessReminderDestination?
    @Published var isConnectingHealth = false
    @Published var isConnectingCalendar = false
    @Published var dataSyncProgress = 0.0
    @Published var isSendingCoachMessage = false
    @Published var aiErrorMessage: String?
    @Published private(set) var coachLaunchContext: CoachLaunchContext?
    @Published private(set) var streamingCoachMessage: AIConversationMessage?
    @Published var pendingAgentAction: PendingAgentAction?
    @Published var pendingAIHealthDataRequest: PendingAIHealthDataRequest?
    @Published var lastAgentActionReceipt: AgentActionReceipt?
    @Published var aiProviderConfiguration: AIProviderConfiguration = .local
    @Published var exportURL: URL?
    @Published var privacyMessage: String?
    @Published private(set) var iCloudSyncEnabled = false
    @Published private(set) var iCloudSyncConnection: ConnectionState = .notRequested
    @Published private(set) var iCloudLastSyncedAt: Date?
    @Published var iCloudSyncMessage: String?
    @Published private(set) var iCloudHasCloudCopy = false
    @Published private(set) var isMockAccount: Bool
    /// 是否显示「这是模拟数据」的归属标记。
    ///
    /// 与 `isMockAccount` 分开，是因为后者还控制行为（状态文件隔离、禁用写入）。
    /// 拍截图时要保留那些行为、只去掉视觉脚手架，所以判断点必须分成两个：
    /// 界面上声明数据来源的地方用这个，决定怎么存怎么算的地方用 `isMockAccount`。
    @Published private(set) var showsMockAttribution: Bool
    @Published private(set) var isBaselineLearningPreview: Bool
    @Published private(set) var videoDemoPlaybackStep: VideoDemoPlaybackStep?
    @Published private(set) var appleTrainingLoads: [TrainingLoadSample] = []

    var iCloudSyncAvailable: Bool {
        ReleaseFeaturePolicy.iCloudSyncEnabled &&
            ICloudSyncService.isSupportedInCurrentEnvironment
    }

    private(set) var isVideoDemoPlaybackEnabled: Bool

    private let liveCoordinator: LiveDataCoordinator
    private let googleHealthService: GoogleHealthService?
    /// 语言切换监听。Store 与 App 同生命周期，不做反注册。
    private var languageObserver: (any NSObjectProtocol)?
    private let localMealAnalyzer: any OnDeviceMealAnalyzing
    /// 只用来发餐食照片。刻意不是 `liveCoordinator` 的那个 backend——
    /// 那条路一配上就会自动上传健康摘要，见 `mealVisionConfiguration`。
    private let mealVisionClient: AsterAPIClient?
    // 删除全部数据时会换一把新密钥，所以不是 let。
    private var stateStore: AsterStateFileStore
    private let rawEnvelopeStore = AppEnvironment.rawEnvelopeStore

    /// 惰性创建：打开个人页不会触发蓝牙权限；只有进入 LuckRing 页面并点击
    /// 扫描后，服务才创建 CBCentralManager。解码后的事实直接合进已有的
    /// AsterState 加密文件，不经过厂商云或第三方分析 SDK。
    lazy var cenewBandService: CenewBandService = {
        let service = CenewBandService()
        service.profileProvider = { [weak self] in
            self?.currentCenewBandProfile ?? .anonymous
        }
        service.onEvents = { [weak self] events, receivedAt in
            guard let self else { return }
            self.state.apply(cenewBand: events, syncedAt: receivedAt)
            self.persistState()
        }
        service.onStatusChange = { [weak self] status in
            guard let self else { return }
            switch status {
            case .idle:
                self.cenewBandConnection = self.state.cenewBand == .empty
                    ? .notRequested : .configured
            case .bluetoothUnavailable, .failed:
                self.cenewBandConnection = .unavailable
            case .scanning, .connecting:
                self.cenewBandConnection = .connecting
            case .connected, .syncing:
                self.cenewBandConnection = .connected
            }
        }
        service.onForget = { [weak self] in
            guard let self else { return }
            self.state.clearCenewBandData()
            self.cenewBandConnection = .notRequested
            self.persistState()
        }
        return service
    }()

    /// 原始数据副本占的空间。设置页照实显示，用户可以单独清掉它——
    /// 留副本是为了将来重算，不是让用户在不知情的情况下替我们存着。
    var rawEnvelopeByteCount: Int { rawEnvelopeStore.totalByteCount() }

    func deleteRawEnvelopes() {
        do {
            try rawEnvelopeStore.deleteAll()
            privacyMessage = L("store.rawEnvelope.deleted")
        } catch {
            privacyMessage = L("store.rawEnvelope.deleteFailed")
        }
        objectWillChange.send()
    }

    private let configuredBackendHost: String?
    private let reminderService = WellnessReminderNotificationService()
    private let weatherService = WeatherService()
    private let locationProvider = CoarseLocationProvider()
    private let healthKitService = HealthKitService.shared
    private let calendarService = EventKitService.shared
    private let aiService = AIProviderService()
    private let iCloudSyncService = ICloudSyncService.shared
    private let googleHealthRefreshPolicy = GoogleHealthRefreshPolicy()
    private var consumedAIHealthGrantIDs: Set<UUID> = []
    private var hasPerformedInitialRefresh = false
    private var googleHealthLastSuccessfulRefreshAt: Date?
    private var googleHealthLastAttemptAt: Date?
    private var isRefreshingGoogleHealth = false
    private var stateModifiedAt = Date.distantPast
    private var cloudSyncTask: Task<Void, Never>?
    private var isStressMonitoringConfigured = false
    private var reminderRouter: WellnessReminderNotificationRouter?
    private let syncDeviceID: String

    private enum ReminderDefaultsKey {
        static let profile = "pulse.wellness-profile"
        static let stress = "pulse.reminder.stress.enabled"
        static let stressLastNotifiedAt = "pulse.reminder.stress.last-notified-at"
        static let stressDeliveredAt = "pulse.reminder.stress.delivered-at"
        static let stressBreachedAt = "pulse.reminder.stress.breached-at"
        static let hydration = "pulse.reminder.hydration.enabled"
        static let sedentary = "pulse.reminder.sedentary.enabled"
        static let eveningRoutine = "pulse.reminder.evening-routine.enabled"
        static let healthNudge = "pulse.reminder.health-nudge.enabled"
        static let preferredBedtimeMinutes = "pulse.reminder.evening-routine.bedtime-minutes"
        static let dailyBriefing = "pulse.reminder.daily-briefing.enabled"
        static let dailyBriefingDeliveredAt =
            "pulse.reminder.daily-briefing.delivered-at"
        /// 今天已经推过哪几类节点。存的是当天日期 + 一串 rawValue：
        /// 只存计数的话，跨过零点后分不清「昨天推过步数」和「今天推过」。
        static let milestonesDeliveredDay = "pulse.reminder.milestone.delivered-day"
        static let milestonesDelivered = "pulse.reminder.milestone.delivered"
        static let dismissedHomeCards = "pulse.home.dismissed-cards"
        static let dismissedHomeCardsDay = "pulse.home.dismissed-cards.day"
    }

    /// 首页上可以叉掉的状态卡。这些卡讲的是「今天怎么样」，所以叉掉只对
    /// 今天有效——明天有新的一天数据，它们理应重新出现，不然用户等于
    /// 永久关掉了一个指标而不自知。
    ///
    /// 恢复分不在其列：它是首屏主角，而且和「今日核心指标」同在一张卡里，
    /// 叉掉它会顺手带走四个原始读数。
    enum DismissibleHomeCard: String, CaseIterable {
        case exerciseReadiness = "exercise-readiness"
        case stressLoad = "stress-load"
        case moodCheckIn = "mood-check-in"
        case moodLoadOverlap = "mood-load-overlap"
        case bodyAge = "body-age"
        case functionalAge = "functional-age"

        /// 两张年龄卡是例外：它们是以月为单位变化的慢指标，明天又冒出来
        /// 只会变成每天叉一次。它们叉掉就一直收着——「我的」里有常驻入口，
        /// 关掉也找得回来，上面那条「永久关掉而不自知」的顾虑不成立。
        var resetsDaily: Bool {
            switch self {
            case .bodyAge, .functionalAge: false
            case .exerciseReadiness, .stressLoad, .moodCheckIn, .moodLoadOverlap: true
            }
        }
    }

    private enum AIDefaultsKey {
        static let provider = "pulse.ai.provider"
        static let endpoint = "pulse.ai.endpoint"
        static let model = "pulse.ai.model"
        static let legacyConsent = "pulse.ai.cloud-consent"
        static let autoDailyInsight = "pulse.ai.auto-daily-insight"
        /// 「自己的模型就默认全给」的开关。
        static let blanketGrant = "pulse.ai.blanket-grant.enabled"
        /// 打开开关时那套配置的指纹。换了服务商、端点或模型就作废——
        /// 授权是给某一个收件人的，不是给「云端」这个抽象概念的。
        static let blanketGrantFingerprint = "pulse.ai.blanket-grant.fingerprint"
    }

    private enum ICloudDefaultsKey {
        static let enabled = "pulse.icloud-sync.enabled"
        static let lastSyncedAt = "pulse.icloud-sync.last-synced-at"
        static let hasCloudCopy = "pulse.icloud-sync.has-cloud-copy"
        static let deviceID = "pulse.icloud-sync.device-id"
    }

    private enum GoogleHealthDefaultsKey {
        static let lastSuccessfulRefreshAt =
            "pulse.google-health.last-successful-refresh-at"
        static let lastAttemptAt = "pulse.google-health.last-attempt-at"
    }

    /// 呼吸练习累计分钟。BreathingSessionView 用 @AppStorage 直接读写同一个
    /// key；删除数据时这里要按同一个字符串清掉。
    private enum BreathingDefaultsKey {
        static let minutes = "pulse.breathing.minutes"
    }

    private enum AppleHealthDefaultsKey {
        /// iOS 不让 App 撤销「健康」的读取授权，所以「已断开」这件事只能由
        /// 我们自己记住——不落盘的话，下次启动一读到样本就又自动连上了，
        /// 用户按过的那个断开按钮等于没按。
        static let disconnected = "pulse.apple-health.disconnected"
    }

    init(
        liveCoordinator: LiveDataCoordinator? = nil,
        localMealAnalyzer: (any OnDeviceMealAnalyzing)? = nil,
        stateStore: AsterStateFileStore = AppEnvironment.stateStore,
        configuredBackendHost: String? = AppEnvironment.backendHost
    ) {
        self.liveCoordinator = liveCoordinator ?? AppEnvironment.makeLiveCoordinator()
        googleHealthService = AppEnvironment.makeGoogleHealthService()
        self.localMealAnalyzer = localMealAnalyzer ?? VisionMealAnalyzer()
        mealVisionClient = AppEnvironment.mealVisionConfiguration
            .map(AsterAPIClient.init(configuration:))
        self.configuredBackendHost = configuredBackendHost
        let arguments = ProcessInfo.processInfo.arguments
        #if DEBUG
        let videoDemoConfiguration = VideoDemoLaunchConfiguration(
            arguments: arguments
        )
        #else
        let videoDemoConfiguration = VideoDemoLaunchConfiguration(arguments: [])
        #endif
        isVideoDemoPlaybackEnabled = videoDemoConfiguration.isEnabled
        isBaselineLearningPreview = videoDemoConfiguration.usesBaselineLearningPreview
        let launchesMockAccount = videoDemoConfiguration.usesMockAccount
        isMockAccount = launchesMockAccount
        showsMockAttribution =
            launchesMockAccount && !videoDemoConfiguration.hidesMockAttribution
        wellnessProfile = UserDefaults.standard.string(
            forKey: ReminderDefaultsKey.profile
        ).flatMap(WellnessProfile.init(rawValue:)) ?? (launchesMockAccount ? .office : nil)
        stressRemindersEnabled = UserDefaults.standard.bool(
            forKey: ReminderDefaultsKey.stress
        )
        syncDeviceID = Self.loadSyncDeviceID()
        // Mock sessions persist to their own file; saving a mock state into
        // the production file would surface fake data as real on next launch.
        let selectedStateStore = launchesMockAccount
            ? stateStore.variant(fileName: "state-mock.json")
            : stateStore
        self.stateStore = selectedStateStore
        stateModifiedAt = (
            try? selectedStateStore.fileURL.resourceValues(
                forKeys: [.contentModificationDateKey]
            ).contentModificationDate
        ) ?? .distantPast
        let cloudSyncEnabled =
            !launchesMockAccount &&
            ReleaseFeaturePolicy.iCloudSyncEnabled &&
            ICloudSyncService.isSupportedInCurrentEnvironment &&
            UserDefaults.standard.bool(forKey: ICloudDefaultsKey.enabled)
        iCloudSyncEnabled = cloudSyncEnabled
        iCloudLastSyncedAt = UserDefaults.standard.object(
            forKey: ICloudDefaultsKey.lastSyncedAt
        ) as? Date
        iCloudHasCloudCopy = UserDefaults.standard.bool(
            forKey: ICloudDefaultsKey.hasCloudCopy
        )
        googleHealthLastSuccessfulRefreshAt = UserDefaults.standard.object(
            forKey: GoogleHealthDefaultsKey.lastSuccessfulRefreshAt
        ) as? Date
        googleHealthLastAttemptAt = UserDefaults.standard.object(
            forKey: GoogleHealthDefaultsKey.lastAttemptAt
        ) as? Date
        iCloudSyncConnection = cloudSyncEnabled ? .configured : .notRequested
        appleHealthDisconnected =
            !launchesMockAccount &&
            UserDefaults.standard.bool(forKey: AppleHealthDefaultsKey.disconnected)
        hydrationRemindersEnabled = UserDefaults.standard.bool(
            forKey: ReminderDefaultsKey.hydration
        )
        eveningRoutineRemindersEnabled = UserDefaults.standard.bool(
            forKey: ReminderDefaultsKey.eveningRoutine
        )
        healthNudgeRemindersEnabled = UserDefaults.standard.bool(
            forKey: ReminderDefaultsKey.healthNudge
        )
        let storedBedtime = UserDefaults.standard.object(
            forKey: ReminderDefaultsKey.preferredBedtimeMinutes
        ) as? Int
        preferredBedtimeMinutes = storedBedtime ?? 23 * 60
        sedentaryRemindersEnabled = UserDefaults.standard.bool(
            forKey: ReminderDefaultsKey.sedentary
        )
        let loadedState = selectedStateStore.load()
        #if DEBUG
        if launchesMockAccount {
            // 截图模式下用真实用户会看到的来源名。默认那个带「QA 模拟」前缀的
            // 名字会出现在时间线、睡眠和生理指标页上，挂到商店页就不合适了。
            var mockState = AsterState.mockAccount(
                sourceName: videoDemoConfiguration.hidesMockAttribution
                    ? "Fitbit"
                    : L("demo.source.qaFitbit")
            )
            if videoDemoConfiguration.usesBaselineLearningPreview {
                mockState.healthHistory = Array(mockState.healthHistory.suffix(2))
                mockState.recovery = RecoverySnapshot(
                    score: 47,
                    status: "需要关注",
                    deltaFromYesterday: -5
                )
            }
            // 压力提醒之后的追问只在提醒送达的三小时内出现，等真的触发一次
            // 才截图是不现实的。留一个开关把那一刻摆出来。
            if arguments.contains("--mock-mood-follow-up") {
                mockState.recordDeliveredReminder(
                    DeliveredReminder(
                        requestIdentifier: "qa-mock-stress",
                        kind: .stress,
                        title: L("store.reminder.stress.title"),
                        body: L("store.reminder.stress.mockBody"),
                        deliveredAt: Date().addingTimeInterval(-40 * 60)
                    )
                )
            }
            // 模拟账户不落盘也不记迁移标记，只让这次会话里的数字自洽。
            mockState.recomputeRecoveryScores()
            state = mockState
        } else {
            var restored = (loadedState ?? AsterState.production)
                .sanitizedForProduction()
            Self.migrateRecoveryScoresIfNeeded(&restored, store: selectedStateStore)
            state = restored
        }
        #else
        var restored = (loadedState ?? AsterState.production)
            .sanitizedForProduction()
        Self.migrateRecoveryScoresIfNeeded(&restored, store: selectedStateStore)
        state = restored
        #endif
        try? stateStore.migrateLegacyFileIfNeeded()
        let loadedAIConfiguration = Self.loadAIConfiguration()
        aiProviderConfiguration = loadedAIConfiguration
        autoDailyInsightEnabled = UserDefaults.standard.bool(
            forKey: AIDefaultsKey.autoDailyInsight
        )
        blanketGrantEnabled = Self.loadBlanketGrant(for: loadedAIConfiguration)
        dailyBriefingEnabled = UserDefaults.standard.bool(
            forKey: ReminderDefaultsKey.dailyBriefing
        )
        UserDefaults.standard.removeObject(forKey: AIDefaultsKey.legacyConsent)
        if arguments.contains("--open-integrations") {
            selectedTab = .profile
        } else if arguments.contains("--open-timeline") {
            selectedTab = .timeline
        } else if arguments.contains("--open-sports") {
            selectedTab = .workout
        } else if arguments.contains("--open-insights") {
            selectedTab = .home
        } else if arguments.contains("--open-coach") {
            selectedTab = .coach
        } else {
            selectedTab = .home
        }
        // 没填后端地址是「没打算用」，不是「连不上」。过去这里直接落 .unavailable，
        // 于是从没碰过这项设置的人一进「数据与权限」就看到一行红色「连接失败」。
        backendConnection = configuredBackendHost == nil ? .notRequested : .configured
        syncCalendarConnectionFromSystem()
        if isMockAccount {
            googleHealthConnection = .connected
            healthConnection = .connected
            calendarConnection = .connected
            agentInsightTitle = L("store.insight.mock.title")
            agentInsightBody = L("store.insight.mock.body")
            agentInsightEvidence = [
                L("store.insight.evidence.sleep"),
                L("store.insight.evidence.steps"),
                L("store.insight.evidence.recovery"),
            ]
            agentInsightFindings = [
                InsightFinding(
                    title: L("store.insight.mock.finding.sleepTitle"),
                    detail: L("store.insight.mock.finding.sleepDetail")
                ),
                InsightFinding(
                    title: L("store.insight.mock.finding.activityTitle"),
                    detail: L("store.insight.mock.finding.activityDetail")
                ),
            ]
            agentInsightActions = [
                InsightAction(
                    title: L("store.insight.mock.action.walkTitle"),
                    detail: L("store.insight.mock.action.walkDetail")
                ),
                InsightAction(
                    title: L("store.insight.mock.action.sleepTitle"),
                    detail: L("store.insight.mock.action.sleepDetail")
                ),
            ]
            #if DEBUG
            if arguments.contains("--mock-agent-receipt") {
                lastAgentActionReceipt = try? state.apply(
                    .recordBodyMeasurement(
                        weightKilograms: 68.3,
                        heightCentimeters: 169
                    )
                )
            } else if arguments.contains("--mock-pending-agent-action") {
                pendingAgentAction = .recordBodyMeasurement(
                    weightKilograms: 68.3,
                    heightCentimeters: 169
                )
            }
            #endif
        } else if let googleHealthService {
            let sessionState = googleHealthService.storedSessionState
            googleHealthConnection = sessionState.isUsable ||
                (sessionState == .unreadable && !state.googleHealthMetrics.isEmpty)
                ? .connected : .notRequested
            // 没有会话却还留着这条来源的数据，只能是撤销授权时没清干净
            // （旧版本的断开就漏了这一步）。启动时补上，否则那份用户已经
            // 收回许可的数据会一直显示下去。
            //
            // 但只在**确认没有**时才删。锁屏时 keychain 读不出 token，
            // 后台刷新恰好跑在锁屏时——过去那版把「读不到」也当成「已撤销」，
            // 于是用户什么都没做，整段 Google/Fitbit 历史（含 HRV）就被
            // 清掉了，而且删了回不来。结论不明就什么都不做，下次解锁再判。
            if sessionState.allowsDiscardingSyncedData,
               !state.googleHealthMetrics.isEmpty {
                state.clearGoogleHealthData()
            }
        } else {
            googleHealthConnection = .unavailable
        }
        if state.hasAppleHealthData, !appleHealthDisconnected {
            healthConnection = .connected
        }
        if state.cenewBand != .empty {
            cenewBandConnection = .configured
        }
        // 上次的 AI 分析存在本机，重启后先把它显示出来，而不是先闪一屏
        // 「等待真实数据」再等网络回来。
        if let snapshot = state.agentInsight {
            applyAgentInsight(
                snapshot.insight,
                destination: snapshot.destination
                    ?? miniPiCandidates(at: snapshot.generatedAt)
                        .sorted { $0.confidence > $1.confidence }
                        .first?
                        .destination
            )
        }
        if !isMockAccount, let loadedState, loadedState != state {
            try? stateStore.save(state)
            stateModifiedAt = Date()
        }
        if iCloudSyncEnabled {
            Task { [weak self] in
                await self?.syncICloudNow(showMessage: false)
            }
        }
        // 状态里的指标值和恢复状态短语是构造时语言拼好的字符串，随状态落盘；
        // 切语言后它们不会自己变（谷歌返回空头条数值的刷新也不会重建它们）。
        // 语言一变就用当天的历史记录把这些文案按新语言原样重建一遍。
        languageObserver = NotificationCenter.default.addObserver(
            forName: LocalizationStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.relocalizeStateDisplayStrings()
            }
        }
    }

    var backendDescription: String {
        if let configuredBackendHost {
            L("store.backend.configured", configuredBackendHost)
        } else {
            L("store.backend.notConfigured")
        }
    }

    var cenewBandDescription: String {
        let snapshot = state.cenewBand
        if let battery = snapshot.batteryPercent {
            return L("store.cenew.connectedSummary", "\(battery)")
        }
        if snapshot.lastSyncedAt != nil {
            return L("store.cenew.savedData")
        }
        return L("store.cenew.detail")
    }

    var latestCenewWakeEvidence: CenewWakeEvidence? {
        CenewWakeEvidenceResolver.latest(
            sessions: state.cenewBand.sleepSessions,
            activity: state.cenewBand.activityBuckets,
            now: Date()
        )
    }

    private var currentCenewBandProfile: CenewBandProfile {
        let measurement = state.bodyMeasurements.last
        let sex: CenewBandSex = state.biologicalSex == .male ? .male : .other
        return CenewBandProfile(
            sex: sex,
            age: state.chronologicalAge() ?? CenewBandProfile.anonymous.age,
            heightCentimeters: Int(
                (measurement?.heightCentimeters
                    ?? Double(CenewBandProfile.anonymous.heightCentimeters)).rounded()
            ),
            weightKilograms: Int(
                (measurement?.weightKilograms
                    ?? Double(CenewBandProfile.anonymous.weightKilograms)).rounded()
            )
        )
    }

    var integrationMessageSymbol: String {
        if
            googleHealthConnection == .connected ||
            healthConnection == .connected ||
            calendarConnection == .connected
        {
            "checkmark.shield"
        } else {
            "exclamationmark.shield"
        }
    }

    var hasConnectedSystemData: Bool {
        healthConnection == .connected || calendarConnection == .connected
    }

    /// The app never asks for a name, so production must not greet the user by
    /// one. Only the QA persona carries a name.
    var greetingLine: String {
        let greeting = ChineseDayHeader.make().greeting
        return isMockAccount ? L("store.greeting.mockNamed", greeting) : greeting
    }

    var googleHealthDescription: String {
        if isMockAccount {
            L(
                "store.coverage.mockFilled",
                "\(state.googleHealthCoverage.modelMapped)",
                "\(state.googleHealthCoverage.catalogTotal)"
            )
        } else if googleHealthService == nil {
            L("store.coverage.noOAuthClientID")
        } else if state.googleHealthCoverage.modelMapped > 0 {
            // Name the device and sync time: "已连接" alone leaves the user
            // unable to tell what they are actually looking at.
            [
                state.googleHealthDeviceNames.isEmpty
                    ? nil
                    : state.googleHealthDeviceNames.joined(separator: "、"),
                state.googleHealthSyncedAt.map {
                    L("store.coverage.syncedAt", $0.pulseFormatted(date: .omitted, time: .shortened))
                },
                L("store.coverage.realDataCount", "\(state.googleHealthCoverage.availableTypes)"),
            ]
            .compactMap { $0 }
            .joined(separator: " · ")
        } else {
            L("store.coverage.fitbitCapabilities")
        }
    }

    /// 首页卡和「我的」入口读同一句：两处各写一遍的话，缺项数迟早对不上。
    var bodyAgeSummary: String {
        if state.birthDate == nil {
            return L("home.bodyAge.needBirthDate")
        }
        guard let age = state.phenoAge() else {
            return L("home.bodyAge.missingBiomarkers", state.phenoAgeInputs.missingBiomarkers.count)
        }
        return L("home.bodyAge.phenoAge", Int(age.rounded()))
    }

    var functionalAgeSummary: String {
        let missingTests = state.functionalAgeInputs.missingTests.count
        if missingTests > 0 {
            return L("home.functionalAge.missingTests", missingTests)
        }
        guard let age = state.functionalAge() else {
            return L("home.functionalAge.testsReady")
        }
        return L("home.functionalAge.value", Int(age.rounded()))
    }

    var appleHealthSourceMonitorMessage: String? {
        guard
            !isMockAccount,
            healthConnection == .connected,
            let origins = appleHealthOrigins
        else {
            return nil
        }
        guard origins.includesGoogleHealthSync else {
            return L("store.apple.noFitbitWrites")
        }
        let sources = origins.fitbitSourceNames.joined(separator: "、")
        let metrics = origins.fitbitMetricNames.joined(separator: "、")
        let latest = origins.latestFitbitSampleAt?.formatted(
            date: .abbreviated,
            time: .shortened
        ) ?? L("store.apple.timeUnknown")
        return L("store.apple.sourcesDetected", sources, metrics, latest)
    }

    var todayTimeline: [TimelineEvent] {
        state.timeline.filter {
            Calendar.autoupdatingCurrent.isDateInToday($0.timestamp)
        }
    }

    var todayNutrition: NutritionSummary {
        let records = state.mealRecords.filter {
            Calendar.autoupdatingCurrent.isDateInToday($0.timestamp)
        }
        return NutritionSummary.make(records: records, calorieGoal: 2_000)
    }

    func refreshProductionDataOnLaunch() async {
        guard !hasPerformedInitialRefresh else {
            return
        }
        hasPerformedInitialRefresh = true
        await refreshProductionData(forceGoogleHealth: false)
    }

    /// Pull-to-refresh. The user asked explicitly, so the Google fetch skips
    /// the hourly success throttle (concurrent-run guards still apply).
    func refreshFromUserGesture() async {
        await refreshProductionData(forceGoogleHealth: true)
    }

    /// 用当天的历史记录把状态里的展示文案（指标值、恢复状态短语）按当前
    /// 语言原样重建。`mergeHealthHistory` 按天幂等，重放不会改动数据本身。
    private func relocalizeStateDisplayStrings() {
        // 模拟账户是一次性造出来的整套状态，不走这条重建路。
        guard !isMockAccount else { return }
        guard let today = state.healthHistory.last else { return }
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: today.sleepMinutes,
                hrvMilliseconds: today.hrvMilliseconds,
                hrvMethod: today.hrvMethod,
                restingHeartRate: today.restingHeartRate,
                steps: today.steps,
                activeEnergyKilocalories: today.activeEnergyKilocalories,
                respiratoryRate: today.respiratoryRate,
                vo2Max: today.vo2Max
            ),
            at: today.date,
            source: today.sources.first ?? ""
        )
        persistState()
    }

    private func refreshProductionData(forceGoogleHealth: Bool) async {
        guard !isRefreshingHealthData else { return }
        isRefreshingHealthData = true
        defer { isRefreshingHealthData = false }

        guard !isMockAccount else {
            refreshStatus = RefreshStatus(
                message: L("home.refresh.mockAccount"),
                isFailure: false
            )
            return
        }
        calendarTimelineEvents = await calendarService.timelineEventsIfAuthorized()
        syncCalendarConnectionFromSystem()
        var didUpdate = false
        var readFailed = false

        // 断开之后这一整段都不再跑。系统授权仍握在 iOS 手上，所以每次刷新
        // 都仍然「读得到」——不在这里拦住，断开就只是界面上的一句话。
        if !appleHealthDisconnected {
            do {
                async let summary = healthKitService.fetchTodaySummary()
                async let details = healthKitService.fetchDetails()
                async let history = healthKitService.fetchDailyHistory()
                async let trainingLoads = healthKitService.fetchRecentTrainingLoads()
                async let origins = healthKitService.fetchDataOrigins()
                let (resolvedSummary, resolvedDetails, resolvedHistory) =
                    try await (summary, details, history)
                let resolvedTrainingLoads = (try? await trainingLoads) ?? []
                appleHealthOrigins = await origins
                var refreshed = state
                // Apple Health's birth date seeds body age; a manually entered
                // one already in state wins so we never overwrite user input.
                if refreshed.birthDate == nil,
                   let birthDate = await healthKitService.fetchBirthDate() {
                    refreshed.birthDate = birthDate
                }
                refreshed.apply(health: resolvedSummary)
                refreshed.mergeHealthHistory(resolvedHistory)
                refreshed.merge(healthDetails: resolvedDetails)
                refreshed.refreshBiologicalAge()
                if resolvedSummary.hasData || !resolvedHistory.isEmpty ||
                    !resolvedTrainingLoads.isEmpty
                {
                    state = refreshed
                    appleTrainingLoads = resolvedTrainingLoads
                    healthConnection = .connected
                    didUpdate = true
                }
            } catch {
                // 读不到就是读不到——过去这里什么都不说，用户手上是一份
                // 旧数据却以为是刚读的。
                readFailed = true
                if !state.hasRealHealthData {
                    healthConnection = .notRequested
                }
            }
        }

        googleHealthRefreshFailure = nil
        didUpdate = await refreshGoogleHealthIfDue(
            showFailureMessage: true,
            force: forceGoogleHealth
        ) || didUpdate
        // 只有 Google 侧真正出错（而不是网络够不着）才算这次刷新失败。
        // 大陆网络下 Google 永远连不上，把它算进失败会让首页每次刷新都
        // 报警，而屏幕上的 Apple 数据其实是刚读到的。
        readFailed = readFailed || googleHealthRefreshFailure == .other
        // 任何一条通道拿到了新数据，这次刷新就不算失败。
        //
        // 两个数据源都支持，而且**任意一个单独连也要能完整使用**——用户很可能
        // 只选一个。只连 Google/Fitbit 的人从没授权过 Apple 健康，那条路每次
        // 必然读不到；反过来只连 Apple 的人，Google 那条会被 guard 直接跳过。
        // 无论哪种，只要有通道拿到了新数据，「读取失败，显示的是上次数据」
        // 就是假的——屏幕上就是新数据。和上面那条「根本没有上次」同理。
        if didUpdate {
            readFailed = false
        // 只选 Google/Fitbit 时，Apple 健康未授权是正常配置，不是失败。
        // Google 本轮可能因为刷新间隔而跳过；这时屏幕上的 Google 数据仍然
        // 有效，不能让那条未选择的 Apple 通道冒充成整次读取失败。
        } else if googleHealthConnection == .connected,
                  healthConnection != .connected
        {
            readFailed = googleHealthRefreshFailure == .other
        }

        if didUpdate {
            persistState()
            await evaluateStressReminderIfNeeded()
        }
        // 新读数进来才值得重新分析——策略里还会再挡一次「数据没变」。
        await refreshAgentInsightIfDue()
        // 跨过自己基线的那一刻才推一条，和上面这次分析共用同一份输入。
        if didUpdate {
            await evaluateMilestoneInsightIfNeeded()
        }
        // 分析没跑（数据没变、或者是本地模式）时，简报也该照发一条
        // 本机版本，否则「每日简报」在这些日子里会静悄悄地缺席。
        await deliverDailyBriefingIfDue()

        // 还没连过健康数据的人（刚装完、没授权）每次启动都会读失败，但
        // 「显示的是上次数据」对他们是假的——根本没有上次。这不是故障，
        // 是还没开始，首页的连接引导已经在说这件事了，不该再压一条红字。
        guard state.hasRealHealthData || !readFailed else {
            refreshStatus = nil
            return
        }
        let time = Date().formatted(date: .omitted, time: .shortened)
        let message: String
        if readFailed {
            message = L("home.refresh.failed", time)
        } else if googleHealthRefreshFailure == .unreachable {
            // Apple 那份是刚读到的，只是 Google 够不着。首页给个信号就够，
            // 完整的原因和出路放在设置页的 Google 那一行里。
            message = L("home.refresh.googleUnreachable", time)
        } else {
            message = L(didUpdate ? "home.refresh.updated" : "home.refresh.unchanged", time)
        }
        refreshStatus = RefreshStatus(message: message, isFailure: readFailed)
    }

    func adjustMealItem(id: UUID, delta: Double) {
        guard let item = state.currentMeal.items.first(where: { $0.id == id }) else {
            return
        }

        do {
            try state.currentMeal.updateQuantity(
                for: id,
                to: max(0.5, item.quantity + delta)
            )
            persistState()
        } catch {
            assertionFailure("Unable to update meal quantity: \(error)")
        }
    }

    func updateMealItem(
        id: UUID,
        name: String,
        quantity: Double,
        caloriesPerUnit: Int
    ) -> Bool {
        do {
            try state.currentMeal.updateItem(
                id,
                name: name,
                quantity: quantity,
                caloriesPerUnit: caloriesPerUnit
            )
            persistState()
            return true
        } catch {
            mealAnalysisMessage = L("store.meal.invalidInput")
            return false
        }
    }

    // MARK: - Mini-Pi 事件埋点

    /// 回到前台记一次「打开 App」。同一天多次打开由规则层按自然日去重，
    /// 这里不用防抖。模拟账户不产事件——演示数据不该长出真洞察。
    func recordAgentSessionStart() {
        recordAgentEvent(.appSessionStarted)
    }

    private func recordAgentEvent(
        _ kind: DomainEventKind,
        facts: [String: String] = [:]
    ) {
        guard !isMockAccount else { return }
        var nextState = state
        nextState.recordAgentEvent(kind, facts: facts)
        try? saveState(nextState)
    }

    func dismissAgentCard(id: UUID) {
        var nextState = state
        guard nextState.dismissAgentCard(id: id) else { return }
        try? saveState(nextState)
    }

    /// Resolve a card action through the skill's declared Tool allowlist and
    /// persist the attempt before the view applies its harmless UI effect.
    func resolveAgentCardAction(
        _ card: DeliveredAgentCard,
        now: Date = Date()
    ) -> AgentActionToolEffect? {
        guard
            let call = card.actionToolCall,
            let registry = try? AgentSkillRegistry.builtIn()
        else {
            return nil
        }
        let outcome = AgentActionToolResolver.resolve(
            call,
            skillID: card.skillID,
            skillRegistry: registry,
            now: now
        )
        var nextState = state
        nextState.recordAgentToolAudit(outcome.auditEntry, now: now)
        try? saveState(nextState)
        return outcome.effect
    }

    func clearAgentInsightData() {
        var nextState = state
        nextState.clearAgentInsightData()
        try? saveState(nextState)
    }

    func openExistingMedicalReport() {
        shouldPresentMedicalDocumentPicker = true
        selectedTab = .coach
    }

    func openCoach(with context: CoachLaunchContext) {
        coachLaunchContext = context
        selectedTab = .coach
    }

    func clearCoachLaunchContext() {
        coachLaunchContext = nil
    }

    /// Coach 只消费一次；否则语言切换或视图重建会再次弹出相册。
    func consumeMedicalDocumentPickerRequest() -> Bool {
        guard shouldPresentMedicalDocumentPicker else { return false }
        shouldPresentMedicalDocumentPicker = false
        return true
    }

    /// `loggedAt` 是用户在记录页选的用餐时间，不是保存这一刻，也不是
    /// 照片的拍摄时间——中午拍的饭晚上才想起来记，时间轴上该落在中午。
    func saveCurrentMeal(at loggedAt: Date = Date()) -> Bool {
        var nextState = state
        nextState.confirmCurrentMeal()

        do {
            try nextState.saveCurrentMeal(at: loggedAt)
            if !isMockAccount {
                nextState.recordAgentEvent(.mealLogged)
            }
            try saveState(nextState)
            mealSavedMessage = L("store.meal.saved")
            isEditingMeal = false
            return true
        } catch {
            mealSavedMessage = L("store.meal.saveFailed")
            return false
        }
    }

    @discardableResult
    func recordManualNap(startedAt: Date, endedAt: Date) -> Bool {
        guard !isMockAccount else {
            integrationMessage = L("store.integration.mockNapNotSaved")
            return false
        }
        var nextState = state
        do {
            try nextState.recordManualNap(
                startedAt: startedAt,
                endedAt: endedAt
            )
            nextState.recordAgentEvent(.manualDataEntry)
            try saveState(nextState)
            integrationMessage = L("store.integration.napLogged")
            return true
        } catch AsterStateError.invalidNapInterval {
            integrationMessage = L("store.integration.napEndBeforeStart")
        } catch AsterStateError.napTooShort {
            integrationMessage = L("store.integration.napTooShort")
        } catch AsterStateError.napEndsInFuture {
            integrationMessage = L("store.integration.napEndsInFuture")
        } catch AsterStateError.napTooLong {
            integrationMessage = L("store.integration.napTooLong")
        } catch {
            integrationMessage = L("store.integration.napSaveFailed")
        }
        return false
    }

    @discardableResult
    func removeManualNap(id: String) -> Bool {
        guard !isMockAccount else {
            integrationMessage = L("store.integration.mockNapNotEdited")
            return false
        }
        var nextState = state
        guard nextState.removeManualNap(id: id) else {
            return false
        }
        do {
            try saveState(nextState)
            return true
        } catch {
            integrationMessage = L("store.integration.napDeleteFailed")
            return false
        }
    }

    @discardableResult
    func saveWorkout(_ workout: RecordedWorkout) -> Bool {
        guard !isMockAccount else {
            return false
        }
        var nextState = state
        nextState.addWorkout(workout)
        // 呼吸训练也走这个入口保存，但它不是"动起来了"——R-ACT-GAP-01
        // 靠 .breathingSessionCompleted 单独识别它，记成 .workoutCompleted
        // 会让呼吸练习在事件日志里和跑步、骑行混成一类。
        nextState.recordAgentEvent(
            workout.activity == .breathing ? .breathingSessionCompleted : .workoutCompleted
        )
        do {
            try saveState(nextState)
            return true
        } catch {
            integrationMessage = L("store.integration.workoutSaveFailed")
            return false
        }
    }

    func analyzeWorkout(
        _ workout: RecordedWorkout,
        cloudUploadApproved: Bool = false
    ) async throws -> String {
        if aiProviderConfiguration.kind != .local, !cloudUploadApproved {
            throw AIProviderServiceError.consentRequired
        }
        let encoder = JSONEncoder()
        let summaryJSON = String(
            decoding: try encoder.encode(workout.minimizedAISummary),
            as: UTF8.self
        )
        let apiKey = try SecureLocalData.keychain.readString(
            account: SecureLocalData.aiKeyAccount
        )
        let localResponse = localWorkoutAnalysis(workout)
        return try await aiService.sendWorkoutAnalysis(
            summaryJSON: summaryJSON,
            localResponse: localResponse,
            configuration: aiProviderConfiguration,
            apiKey: apiKey
        )
    }

    private func localWorkoutAnalysis(_ workout: RecordedWorkout) -> String {
        let distance = String(format: "%.2f", workout.distanceMeters / 1_000)
        let heartRate = workout.averageHeartRateBPM.map {
            L("store.workoutAnalysis.heartRate", "\($0)")
        } ?? L("store.workoutAnalysis.noHeartRate")
        let minutes = max(1, Int((workout.activeDuration / 60).rounded()))
        switch workout.activity {
        case .outdoorRun:
            return L("store.workoutAnalysis.run", distance, heartRate)
        case .outdoorRide:
            return L("store.workoutAnalysis.ride", distance, heartRate)
        case .walk:
            return L("store.workoutAnalysis.walk", distance, heartRate)
        case .breathing:
            return L("store.workoutAnalysis.breathing", "\(minutes)")
        }
    }

    func respondToInsight(_ feedback: InsightFeedback) {
        state.respondToInsight(feedback)
        if !isVideoDemoPlaybackEnabled {
            persistState()
        }
    }

    func isHomeCardDismissed(_ card: DismissibleHomeCard) -> Bool {
        dismissedHomeCards.contains(card.rawValue)
    }

    func dismissHomeCard(_ card: DismissibleHomeCard) {
        dismissedHomeCards.insert(card.rawValue)
        persistDismissedHomeCards()
    }

    func restoreHomeCard(_ card: DismissibleHomeCard) {
        dismissedHomeCards.remove(card.rawValue)
        persistDismissedHomeCards()
    }

    private func persistDismissedHomeCards() {
        let defaults = UserDefaults.standard
        defaults.set(Array(dismissedHomeCards), forKey: ReminderDefaultsKey.dismissedHomeCards)
        defaults.set(Self.dayKey(), forKey: ReminderDefaultsKey.dismissedHomeCardsDay)
    }

    /// 换一天就作废：存的那天不是今天，直接当成没叉过。
    /// `resetsDaily == false` 的卡不吃这一条，跨天照样保持收起。
    private static func loadDismissedHomeCards() -> Set<String> {
        let defaults = UserDefaults.standard
        let stored = Set(defaults.stringArray(forKey: ReminderDefaultsKey.dismissedHomeCards) ?? [])
        guard
            defaults.string(forKey: ReminderDefaultsKey.dismissedHomeCardsDay) == dayKey()
        else {
            return stored.filter { DismissibleHomeCard(rawValue: $0)?.resetsDaily == false }
        }
        return stored
    }

    private static func dayKey(
        _ date: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    /// 「加入今日计划」以前只是把一个枚举改成 `.accepted`，按钮文案却写着
    /// 「已加入今日计划」——加进哪儿了？哪儿都没有。现在它真的往今天的
    /// 时间线里写一条日程，然后把用户送到那一页去看，首页的卡随之消失。
    @discardableResult
    func acceptInsightIntoPlan() -> Bool {
        guard let action = agentInsightActions.first else {
            return false
        }
        respondToInsight(.accepted)
        let added = addManualEvent(
            timestamp: Date(),
            kind: .calendar,
            title: action.title,
            subtitle: action.detail?.isEmpty == false
                ? action.detail ?? L("store.plan.today")
                : L("store.plan.today")
        )
        if added {
            selectedTab = .timeline
        }
        return added
    }

    func selectWellnessProfile(_ profile: WellnessProfile) {
        wellnessProfile = profile
        UserDefaults.standard.set(profile.rawValue, forKey: ReminderDefaultsKey.profile)
    }

    /// Basics the user can fill in when no wearable or Apple Health supplies
    /// them. Body age needs a birth date, so entering one immediately
    /// re-runs the estimate against whatever readings already exist.
    func updateBirthDate(_ date: Date?) {
        state.birthDate = date
        state.refreshBiologicalAge()
        persistState()
    }

    func updateBiologicalSex(_ sex: BiologicalSex) {
        state.biologicalSex = sex
        persistState()
    }

    func updatePhenoAgeBiomarker(
        _ biomarker: PhenoAgeBiomarker,
        value: Double?
    ) {
        state.updatePhenoAgeBiomarker(biomarker, value: value)
        persistState()
    }

    func updateFunctionalTest(_ test: FunctionalTest, value: Double?, on date: Date = Date()) {
        state.updateFunctionalTest(test, value: value, on: date)
        persistState()
    }

    func removeFunctionalMeasurement(on date: Date) {
        state.removeFunctionalMeasurement(on: date)
        persistState()
    }

    func updateSitAndRiseProtocol(_ protocolChoice: SitAndRiseProtocol) {
        state.updateSitAndRiseProtocol(protocolChoice)
        persistState()
    }

    func updateFunctionalTestGoal(_ test: FunctionalTest, goal: FunctionalTestGoal) {
        state.updateFunctionalTestGoal(test, goal: goal)
        persistState()
    }

    func acknowledgePhenoAgeAlgorithm() {
        state.acknowledgePhenoAgeAlgorithm()
        persistState()
    }

    func saveLabReport(_ report: LabReport) throws {
        try state.saveLabReport(report)
        persistState()
    }

    func deleteLabReport(id: UUID) {
        state.deleteLabReport(id: id)
        persistState()
    }

    func applyPhenoAgePanel(reportID: UUID) throws {
        try state.applyPhenoAgePanel(reportID: reportID)
        persistState()
    }

    func setLabReportAISelection(id: UUID, enabled: Bool) {
        state.setLabReportAISelection(id: id, enabled: enabled)
        persistState()
    }

    @discardableResult
    func recordBodyMeasurement(
        weightKilograms: Double,
        heightCentimeters: Double?,
        bodyFatPercentage: Double? = nil,
        waistCentimeters: Double? = nil
    ) -> Bool {
        do {
            _ = try state.addBodyMeasurement(
                weightKilograms: weightKilograms,
                heightCentimeters: heightCentimeters,
                bodyFatPercentage: bodyFatPercentage,
                waistCentimeters: waistCentimeters
            )
            if !isMockAccount {
                state.recordAgentEvent(.manualDataEntry)
            }
            persistState()
            return true
        } catch AsterStateError.invalidBodyFat {
            integrationMessage = L("store.bodyMeasurement.invalidBodyFat")
            return false
        } catch AsterStateError.invalidWaist {
            integrationMessage = L("store.bodyMeasurement.invalidWaist")
            return false
        } catch {
            integrationMessage = L("store.bodyMeasurement.invalidRange")
            return false
        }
    }

    func runVideoDemoPlayback() async {
        guard isVideoDemoPlaybackEnabled else {
            return
        }

        var previousOffset: TimeInterval = 0
        for cue in VideoDemoPlaybackPlan.cues {
            let delay = cue.offsetSeconds - previousOffset
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else {
                return
            }
            videoDemoPlaybackStep = cue.step
            previousOffset = cue.offsetSeconds
        }
    }

    func setWellnessReminder(_ kind: WellnessReminderKind, enabled: Bool) async {
        // 节点没有自己的开关：它是自动分析的产物，跟着「AI 与隐私」里那个
        // 开关一起开关。这个函数只服务设置页那排定时提醒。
        guard kind != .milestone else { return }
        reminderUpdating = kind
        reminderMessage = nil
        reminderPermissionDenied = false

        do {
            // 睡前准备没有全体适用的钟点，槽位由用户自选的入睡时刻现算。
            let customSlots: [WellnessReminderSlot]? = kind == .eveningRoutine
                ? [WellnessReminderPlan.eveningRoutineSlot(
                    preferredBedtimeMinutes: preferredBedtimeMinutes
                )]
                : nil
            let isEnabled = try await reminderService.setEnabled(
                enabled,
                for: kind,
                customSlots: customSlots
            )
            updateReminderPreference(kind, enabled: isEnabled)

            if enabled, !isEnabled {
                reminderPermissionDenied = true
                reminderMessage = L("store.reminder.permissionDenied")
            } else if isEnabled {
                reminderMessage = switch kind {
                case .stress:
                    L("store.reminder.stressEnabled")
                case .hydration:
                    L("store.reminder.hydrationEnabled")
                case .sedentary:
                    L("store.reminder.sedentaryEnabled")
                case .eveningRoutine:
                    L("store.reminder.eveningRoutineEnabled")
                case .healthNudge:
                    L("store.reminder.healthNudgeEnabled")
                case .dailyBriefing, .milestone:
                    L("store.reminder.briefingEnabled")
                }
            } else {
                reminderMessage = switch kind {
                case .stress: L("store.reminder.stressDisabled")
                case .hydration: L("store.reminder.hydrationDisabled")
                case .sedentary: L("store.reminder.sedentaryDisabled")
                case .eveningRoutine: L("store.reminder.eveningRoutineDisabled")
                case .healthNudge: L("store.reminder.healthNudgeDisabled")
                case .dailyBriefing, .milestone: L("store.reminder.briefingDisabled")
                }
            }
            if kind == .stress {
                await configureAdaptiveStressMonitoringIfNeeded()
                if isEnabled {
                    await evaluateStressReminderIfNeeded()
                }
            }
        } catch {
            updateReminderPreference(kind, enabled: false)
            reminderMessage = L("store.reminder.updateFailed")
        }

        reminderUpdating = nil
    }

    /// 改计划入睡时刻。已开启时就地重排那一条通知（同一 slot id 规则下
    /// 重新注册即替换，不会累积重复）。
    func setPreferredBedtime(_ date: Date, calendar: Calendar = .autoupdatingCurrent) async {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        preferredBedtimeMinutes = (parts.hour ?? 23) * 60 + (parts.minute ?? 0)
        UserDefaults.standard.set(
            preferredBedtimeMinutes,
            forKey: ReminderDefaultsKey.preferredBedtimeMinutes
        )
        guard eveningRoutineRemindersEnabled else { return }
        _ = try? await reminderService.setEnabled(
            true,
            for: .eveningRoutine,
            customSlots: [WellnessReminderPlan.eveningRoutineSlot(
                preferredBedtimeMinutes: preferredBedtimeMinutes
            )]
        )
    }

    var moodDigest: MoodCheckInDigest {
        state.moodDigest()
    }

    struct MoodLoadOverlapCacheKey: Equatable {
        let checkInCount: Int
        let latestCheckInAt: Date?
        let historyCount: Int
        let latestHistoryAt: Date?
    }

    private var cachedMoodLoadOverlap: (key: MoodLoadOverlapCacheKey, value: MoodLoadOverlap)?

    /// 首页卡每次求值都会读这个属性，而估计本身要把 30 天各自重跑一遍
    /// 负荷判定——健康历史越长越贵。首页有持续动效，不缓存就等于每帧
    /// 都在主线程上算 30 遍，历史攒久了会拖成卡顿。
    ///
    /// 缓存签名只取会改变结果的几项：打卡与读数的条数、以及最新一条的
    /// 时间戳。任何一项变了就重算。
    var moodLoadOverlap: MoodLoadOverlap {
        let signature = MoodLoadOverlapCacheKey(
            checkInCount: state.moodCheckIns.count,
            latestCheckInAt: state.moodCheckIns.last?.recordedAt,
            historyCount: state.healthHistory.count,
            latestHistoryAt: state.healthHistory.last?.date
        )
        if let cachedMoodLoadOverlap, cachedMoodLoadOverlap.key == signature {
            return cachedMoodLoadOverlap.value
        }
        let value = state.moodLoadOverlap()
        cachedMoodLoadOverlap = (signature, value)
        return value
    }

    @discardableResult
    func addMoodCheckIn(
        valence: MoodValence,
        factors: [MoodFactor] = [],
        note: String? = nil,
        at timestamp: Date = Date()
    ) -> Bool {
        var nextState = state
        nextState.addMoodCheckIn(
            MoodCheckIn(
                recordedAt: timestamp,
                valence: valence,
                factors: factors,
                note: note
            )
        )
        if !isMockAccount {
            nextState.recordAgentEvent(.moodCheckInLogged, at: timestamp)
        }
        do {
            try saveState(nextState)
            return true
        } catch {
            integrationMessage = L("store.record.saveMoodFailed")
            return false
        }
    }

    @discardableResult
    func removeMoodCheckIn(_ id: UUID) -> Bool {
        var nextState = state
        guard nextState.removeMoodCheckIn(id: id) else {
            return false
        }
        do {
            try saveState(nextState)
            return true
        } catch {
            integrationMessage = L("store.record.deleteMoodFailed")
            return false
        }
    }

    @discardableResult
    func removeTimelineEvent(_ id: UUID) -> Bool {
        var nextState = state
        guard nextState.removeTimelineEvent(id: id) else {
            return false
        }
        do {
            try saveState(nextState)
            return true
        } catch {
            integrationMessage = L("store.record.deleteFailed")
            return false
        }
    }

    func addManualEvent(
        timestamp: Date,
        kind: TimelineKind,
        title: String,
        subtitle: String
    ) -> Bool {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSubtitle = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            return false
        }

        var nextState = state
        nextState.addTimelineEvent(
            TimelineEvent(
                timestamp: timestamp,
                kind: kind,
                title: cleanTitle,
                subtitle: cleanSubtitle.isEmpty ? L("store.record.manual") : cleanSubtitle
            )
        )
        if !isMockAccount {
            nextState.recordAgentEvent(.manualDataEntry)
        }

        do {
            try saveState(nextState)
            return true
        } catch {
            integrationMessage = L("store.record.saveFailed")
            return false
        }
    }

    func connectDataSources() async {
        isConnectingData = true
        healthConnection = .connecting
        calendarConnection = .connecting
        integrationMessage = nil

        let result = await liveCoordinator.connectAndRefresh()

        // 只有授权本身失败才算不可用；已授权但这次没读到数据仍然是已连接。
        let deniedSources = Set(
            result.issues
                .filter { $0.reason == .authorization }
                .map(\.source)
        )

        if let health = result.health {
            state.apply(health: health)
            healthConnection = .connected
            persistState()
        } else {
            healthConnection = deniedSources.contains(.health) ? .unavailable : .connected
        }

        if result.calendar != nil {
            calendarConnection = .connected
        } else {
            calendarConnection = deniedSources.contains(.calendar) ? .unavailable : .connected
        }

        if let insight = result.insight {
            applyAgentInsight(insight)
            backendConnection = .connected
        } else if result.issues.contains(where: { $0.source == .backend }) {
            backendConnection = .unavailable
        } else {
            backendConnection = .configured
        }

        let connectedCount = [healthConnection, calendarConnection]
            .filter { $0 == .connected }
            .count
        switch connectedCount {
        case 2 where configuredBackendHost == nil:
            integrationMessage = L("store.connect.healthCalendarLocal")
        case 2:
            integrationMessage = result.insight == nil
                ? L("store.connect.systemConnectedBackendUnavailable")
                : L("store.connect.systemAndBackendUpdated")
        case 1:
            integrationMessage = L("store.connect.oneSource")
        default:
            integrationMessage = L("store.connect.noSystemPermission")
        }

        isConnectingData = false
        await refreshAgentInsightIfDue()
    }

    func connectHealthKit() async {
        isConnectingHealth = true
        isConnectingData = true
        healthConnection = .connecting
        integrationMessage = nil
        dataSyncProgress = 0.1
        // 重新连接就是把断开那一位收回来。放在授权请求之前：系统那边多半
        // 早就授权过了，不会再弹窗，用户按下的「连接」得当场生效。
        setAppleHealthDisconnected(false)

        do {
            try await healthKitService.requestAuthorization()
        } catch {
            healthConnection = .unavailable
            integrationMessage = L("store.connect.healthAuthorizationFailed")
            dataSyncProgress = 0
            isConnectingHealth = false
            isConnectingData = isConnectingCalendar
            return
        }

        do {
            dataSyncProgress = 0.35
            async let summary = healthKitService.fetchTodaySummary()
            async let details = healthKitService.fetchDetails()
            async let history = healthKitService.fetchDailyHistory()
            async let trainingLoads = healthKitService.fetchRecentTrainingLoads()
            async let origins = healthKitService.fetchDataOrigins()
            let (resolvedSummary, resolvedDetails, resolvedHistory) =
                try await (summary, details, history)
            let resolvedTrainingLoads = (try? await trainingLoads) ?? []
            appleHealthOrigins = await origins
            dataSyncProgress = 0.85
            state.apply(health: resolvedSummary)
            state.mergeHealthHistory(resolvedHistory)
            state.merge(healthDetails: resolvedDetails)
            // resolvedDetails carries a body age estimated from Apple Health
            // alone, so assigning it drops HRV that only Google Fitbit
            // supplies. Recompute from the merged history, as the launch
            // refresh already does.
            state.refreshBiologicalAge()
            appleTrainingLoads = resolvedTrainingLoads
            persistState()
            await configureAdaptiveStressMonitoringIfNeeded()
            await evaluateStressReminderIfNeeded()
            healthConnection = .connected
            integrationMessage = resolvedDetails.sleep.isLive
                ? L("store.connect.healthUpdated")
                : L("store.connect.healthAuthorizedNoDetails")
            dataSyncProgress = 1
        } catch {
            // 授权已通过，只是暂时没有可读取的样本（新设备、新手机常见）。
            // 这不是权限故障，保持已连接状态，不显示红色告警。
            healthConnection = .connected
            integrationMessage = L("store.connect.healthAuthorizedNoData")
            dataSyncProgress = 0
        }

        isConnectingHealth = false
        isConnectingData = isConnectingCalendar
    }

    /// 日历授权握在 iOS 手上，`calendarConnection` 只是本次会话的记忆。不按系统
    /// 状态回填的话，授权过的人重开 App 会看到一行「未连接」，而时间轴上的日程
    /// 明明还在——`timelineEventsIfAuthorized()` 读的是系统状态，两边就打脸。
    private func syncCalendarConnectionFromSystem() {
        // 正在等用户回应弹窗时不要抢：那一刻系统状态还是 notDetermined。
        guard calendarConnection != .connecting else { return }
        calendarConnection = switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .connected
        case .denied, .restricted: .unavailable
        case .writeOnly: .authorizationRequired
        default: .notRequested
        }
    }

    func connectCalendar() async {
        isConnectingCalendar = true
        isConnectingData = true
        calendarConnection = .connecting
        integrationMessage = nil

        do {
            try await calendarService.requestAuthorization()
        } catch {
            calendarConnection = .unavailable
            integrationMessage = L("store.connect.calendarAuthorizationFailed")
            isConnectingCalendar = false
            isConnectingData = isConnectingHealth
            return
        }

        do {
            let summary = try await calendarService.fetchTodaySummary()
            calendarConnection = .connected
            if let title = summary.nextEventTitle {
                integrationMessage = L("store.connect.calendarNext", title)
            } else {
                integrationMessage = L("store.connect.calendarNoEvents")
            }
        } catch {
            // 授权已通过，只是当天摘要暂时读取失败；保持已连接。
            calendarConnection = .connected
            integrationMessage = L("store.connect.calendarNoSummary")
        }
        calendarTimelineEvents = await calendarService.timelineEventsIfAuthorized()

        isConnectingCalendar = false
        isConnectingData = isConnectingHealth
    }

    func connectGoogleHealth() async {
        guard let googleHealthService else {
            googleHealthConnection = .unavailable
            integrationMessage = L("store.connect.googleClientIDMissing")
            return
        }

        isConnectingGoogleHealth = true
        googleHealthConnection = .connecting
        integrationMessage = nil
        recordGoogleHealthAttempt(at: Date())

        do {
            let summary = if googleHealthService.hasStoredSession {
                try await googleHealthService.refresh()
            } else {
                try await googleHealthService.connectAndFetch()
            }
            state.apply(googleHealth: summary)
            persistState()
            await evaluateStressReminderIfNeeded()
            recordGoogleHealthSuccess(at: Date())
            googleHealthConnection = .connected
            let devices = summary.displayableDeviceNames
            let devicePrefix = devices.isEmpty
                ? ""
                : "\(devices.joined(separator: "、")) · "
            integrationMessage =
                L("store.integration.googleUpdated", devicePrefix, "\(summary.coverage.availableTypes)", "\(summary.coverage.emptyTypes)")
        } catch {
            // 只有在确实没拿到令牌时，才把它当成“需要重新授权”，让卡片回到“连接”。
            // 若令牌已落盘（授权其实成功了，只是首次同步没成），就保持已连接：
            // 下次会走 refresh()，而不是把整套 Google 登录重来一遍。
            // 够不着 Google 的网络下，这里过去给的是系统那句 "The request
            // timed out"——用户点了「连接」、等了半分钟，最后拿到一句看不出
            // 原因的英文。这种情况要直说是网络环境，不然只能反复点重试。
            let unreachable = GoogleHealthService.isTransientNetworkError(error)
            // 只有**确认没有**令牌才退回「需要重新授权」。读不出来（设备锁着、
            // keychain 报错）不是撤销，把卡片打回「连接」等于要用户白登录一遍。
            if googleHealthService.storedSessionState != .absent {
                googleHealthConnection = .connected
                integrationMessage = unreachable
                    ? L("store.google.unreachable")
                    : L("store.integration.connectedSyncFailed")
            } else {
                googleHealthConnection = .authorizationRequired
                integrationMessage = unreachable
                    ? L("store.google.unreachable")
                    : error.localizedDescription
            }
        }

        isConnectingGoogleHealth = false
    }

    @discardableResult
    func refreshGoogleHealthIfDue(
        now: Date = Date(),
        showFailureMessage: Bool = false,
        force: Bool = false
    ) async -> Bool {
        guard
            !isMockAccount,
            let googleHealthService,
            googleHealthService.hasStoredSession,
            !isConnectingGoogleHealth,
            !isRefreshingGoogleHealth,
            force || googleHealthRefreshPolicy.shouldRefresh(
                lastSuccessfulAt: googleHealthLastSuccessfulRefreshAt,
                lastAttemptAt: googleHealthLastAttemptAt,
                now: now
            )
        else {
            return false
        }

        isRefreshingGoogleHealth = true
        recordGoogleHealthAttempt(at: now)
        defer { isRefreshingGoogleHealth = false }

        do {
            let summary = try await googleHealthService.refresh()
            state.apply(googleHealth: summary)
            googleHealthConnection = .connected
            recordGoogleHealthSuccess(at: now)
            refreshStatus = nil
            persistState()
            await evaluateStressReminderIfNeeded(now: now)
            return true
        } catch {
            // 同上：设备可能在这次网络请求期间锁屏，keychain 随之读不出来。
            // 那不是用户撤销了授权——解锁后看到一句「需要重新授权」只会让人
            // 以为连接断了。只有确认没有令牌才降级。
            if googleHealthService.storedSessionState == .absent {
                googleHealthConnection = .authorizationRequired
                purgeGoogleHealthData()
            } else {
                googleHealthConnection = .connected
            }
            // 取消不是失败：切后台、下拉通知中心都会取消这次刷新，
            // 为此弹一条"同步失败"只是噪音。
            if showFailureMessage, !(error is CancellationError) {
                // 「稍后重试」对够不着 Google 的网络是句空话——重试一万次
                // 也是同一个结果。那种情况要说清楚原因，并且讲明 Apple
                // 健康不受影响，否则用户会以为整个 App 坏了。
                let unreachable = GoogleHealthService.isTransientNetworkError(error)
                googleHealthRefreshFailure = unreachable ? .unreachable : .other
                integrationMessage = unreachable
                    ? L("store.google.unreachable")
                    : L("store.google.syncFailed")
            }
            return false
        }
    }

    func disconnectGoogleHealth() async {
        guard let googleHealthService else {
            return
        }
        isConnectingGoogleHealth = true
        do {
            try await googleHealthService.disconnect()
            clearGoogleHealthRefreshHistory()
            googleHealthConnection = .notRequested
            purgeGoogleHealthData()
            integrationMessage = L("store.integration.googleDisconnected")
        } catch {
            clearGoogleHealthRefreshHistory()
            googleHealthConnection = .notRequested
            // 撤销没确认也照样清本机：用户已经按下断开，继续留着这份数据
            // 没有任何正当理由。
            purgeGoogleHealthData()
            integrationMessage =
                "本机 Google Health 数据已清空；Google 端撤销未确认：\(error.localizedDescription)"
        }
        isConnectingGoogleHealth = false

        // Apple 健康还连着的话，它能供的那几项由这次读取自行填回——
        // 断开 Google 不该顺手把 Apple 的数据也一起弄没。
        if healthConnection == .connected {
            await refreshProductionData(forceGoogleHealth: false)
        }
    }

    private func purgeGoogleHealthData() {
        state.clearGoogleHealthData()
        persistState()
    }

    /// Google 那条断开做得到三件事：撤销授权、停止读取、清空本机数据。
    /// Apple 这条只做得到后两件——HealthKit 的读取授权 iOS 不开放给 App 撤销，
    /// 得用户自己去「健康 → 共享 → App」关。做不到的那件如实说，
    /// 做得到的两件必须真的做，否则这个来源就成了唯一退不出去的。
    func disconnectAppleHealth() async {
        guard !isMockAccount else {
            return
        }
        setAppleHealthDisconnected(true)
        await healthKitService.stopStressMonitoring()
        isStressMonitoringConfigured = false
        appleHealthOrigins = nil
        appleTrainingLoads = []
        healthConnection = .notRequested
        state.clearAppleHealthData()
        persistState()
        integrationMessage =
            "已停止读取 Apple 健康，本机的 Apple 健康记录已清空。"
            + "系统里的读取授权需要你打开「健康」App，点右上角头像，"
            + "在 App 列表里找到星律并关闭。"

        // Google 还连着的话，它能供的那几项由这次同步自行填回——
        // 断开 Apple 不该顺手把 Google 的数据也一起弄没。
        if googleHealthConnection == .connected {
            await refreshProductionData(forceGoogleHealth: true)
        }
    }

    private func setAppleHealthDisconnected(_ disconnected: Bool) {
        appleHealthDisconnected = disconnected
        UserDefaults.standard.set(
            disconnected,
            forKey: AppleHealthDefaultsKey.disconnected
        )
    }

    /// 自己配的带视觉的模型优先，其次是后端中转。两个都没有就不显示那颗按钮。
    var canEstimateMealWithCloud: Bool {
        aiProviderConfiguration.supportsImageInput || mealVisionClient != nil
    }

    var mealCloudProviderLabel: String {
        aiProviderConfiguration.supportsImageInput
            ? aiProviderConfiguration.kind.title
            : L("store.meal.cloudProviderLabel")
    }

    /// 夜间臂带记录器。惰性创建：不用这个功能的人不会因此起一条 BLE 连接。
    ///
    /// 状态镜像到下面几个 @Published 上——嵌套的 ObservableObject 不会把
    /// 变化传给父视图，与其再加一层订阅，不如让 recorder 保持纯逻辑。
    lazy private var nightlyBandRecorder: NightlyBandRecorder = {
        let recorder = NightlyBandRecorder()
        recorder.onBeatCountChange = { [weak self] count in
            self?.nightlyBandBeatCount = count
        }
        recorder.onStatusChange = { [weak self] status in
            self?.nightlyBandStatus = status
        }
        return recorder
    }()

    @Published private(set) var isNightlyBandRecording = false
    @Published private(set) var nightlyBandBeatCount = 0
    @Published private(set) var nightlyBandStatus: String?
    /// 上一次夜间记录的结果，供设置页显示"这次记全了没有"。
    @Published private(set) var lastNightlyBandMessage: String?

    func startNightlyBandRecording() {
        guard !isMockAccount else {
            lastNightlyBandMessage = L("store.band.mockNotSupported")
            return
        }
        lastNightlyBandMessage = nil
        nightlyBandBeatCount = 0
        nightlyBandRecorder.start()
        isNightlyBandRecording = true
    }

    /// 收尾并落盘。覆盖率不足时什么都不写，只如实说这一夜没记全——
    /// 缺失显示"仍在学习"，不是 0。
    func finishNightlyBandRecording(now: Date = Date()) {
        let finished = nightlyBandRecorder.finish()
        isNightlyBandRecording = false
        nightlyBandStatus = nil
        guard let (summary, rawEnvelopeID) = finished else {
            lastNightlyBandMessage = L("store.band.coverageTooLow")
            return
        }
        var nextState = state
        nextState.apply(
            nightlyBand: summary,
            wakeDay: now,
            source: HealthSourceID.displayName(HealthSourceID.band),
            rawEnvelopeID: rawEnvelopeID
        )
        do {
            try saveState(nextState)
            lastNightlyBandMessage = L(
                "store.band.saved",
                "\(summary.rmssdMilliseconds)",
                "\(Int((summary.coverage * 100).rounded()))"
            )
        } catch {
            lastNightlyBandMessage = L("store.band.saveFailed")
        }
    }

    /// 晚餐时机对本人夜间心率的影响。有它时记录页那张卡引用的是用户
    /// 自己的数字，而不是人群常识。
    var mealTimingEvidence: MealTimingEvidence.Comparison? {
        MealTimingEvidence.compare(
            meals: state.mealRecords,
            history: state.healthHistory
        )
    }

    func analyzeMeal(imageData: Data) async {
        await analyzeMeal(images: [imageData])
    }

    /// 设备端识别：不联网、不上传，选完照片就自动跑。只认得出大类，
    /// 份量靠查表，所以结果一律标成待确认。
    func analyzeMeal(images: [Data]) async {
        guard let first = images.first else { return }
        isAnalyzingMeal = true
        mealAnalysisMessage = L("store.meal.analyzingOnDevice")

        do {
            try await analyzeMealOnDevice(imageData: first)
        } catch VisionMealAnalyzerError.noFoodRecognized {
            // 认不出不是故障。说清楚下一步能做什么：让 AI 看，或者手填。
            mealAnalysisMessage = L("svc.meal.noFoodRecognized")
        } catch {
            asterLog.error("设备端餐食识别失败：\(error, privacy: .private)")
            mealAnalysisMessage = L("store.meal.analysisFailed")
        }

        isAnalyzingMeal = false
    }

    /// 云端估热量。照片要离开这台设备，所以只在用户明确点了那颗按钮时
    /// 才走——和训练分析的 `cloudUploadApproved` 是同一条规矩。
    /// 失败不覆盖设备端已经给出的草稿：用户手上至少还有一份能改的清单。
    ///
    /// 两条路：自己配了带视觉的模型就直连（他付自己的钱、选自己的模型，
    /// 没理由再绕我们的服务器）；没配就走后端中转，模型 key 留在服务端。
    func analyzeMealWithProvider(images: [Data]) async {
        guard !images.isEmpty else { return }
        let payload = Array(images.prefix(AIImageAttachment.maximumCount))
        let usesOwnProvider = aiProviderConfiguration.supportsImageInput
        guard usesOwnProvider || mealVisionClient != nil else {
            mealAnalysisMessage = AIProviderServiceError.imageInputUnsupported.localizedDescription
            return
        }
        let providerLabel = usesOwnProvider
            ? aiProviderConfiguration.kind.title
            : L("store.meal.cloudProviderLabel")

        isAnalyzingMeal = true
        mealAnalysisMessage = L("store.meal.analyzingWithProvider", providerLabel)
        do {
            let response: MealAnalysisResponse
            if usesOwnProvider {
                let attachments = payload.compactMap(AIImageAttachment.init(jpegData:))
                guard !attachments.isEmpty else {
                    throw AIProviderServiceError.invalidResponse
                }
                response = try await aiService.sendMealAnalysis(
                    images: attachments,
                    configuration: aiProviderConfiguration,
                    apiKey: try SecureLocalData.keychain.readString(
                        account: SecureLocalData.aiKeyAccount
                    )
                )
            } else {
                guard let mealVisionClient else {
                    throw AIProviderServiceError.localProviderUnsupported
                }
                response = try await mealVisionClient.analyzeMeal(jpegImages: payload)
            }
            applyMealAnalysis(response)
            mealAnalysisMessage = L("store.meal.analyzedWithProvider", providerLabel)
        } catch AsterAPIError.server(statusCode: 422) {
            // 模型看完说图里没有食物。这不是故障，别让人去查网络；
            // 也别清空设备端那份草稿——它还能手动改。
            mealAnalysisMessage = L("store.meal.noFoodDetected")
        } catch AIProviderServiceError.mealPhotoHasNoFood {
            // 自带模型那条路上的同一件事：模型看懂了，说这不是食物。
            mealAnalysisMessage = L("store.meal.notFood")
        } catch AIProviderServiceError.invalidResponse {
            // 格式没对上——不是照片的问题，也不是网络的问题。说清楚该做什么。
            mealAnalysisMessage = L("store.meal.unparseable")
        } catch {
            mealAnalysisMessage = L(
                "store.meal.providerAnalysisFailed",
                error.localizedDescription
            )
        }
        isAnalyzingMeal = false
    }

    @discardableResult
    func sendCoachMessage(
        _ text: String,
        imageAttachment: AIImageAttachment? = nil,
        healthDataGrant: AIHealthDataGrant? = nil,
        recordUserMessage: Bool = true
    ) async -> Bool {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = trimmedText.isEmpty && imageAttachment != nil
            ? L("store.coach.imagePrompt")
            : trimmedText
        guard !prompt.isEmpty, !isSendingCoachMessage else { return false }
        streamingCoachMessage = nil
        if imageAttachment != nil, !aiProviderConfiguration.supportsImageInput {
            aiErrorMessage = AIProviderServiceError.imageInputUnsupported.localizedDescription
            return false
        }
        let conversationHistory = AIConversationContext.priorMessages(
            from: state.coachMessages,
            currentPrompt: prompt,
            currentPromptWasPersisted: !recordUserMessage
        )
        if recordUserMessage {
            pendingAIHealthDataRequest = nil
            let persistedPrompt = imageAttachment == nil
                ? prompt
                : L("store.coach.imageAttachmentNote", prompt)
            state.appendCoachMessage(
                AIConversationMessage(role: .user, content: persistedPrompt)
            )
            if !isMockAccount {
                state.recordAgentEvent(.coachQuestionAsked)
            }
            persistState()
        }
        aiErrorMessage = nil

        if let action = AgentActionParser.parse(prompt) {
            pendingAgentAction = action
            state.appendCoachMessage(
                AIConversationMessage(
                    role: .assistant,
                    content: L("store.coach.actionDetected", action.title),
                    providerLabel: L("store.coach.localActionRecognition"),
                    attribution: .localized("store.coach.localActionRecognition")
                )
            )
            persistState()
            return true
        }

        isSendingCoachMessage = true
        defer {
            isSendingCoachMessage = false
            streamingCoachMessage = nil
        }
        do {
            let requestContext = AICloudRequestContext(
                prompt: prompt,
                recipient: aiProviderConfiguration.kind,
                grant: healthDataGrant,
                // 「默认全给」开着时把逐日历史一并交出去：模型自己去翻，
                // 不必顺着今天一个数往下猜。逐次授权那条路上不给——
                // 用户勾的是「今天这几项」，不是「过去三个月」。
                includesDailyHistory: blanketGrantEnabled
            )
            let authorizedPacket: AuthorizedHealthEvidencePacket?
            if let healthDataGrant {
                guard !consumedAIHealthGrantIDs.contains(healthDataGrant.id) else {
                    aiErrorMessage = L("store.coach.grantAlreadyUsed")
                    return false
                }
                guard let packet = requestContext.authorizedHealthPacket(from: state) else {
                    aiErrorMessage = L("store.coach.grantExpired")
                    return false
                }
                consumedAIHealthGrantIDs.insert(healthDataGrant.id)
                authorizedPacket = packet
            } else {
                authorizedPacket = nil
            }
            // The on-device provider never needs a cloud credential. Skipping
            // this lookup is also what lets the Debug simulator exercise the
            // local coach when its system Keychain is unavailable.
            let apiKey: String?
            if aiProviderConfiguration.kind == .local {
                apiKey = nil
            } else {
                apiKey = try SecureLocalData.keychain.readString(
                    account: SecureLocalData.aiKeyAccount
                )
            }
            let streamingID = UUID()
            var reply = ""
            var healthDataRequest: AIHealthDataToolRequest?
            for try await event in aiService.stream(
                prompt: prompt,
                history: conversationHistory,
                localPacket: HealthEvidencePacket.make(from: state),
                authorizedPacket: authorizedPacket,
                configuration: aiProviderConfiguration,
                apiKey: apiKey,
                imageAttachment: imageAttachment
            ) {
                switch event {
                case let .textDelta(delta):
                    reply += delta
                    let visible = Self.visibleStreamingReply(reply)
                    streamingCoachMessage = visible.isEmpty ? nil : AIConversationMessage(
                        id: streamingID,
                        role: .assistant,
                        content: visible,
                        providerLabel: aiProviderConfiguration.kind.title,
                        attribution: .provider(aiProviderConfiguration.kind)
                    )
                case let .healthDataRequest(request):
                    healthDataRequest = request
                }
            }
            try Task.checkCancellation()
            streamingCoachMessage = nil
            if let request = healthDataRequest {
                pendingAIHealthDataRequest = PendingAIHealthDataRequest(
                    recipient: aiProviderConfiguration.kind,
                    originalPrompt: prompt,
                    requestedCapabilities: request.requestedCapabilities,
                    reason: request.reason
                )
                // 「默认全给」开着时，模型这次要数据不再需要用户再点一次：
                // 直接补一张全量授权重发。回执照记，用户事后仍能核对。
                if let blanket = blanketGrant(for: prompt) {
                    isSendingCoachMessage = false
                    return await approvePendingAIHealthDataRequest(with: blanket)
                }
                state.appendCoachMessage(
                    AIConversationMessage(
                        role: .assistant,
                        content: L(
                            "store.coach.healthDataRequested",
                            aiProviderConfiguration.kind.title
                        ),
                        providerLabel: aiProviderConfiguration.kind.title,
                        attribution: .provider(aiProviderConfiguration.kind)
                    )
                )
                persistState()
                return true
            }
            guard !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AIProviderServiceError.invalidResponse
            }
            let proposedAction = AgentActionParser.parse(reply)
            let visibleReply = AgentActionParser.removingActionMarkup(from: reply)
            state.appendCoachMessage(
                AIConversationMessage(
                    role: .assistant,
                    content: visibleReply.isEmpty
                        ? L("store.coach.actionReady")
                        : visibleReply,
                    providerLabel: aiProviderConfiguration.kind.title,
                        attribution: .provider(aiProviderConfiguration.kind)
                )
            )
            if let proposedAction {
                pendingAgentAction = proposedAction
                lastAgentActionReceipt = nil
            }
            persistState()
            return true
        } catch is CancellationError {
            return false
        } catch {
            aiErrorMessage = error.localizedDescription
            return false
        }
    }

    /// 不让流式消息把内部动作标记的半截 JSON 闪给用户。
    private static func visibleStreamingReply(_ text: String) -> String {
        let marker = "<pulse_action>"
        var visible = text
        if let range = visible.range(of: marker, options: .caseInsensitive) {
            visible = String(visible[..<range.lowerBound])
        } else {
            let lowercase = visible.lowercased()
            for length in stride(
                from: min(marker.count - 1, lowercase.count),
                through: 1,
                by: -1
            ) where marker.hasPrefix(lowercase.suffix(length)) {
                visible.removeLast(length)
                break
            }
        }
        return visible.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    func approvePendingAIHealthDataRequest(
        with grant: AIHealthDataGrant
    ) async -> Bool {
        guard
            let request = pendingAIHealthDataRequest,
            request.recipient == grant.recipient,
            grant.authorizes(
                prompt: request.originalPrompt,
                recipient: request.recipient
            )
        else {
            aiErrorMessage = L("store.coach.requestExpired")
            return false
        }
        pendingAIHealthDataRequest = nil
        // 授权卡随 pending 清空一起消失，不留回执的话用户事后无法核对
        // 这次到底发了什么。发送前先落一条本机回执，和拒绝路径对称。
        let sentTitles = HealthEvidencePacket.make(from: state)
            .availableAICapabilities
            .filter { grant.selectedCapabilities.contains($0.id) }
            .map(\.title)
        if !sentTitles.isEmpty {
            state.appendCoachMessage(
                AIConversationMessage(
                    role: .assistant,
                    content: L(
                        "store.coach.dataSentReceipt",
                        request.recipient.title,
                        sentTitles.joined(
                            separator: L("store.coach.receiptSeparator")
                        )
                    ),
                    providerLabel: L("store.coach.localAuthorization"),
                    attribution: .localized("store.coach.localAuthorization")
                )
            )
        }
        return await sendCoachMessage(
            request.originalPrompt,
            healthDataGrant: grant,
            recordUserMessage: false
        )
    }

    func rejectPendingAIHealthDataRequest() {
        guard pendingAIHealthDataRequest != nil else { return }
        pendingAIHealthDataRequest = nil
        state.appendCoachMessage(
            AIConversationMessage(
                role: .assistant,
                content: L("store.coach.dataDeclined"),
                providerLabel: L("store.coach.localAuthorization"),
                    attribution: .localized("store.coach.localAuthorization")
            )
        )
        persistState()
    }

    func confirmPendingAgentAction() {
        guard let pendingAgentAction else { return }
        do {
            let receipt = try state.apply(pendingAgentAction)
            state.appendCoachMessage(
                AIConversationMessage(
                    role: .assistant,
                    content: L(
                        "store.coach.actionSaved",
                        pendingAgentAction.title,
                        pendingAgentAction.effectSummary
                    ),
                    providerLabel: L("store.coach.onDeviceAction"),
                    attribution: .localized("store.coach.onDeviceAction")
                )
            )
            if !isMockAccount {
                state.recordAgentEvent(.manualDataEntry)
            }
            self.pendingAgentAction = nil
            lastAgentActionReceipt = receipt
            persistState()
        } catch {
            aiErrorMessage = L("store.coach.actionSaveFailed", error.localizedDescription)
        }
    }

    func undoLastAgentAction() {
        guard let receipt = lastAgentActionReceipt else { return }
        if state.undo(receipt) {
            state.appendCoachMessage(
                AIConversationMessage(
                    role: .assistant,
                    content: L("store.coach.actionUndone", receipt.title),
                    providerLabel: L("store.coach.onDeviceAction"),
                    attribution: .localized("store.coach.onDeviceAction")
                )
            )
            persistState()
        } else {
            aiErrorMessage = L("store.coach.actionAlreadyMissing")
        }
        lastAgentActionReceipt = nil
    }

    func cancelPendingAgentAction() {
        pendingAgentAction = nil
        state.appendCoachMessage(
            AIConversationMessage(
                role: .assistant,
                content: L("store.coach.actionCancelled"),
                providerLabel: L("store.coach.onDeviceAction"),
                    attribution: .localized("store.coach.onDeviceAction")
            )
        )
        persistState()
    }

    // MARK: - 每日 AI 分析

    var agentInsightSnapshot: AgentInsightSnapshot? {
        state.agentInsight
    }

    /// 打开开关时立刻跑一次，这样用户能马上看到自己同意的是什么结果；
    /// 关掉时删除已生成的分析，避免留一段云端产物在页面上。
    func setAutoDailyInsight(_ enabled: Bool) {
        guard enabled != autoDailyInsightEnabled else { return }
        autoDailyInsightEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AIDefaultsKey.autoDailyInsight)
        agentInsightErrorMessage = nil
        if enabled {
            Task { [weak self] in
                await self?.refreshAgentInsight(force: true)
            }
        } else {
            state.applyAgentInsight(nil)
            persistState()
            resetAgentInsightPresentation()
        }
    }

    /// 由 App 生命周期和每次健康数据刷新调用。是否真的发请求交给
    /// `AutoInsightPolicy`：数据没变、当天已经跑过、开关没开、模拟账户，
    /// 都在那里被挡掉。
    func refreshAgentInsightIfDue(now: Date = Date()) async {
        guard
            AutoInsightPolicy.shouldRefresh(
                conditions: autoInsightConditions,
                input: AgentInsightInput.make(
                    from: state,
                    weather: latestWeather,
                    at: now,
                    preferredBedtimeMinutes: autoDailyInsightEnabled
                        && eveningRoutineRemindersEnabled
                        ? preferredBedtimeMinutes
                        : nil
                ),
                snapshot: state.agentInsight,
                now: now
            )
        else {
            return
        }
        await refreshAgentInsight(force: true, now: now)
    }

    /// 每日简报的开关。打开时顺手把通知权限要了——开关打开却没有通知
    /// 权限，等于什么都不会发生，用户只会以为功能坏了。
    func setDailyBriefing(_ enabled: Bool) {
        guard enabled != dailyBriefingEnabled else { return }
        dailyBriefingEnabled = enabled
        UserDefaults.standard.set(
            enabled,
            forKey: ReminderDefaultsKey.dailyBriefing
        )
        guard enabled else {
            locationProvider.clearCache()
            latestWeather = nil
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let authorized = await reminderService.requestAuthorizationIfNeeded()
            if !authorized {
                reminderMessage = "系统通知权限未开启，每日简报不会送达。可在「设置 → 通知 → 星律」中打开。"
                return
            }
            await refreshWeatherIfNeeded(now: Date())
            // 打开开关就在推送窗口内的话，立刻发一条。等到明天早上才
            // 看到第一条，用户没法判断自己刚才开的是什么。
            await deliverDailyBriefingIfDue()
        }
    }

    /// 天气只在需要它的时候取：每日简报没开就一次请求都不发。
    private func refreshWeatherIfNeeded(now: Date) async {
        guard dailyBriefingEnabled, !isMockAccount else { return }
        if let latestWeather, latestWeather.isFresh(at: now) { return }
        guard let coordinate = await locationProvider.currentCoordinate() else {
            return
        }
        let forecast = try? await weatherService.dailyForecast(
            for: coordinate,
            at: now
        )
        // 地名解析是天气之外单独的一次网络请求，查不到不该连累天气本身
        // 消失——即便这一步失败，`forecast` 仍然完整可用。
        let placeName = await locationProvider.placeName(for: coordinate)
        latestWeather = forecast?.withPlaceName(placeName)
    }

    func refreshAgentInsight(
        force: Bool = false,
        now: Date = Date(),
        milestone: HealthMilestone? = nil
    ) async {
        guard !isMockAccount else { return }
        guard !isRefreshingAgentInsight else { return }
        await refreshWeatherIfNeeded(now: now)
        let input = AgentInsightInput.make(
            from: state,
            weather: latestWeather,
            at: now,
            milestone: milestone,
            preferredBedtimeMinutes: autoDailyInsightEnabled
                && eveningRoutineRemindersEnabled
                ? preferredBedtimeMinutes
                : nil
        )
        guard input.hasEnoughSignal else {
            agentInsightErrorMessage =
                "当前指标不足以生成分析。至少需要恢复分、睡眠、HRV、静息心率、步数中的两项。"
            return
        }
        if !force, !autoDailyInsightEnabled {
            return
        }

        isRefreshingAgentInsight = true
        agentInsightErrorMessage = nil
        defer { isRefreshingAgentInsight = false }

        let candidates = miniPiCandidates(at: now)
        let localInsight = localMiniPiInsight(from: candidates)
        agentInsightDestination = candidates
            .sorted { $0.confidence > $1.confidence }
            .first?
            .destination
        let startedAt = Date()
        let providerLabel = aiProviderConfiguration.kind == .local
            ? L("ai.provider.local")
            : aiProviderConfiguration.kind.title

        guard aiProviderConfiguration.kind != .local else {
            applyMiniPiInsight(
                localInsight,
                generatedAt: now,
                providerLabel: providerLabel,
                sharedFields: [],
                dataDigest: input.dataDigest,
                isLive: false
            )
            recordMiniPiSummary(
                startedAt: startedAt,
                completedAt: Date(),
                outcome: localInsight == nil ? .noCandidate : .localFallback,
                providerLabel: providerLabel,
                skillID: candidates.first?.skillID,
                toolNames: [],
                sharedFields: [],
                evidenceRefs: localInsight?.evidence ?? [],
                fallbackReason: .localProvider
            )
            return
        }

        do {
            let apiKey = try SecureLocalData.keychain.readString(
                account: SecureLocalData.aiKeyAccount
            )?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !aiProviderConfiguration.requiresAPIKey || !apiKey.isEmpty else {
                throw AIProviderServiceError.missingAPIKey
            }
            let baseSnapshot = MiniPiHealthSnapshot.make(
                from: state,
                weather: latestWeather,
                at: now
            )
            let candidateEvidence = Set(candidates.flatMap(\.evidenceRefs))
            let evidenceByField = baseSnapshot.evidenceRefsByField.mapValues {
                Array(Set($0).union(candidateEvidence)).sorted()
            }
            let snapshot = MiniPiHealthSnapshot(
                generatedAt: baseSnapshot.generatedAt,
                input: baseSnapshot.input,
                recentWorkouts: baseSnapshot.recentWorkouts,
                recentMoods: baseSnapshot.recentMoods,
                evidenceRefsByField: evidenceByField
            )
            let grantedFields = miniPiGrantedFields(for: input)
            let sharedFields = miniPiSharedFieldNames(input: input, fields: grantedFields)
            let request = MiniPiRunRequest(
                systemPrompt: miniPiSystemPrompt,
                prompt: miniPiPrompt(
                    candidates: candidates,
                    sharedFields: sharedFields
                ),
                policy: MiniPiRunPolicy(
                    destination: .cloud(providerLabel: providerLabel),
                    grantedFields: grantedFields,
                    deadline: Date().addingTimeInterval(40)
                ),
                healthSnapshot: snapshot,
                localCandidates: candidates
            )
            let result = await MiniPiCoordinator().run(
                request: request,
                configuration: aiProviderConfiguration,
                apiKey: apiKey
            )
            let modelInsight = result.finalResponse.map {
                DailyInsightResponse(
                    title: $0.title,
                    body: $0.body,
                    evidence: $0.evidenceRefs
                )
            }.flatMap(AgentInsightParser.sanitized)
            let insight = modelInsight ?? localInsight
            applyMiniPiInsight(
                insight,
                generatedAt: now,
                providerLabel: modelInsight == nil ? L("ai.provider.local") : providerLabel,
                sharedFields: modelInsight == nil ? [] : sharedFields,
                dataDigest: input.dataDigest,
                isLive: modelInsight != nil
            )
            recordMiniPiSummary(
                startedAt: startedAt,
                completedAt: Date(),
                outcome: modelInsight == nil ? .localFallback : result.outcome,
                providerLabel: modelInsight == nil ? L("ai.provider.local") : providerLabel,
                skillID: result.finalResponse?.skillID ?? candidates.first?.skillID,
                toolNames: result.events.compactMap(\.toolName),
                sharedFields: modelInsight == nil ? [] : sharedFields,
                evidenceRefs: insight?.evidence ?? [],
                fallbackReason: modelInsight == nil
                    ? (result.fallbackReason ?? .providerFailure)
                    : nil
            )
            if result.fallbackReason != nil {
                agentInsightErrorMessage = L("svc.ai.insightNotParseable")
            }
            await deliverDailyBriefingIfDue(now: now)
        } catch {
            applyMiniPiInsight(
                localInsight,
                generatedAt: now,
                providerLabel: L("ai.provider.local"),
                sharedFields: [],
                dataDigest: input.dataDigest,
                isLive: false
            )
            recordMiniPiSummary(
                startedAt: startedAt,
                completedAt: Date(),
                outcome: localInsight == nil ? .noCandidate : .localFallback,
                providerLabel: L("ai.provider.local"),
                skillID: candidates.first?.skillID,
                toolNames: [],
                sharedFields: [],
                evidenceRefs: localInsight?.evidence ?? [],
                fallbackReason: .missingCredential
            )
            agentInsightErrorMessage = error.localizedDescription
            await deliverDailyBriefingIfDue(now: now)
        }
    }

    private var miniPiSystemPrompt: String {
        "Return only JSON with keys skillID,title,body,evidenceRefs,actionID,status. Load one bundled Skill, read only granted fields, and use no numbers outside the local evidence."
    }

    private func miniPiPrompt(candidates: [AgentInsightCandidate], sharedFields: [String]) -> String {
        let skills = candidates.compactMap { candidate in
            candidate.skillID.map { "\($0):\(candidate.ruleID)" }
        }.joined(separator: ", ")
        return "Choose one candidate (\(skills)). Available shared fields: \(sharedFields.joined(separator: ", ")). Call load_skill before any health Tool."
    }

    private func miniPiGrantedFields(for input: AgentInsightInput) -> Set<MiniPiHealthField> {
        var fields = MiniPiHealthSnapshot.availableFields(in: input)
        if !state.workouts.isEmpty { fields.insert(.recentActivity) }
        if !state.moodCheckIns.isEmpty { fields.insert(.recentMood) }
        return fields
    }

    private func miniPiSharedFieldNames(
        input: AgentInsightInput,
        fields: Set<MiniPiHealthField>
    ) -> [String] {
        let labels = fields.sorted { $0.rawValue < $1.rawValue }.compactMap { field -> String? in
            switch field {
            case .recoveryScore: return L("ai.insight.field.recovery")
            case .sleepMinutes: return L("ai.insight.field.sleep")
            case .hrvMilliseconds: return L("ai.insight.field.hrv")
            case .restingHeartRate: return L("ai.insight.field.restingHeartRate")
            case .steps: return L("ai.insight.field.steps")
            case .respiratoryRate: return L("ai.insight.field.respiratoryRate")
            case .recentActivity: return L("ai.insight.field.activity")
            case .recentMood: return L("ai.insight.field.mood")
            case .weatherConstraint: return L("ai.insight.field.weather")
            }
        }
        guard input.baseline != nil else { return labels }
        return labels + [L("ai.insight.field.baseline")]
    }

    private func miniPiCandidates(at now: Date) -> [AgentInsightCandidate] {
        let since = now.addingTimeInterval(-7 * 24 * 60 * 60)
        let context = AgentRuleContext(
            events: state.agentEventLog,
            moodCheckIns: state.moodCheckIns,
            reminderInbox: state.reminderInbox,
            recentWorkoutCount: state.workouts.count { $0.startedAt >= since },
            healthHistory: state.healthHistory,
            now: now,
            calendar: .autoupdatingCurrent
        )
        return (try? AgentSkillRunner.runBuiltInSkills(context: context).candidates) ?? []
    }

    private func localMiniPiInsight(from candidates: [AgentInsightCandidate]) -> DailyInsightResponse? {
        guard let candidate = candidates.sorted(by: { $0.confidence > $1.confidence }).first,
              let draft = AgentTemplateComposer.compose(candidate) else {
            return nil
        }
        // evidence 留空：`evidenceRefs` 是审计追溯用的机器标识符
        // （`events:appSessionStarted:3d`、`moodCheckIn:<UUID>`），把它直接
        // 塞进展示位，用户看到的就是一串内部字符串。规则卡的正文本来就
        // 写着证据（"过去 7 天你打开了 3 天 App"），不需要再挂一排标签。
        // refs 仍然经 `recordAgentRun(evidenceRefs:)` 完整记录。
        return DailyInsightResponse(
            title: draft.title,
            body: draft.body,
            evidence: []
        )
    }

    private func applyMiniPiInsight(
        _ insight: DailyInsightResponse?,
        generatedAt: Date,
        providerLabel: String,
        sharedFields: [String],
        dataDigest: String,
        isLive: Bool
    ) {
        guard let insight else { return }
        let snapshot = AgentInsightSnapshot(
            insight: insight,
            generatedAt: generatedAt,
            providerLabel: providerLabel,
            sharedFields: sharedFields,
            dataDigest: dataDigest,
            destination: agentInsightDestination
        )
        state.applyAgentInsight(snapshot)
        persistState()
        applyAgentInsight(
            insight,
            isLive: isLive,
            destination: agentInsightDestination
        )
    }

    private func recordMiniPiSummary(
        startedAt: Date,
        completedAt: Date,
        outcome: MiniPiRunOutcome,
        providerLabel: String,
        skillID: String?,
        toolNames: [String],
        sharedFields: [String],
        evidenceRefs: [String],
        fallbackReason: MiniPiFallbackReason?
    ) {
        state.recordMiniPiRunSummary(
            MiniPiRunSummary(
                startedAt: startedAt,
                completedAt: completedAt,
                outcome: outcome,
                providerLabel: providerLabel,
                skillID: skillID,
                toolNames: toolNames,
                sharedFields: sharedFields,
                evidenceRefs: evidenceRefs,
                fallbackReason: fallbackReason
            ),
            now: completedAt
        )
        persistState()
    }

    /// 早上把当天那条结论推给用户。
    ///
    /// 有 AI 分析就用分析的原话——那才是结合了睡眠、恢复分和天气的
    /// 那句话；没有就退回本机规则拼的一句，并如实标成本机文案。两种
    /// 情况都只发一条，都进首页的提醒记录，都能在里面看到是谁写的。
    func deliverDailyBriefingIfDue(now: Date = Date()) async {
        guard dailyBriefingEnabled, !isMockAccount else { return }
        let authorized = await reminderService.isAuthorized()
        guard DailyBriefingPolicy.shouldDeliver(
            conditions: DailyBriefingPolicy.Conditions(
                isEnabled: dailyBriefingEnabled,
                isMockAccount: isMockAccount,
                notificationsAuthorized: authorized
            ),
            lastDeliveredAt: UserDefaults.standard.object(
                forKey: ReminderDefaultsKey.dailyBriefingDeliveredAt
            ) as? Date,
            now: now
        ) else {
            return
        }
        await refreshWeatherIfNeeded(now: now)
        guard let briefing = DailyBriefingComposer.compose(
            insight: state.agentInsight,
            weather: latestWeather,
            sleepMinutes: state.healthDetails.sleep.asleepMinutes,
            recoveryScore: state.hasRecoveryScore ? state.recovery.score : nil,
            now: now
        ) else {
            return
        }
        guard (try? await reminderService.scheduleDailyBriefing(briefing)) == true
        else {
            return
        }
        UserDefaults.standard.set(
            now,
            forKey: ReminderDefaultsKey.dailyBriefingDeliveredAt
        )
        recordDeliveredReminder(
            DeliveredReminder(
                requestIdentifier: reminderService.dailyBriefingRequestIdentifier,
                kind: .dailyBriefing,
                title: briefing.title,
                body: briefing.body,
                deliveredAt: now,
                origin: briefing.origin,
                providerLabel: briefing.providerLabel
            ),
            now: now
        )
    }

    private var autoInsightConditions: AutoInsightPolicy.Conditions {
        AutoInsightPolicy.Conditions(
            isEnabled: autoDailyInsightEnabled,
            isCloudProvider: aiProviderConfiguration.kind != .local,
            isMockAccount: isMockAccount,
            isRefreshing: isRefreshingAgentInsight,
            hasAPIKey: hasStoredAIKey
        )
    }

    private var hasStoredAIKey: Bool {
        guard
            let key = try? SecureLocalData.keychain.readString(
                account: SecureLocalData.aiKeyAccount
            )
        else {
            return false
        }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func applyAgentInsight(
        _ insight: DailyInsightResponse,
        isLive: Bool = true,
        destination: AgentActionDestination? = nil
    ) {
        agentInsightTitle = insight.title
        agentInsightBody = insight.body
        agentInsightEvidence = insight.evidence
        agentInsightFindings = insight.findings
        agentInsightActions = insight.actions
        agentInsightFollowUpQuestion = insight.followUpQuestion
        agentInsightQuickReplies = insight.quickReplies
        agentInsightIsLive = isLive
        agentInsightDestination = destination
    }

    private func resetAgentInsightPresentation() {
        agentInsightTitle = "等待真实数据"
        agentInsightBody =
            "连接 Apple 健康或 Google Health 后，才会根据实际指标生成建议。"
        agentInsightEvidence = ["尚未授权"]
        agentInsightFindings = []
        agentInsightActions = []
        agentInsightFollowUpQuestion = nil
        agentInsightQuickReplies = []
        agentInsightIsLive = false
        agentInsightDestination = nil
    }

    /// 对当天这条分析点赞/点踩。纯本机记录，不重新生成、不发任何请求。
    func rateAgentInsight(_ rating: AgentInsightRating) {
        guard state.agentInsight != nil else { return }
        state.rateAgentInsight(rating)
        persistState()
    }

    /// 回答「今日洞察」里的追问。模型原问题和选项只放在本机上下文卡；
    /// 真正发送的是可编辑的安全提示，而且仍要再点一次发送。
    @discardableResult
    func answerAgentInsightFollowUp(_ reply: String) -> Bool {
        guard
            let question = agentInsightFollowUpQuestion,
            !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        openCoach(with: .insightFollowUp(question: question, reply: reply))
        return true
    }

    @discardableResult
    func openAgentInsightFollowUp() -> Bool {
        guard let question = agentInsightFollowUpQuestion else { return false }
        openCoach(with: .insightFollowUp(question: question, reply: ""))
        return true
    }

    @discardableResult
    // MARK: - 自己的模型：默认全给

    /// 这套配置的指纹。换服务商、换端点、换模型都会变——授权是给某一个
    /// 收件人的，配置一变，之前那句「都给它」就不再指向同一个对象。
    static func blanketGrantFingerprint(for configuration: AIProviderConfiguration) -> String {
        "\(configuration.kind.rawValue)|\(configuration.baseURL.absoluteString)|\(configuration.model)"
    }

    private static func loadBlanketGrant(for configuration: AIProviderConfiguration) -> Bool {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: AIDefaultsKey.blanketGrant) else { return false }
        // 本机模型没有「发出去」这回事，开关无意义。
        guard configuration.kind != .local else { return false }
        // 指纹对不上说明配置换过了：默认关掉，让用户重新做一次决定。
        return defaults.string(forKey: AIDefaultsKey.blanketGrantFingerprint)
            == blanketGrantFingerprint(for: configuration)
    }

    func setBlanketGrant(_ enabled: Bool) {
        let defaults = UserDefaults.standard
        guard aiProviderConfiguration.kind != .local else {
            blanketGrantEnabled = false
            defaults.set(false, forKey: AIDefaultsKey.blanketGrant)
            return
        }
        blanketGrantEnabled = enabled
        defaults.set(enabled, forKey: AIDefaultsKey.blanketGrant)
        defaults.set(
            enabled ? Self.blanketGrantFingerprint(for: aiProviderConfiguration) : "",
            forKey: AIDefaultsKey.blanketGrantFingerprint
        )
    }

    /// 开关打开时替这次请求生成一张「全给」的授权。关着、或者用的不是自己
    /// 配的模型时返回 nil，照旧走逐次勾选那张卡。
    ///
    /// 范围仍然是「目录里有的那些」：化验报告要用户先在报告详情页打开
    /// 「允许在授权卡中选择」才会进目录，这个开关替掉的是**逐次勾选**，
    /// 不是那道逐份开关。
    func blanketGrant(for prompt: String) -> AIHealthDataGrant? {
        guard blanketGrantEnabled, aiProviderConfiguration.kind != .local else {
            return nil
        }
        let capabilities = HealthEvidencePacket.make(from: state)
            .availableAICapabilities
            .map(\.id)
        guard !capabilities.isEmpty else { return nil }
        return AIHealthDataGrant(
            recipient: aiProviderConfiguration.kind,
            prompt: prompt,
            selectedCapabilities: Set(capabilities)
        )
    }

    func saveAIConfiguration(
        kind: AIProviderKind,
        endpoint: String,
        model: String,
        apiKey: String
    ) -> Bool {
        guard kind != .gemini || ReleaseFeaturePolicy.geminiEnabled else {
            aiErrorMessage = "当前版本暂未开放 Google Gemini。"
            return false
        }
        let configuration: AIProviderConfiguration
        if kind == .local {
            configuration = .local
        } else if let validated = AIProviderConfiguration(
            kind: kind,
            endpoint: endpoint,
            model: model
        ) {
            configuration = validated
        } else {
            aiErrorMessage = L("store.ai.endpointInvalid")
            return false
        }

        do {
            let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if kind != .local, !cleanKey.isEmpty {
                try SecureLocalData.keychain.saveString(
                    cleanKey,
                    account: SecureLocalData.aiKeyAccount
                )
            }
            aiProviderConfiguration = configuration
            let defaults = UserDefaults.standard
            // 换了收件人，之前那句「都给它」就作废——重新问一次，不静默沿用。
            if blanketGrantEnabled,
                defaults.string(forKey: AIDefaultsKey.blanketGrantFingerprint)
                    != Self.blanketGrantFingerprint(for: configuration) {
                blanketGrantEnabled = false
                defaults.set(false, forKey: AIDefaultsKey.blanketGrant)
            }
            defaults.set(kind.rawValue, forKey: AIDefaultsKey.provider)
            defaults.set(endpoint, forKey: AIDefaultsKey.endpoint)
            defaults.set(model, forKey: AIDefaultsKey.model)
            defaults.removeObject(forKey: AIDefaultsKey.legacyConsent)
            aiErrorMessage = nil
            return true
        } catch {
            aiErrorMessage = error.localizedDescription
            return false
        }
    }

    func testAIConfiguration(
        kind: AIProviderKind,
        endpoint: String,
        model: String,
        apiKey: String
    ) async -> Bool {
        guard let configuration = AIProviderConfiguration(
            kind: kind,
            endpoint: endpoint,
            model: model
        ) else {
            aiErrorMessage = L("store.ai.endpointInvalid")
            return false
        }

        do {
            let effectiveKey: String?
            if configuration.requiresAPIKey {
                let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                effectiveKey = cleanKey.isEmpty
                    ? try SecureLocalData.keychain.readString(
                        account: SecureLocalData.aiKeyAccount
                    )
                    : cleanKey
            } else {
                effectiveKey = nil
            }
            try await aiService.testConnection(
                configuration: configuration,
                apiKey: effectiveKey
            )
            aiErrorMessage = nil
            return true
        } catch {
            aiErrorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func resetAIConfiguration() -> Bool {
        let keyDeleted: Bool
        do {
            try SecureLocalData.deleteAIKey()
            keyDeleted = true
        } catch {
            keyDeleted = false
        }
        let defaults = UserDefaults.standard
        blanketGrantEnabled = false
        defaults.removeObject(forKey: AIDefaultsKey.blanketGrant)
        defaults.removeObject(forKey: AIDefaultsKey.blanketGrantFingerprint)
        [
            AIDefaultsKey.endpoint,
            AIDefaultsKey.model,
            AIDefaultsKey.legacyConsent,
        ].forEach(defaults.removeObject(forKey:))
        defaults.set(AIProviderKind.local.rawValue, forKey: AIDefaultsKey.provider)
        aiProviderConfiguration = .local
        pendingAIHealthDataRequest = nil
        aiErrorMessage = keyDeleted ? nil : L("store.ai.resetKeyFailed")
        // 云端配置清掉以后，页面上不能再留着上一个服务商生成的分析。
        defaults.removeObject(forKey: AIDefaultsKey.autoDailyInsight)
        autoDailyInsightEnabled = false
        agentInsightErrorMessage = nil
        if state.agentInsight != nil {
            state.applyAgentInsight(nil)
            persistState()
            resetAgentInsightPresentation()
        }
        return keyDeleted
    }

    func clearCoachHistory() {
        pendingAIHealthDataRequest = nil
        streamingCoachMessage = nil
        coachLaunchContext = nil
        state.clearCoachMessages()
        persistState()
    }

    /// 导出的是明文 JSON。只把 `exportURL` 置空，磁盘上那一份还在——
    /// 「先导出看一眼，再删干净」是最自然的顺序，走完却仍留着一份完整副本。
    private func discardDataExport() {
        if let exportURL {
            try? FileManager.default.removeItem(at: exportURL)
        }
        exportURL = nil
    }

    /// AHDS 语义导出：aster-health-mcp 标准的 JSON，喂给参考 MCP server
    /// （ASTER_HEALTH_EXPORT）就能在 Claude Desktop 里按权限分级对话。
    /// 与整库导出不同，它只含带证据链的语义对象——这正是标准的 Level 1。
    @Published private(set) var ahdsExportURL: URL?

    func prepareAHDSExport() {
        if let ahdsExportURL {
            try? FileManager.default.removeItem(at: ahdsExportURL)
            self.ahdsExportURL = nil
        }
        guard let data = AHDSExport.exportJSON(from: state) else {
            // 缺失就是缺失：解释不了恢复分时不导出一个空壳文件。
            privacyMessage = L("store.ahds.nothingToExport")
            return
        }
        do {
            let url = FileManager.default.temporaryDirectory
                .appending(path: "aster-ahds-\(Int(Date().timeIntervalSince1970)).json")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutableURL = url
            try mutableURL.setResourceValues(values)
            ahdsExportURL = url
            privacyMessage = L("store.ahds.exportReady")
        } catch {
            privacyMessage = L("store.ahds.exportFailed")
        }
    }

    func prepareDataExport() {
        // 每导一次就多留一份明文在 tmp 里，旧的那份没人再引用得到。
        discardDataExport()
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(state)
            let url = FileManager.default.temporaryDirectory
                .appending(path: "星律-个人数据-\(Int(Date().timeIntervalSince1970)).json")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutableURL = url
            try mutableURL.setResourceValues(values)
            exportURL = url
            privacyMessage = "导出文件已生成，只会在你主动分享时离开设备。"
        } catch {
            privacyMessage = "无法生成导出文件：\(error.localizedDescription)"
        }
    }

    /// 从导出文件恢复手动录入的数据。
    ///
    /// 两种文件都吃：整库导出（上面那个方法产出的完整状态 JSON）和只含
    /// 搬运档的文件——两者字段名一致，`PortableProfile` 的解码器认得的键
    /// 挑出来，其余忽略。
    ///
    /// 只补空缺、不覆盖本机已有的值，所以选错文件也毁不掉今天刚填的东西。
    /// 恢复不了的是健康历史：那部分从来没离开过本机，只能靠 HealthKit
    /// 重新授权后自己长回来。
    func importPersonalData(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let profile = try decoder.decode(
                PortableProfile.self,
                from: try Data(contentsOf: url)
            )
            guard !profile.isEmpty else {
                privacyMessage = "这个文件里没有可以恢复的手动录入数据。"
                return
            }
            var merged = state
            let report = merged.merge(profile)
            guard !report.isEmpty else {
                privacyMessage = "文件里的记录本机都已经有了，没有改动。"
                return
            }
            merged.refreshBiologicalAge()
            state = merged
            persistState()
            privacyMessage = Self.importSummary(report)
        } catch {
            privacyMessage = "无法读取这个文件：\(error.localizedDescription)"
        }
    }

    /// 说清楚补回了什么。「导入成功」四个字没有信息量——用户需要知道
    /// 那三次体测到底回来没有。
    private static func importSummary(
        _ report: PortableProfileMergeReport
    ) -> String {
        var parts: [String] = []
        if report.bodyMeasurements > 0 {
            parts.append("\(report.bodyMeasurements) 条身体测量")
        }
        if report.functionalAgeMeasurements > 0 {
            parts.append("\(report.functionalAgeMeasurements) 次体能自测")
        }
        if report.labReports > 0 {
            parts.append("\(report.labReports) 份化验报告")
        }
        if report.moodCheckIns > 0 {
            parts.append("\(report.moodCheckIns) 条心情打卡")
        }
        if report.didFillPhenoAgeInputs {
            parts.append("化验单指标")
        }
        if report.didFillFunctionalAgeInputs {
            parts.append("体能自测值")
        }
        if parts.isEmpty {
            return "已从文件恢复个人基础信息。"
        }
        return "已补回 " + parts.joined(separator: "、") + "。"
    }

    func setICloudSyncEnabled(_ enabled: Bool) async {
        guard ReleaseFeaturePolicy.iCloudSyncEnabled else {
            iCloudSyncEnabled = false
            iCloudSyncConnection = .notRequested
            iCloudSyncMessage = "当前版本未启用 iCloud 同步。"
            UserDefaults.standard.set(false, forKey: ICloudDefaultsKey.enabled)
            return
        }
        guard !isMockAccount else { return }
        guard iCloudSyncAvailable else {
            iCloudSyncMessage = "iCloud 加密同步需要在登录了个人 iCloud 的真机上开启。"
            return
        }
        cloudSyncTask?.cancel()

        if enabled {
            iCloudSyncEnabled = true
            UserDefaults.standard.set(true, forKey: ICloudDefaultsKey.enabled)
            await syncICloudNow(showMessage: true)
            if iCloudSyncConnection == .unavailable {
                iCloudSyncEnabled = false
                UserDefaults.standard.set(false, forKey: ICloudDefaultsKey.enabled)
            }
        } else {
            iCloudSyncEnabled = false
            iCloudSyncConnection = .notRequested
            iCloudSyncMessage = "已停止自动同步；iCloud 中现有的加密副本仍会保留。"
            UserDefaults.standard.set(false, forKey: ICloudDefaultsKey.enabled)
        }
    }

    func syncICloudNow(showMessage: Bool = true) async {
        guard ReleaseFeaturePolicy.iCloudSyncEnabled else {
            iCloudSyncEnabled = false
            return
        }
        guard iCloudSyncEnabled, !isMockAccount else { return }
        iCloudSyncConnection = .connecting
        if showMessage {
            iCloudSyncMessage = "正在与个人 iCloud 加密同步…"
        }

        do {
            let outcome = try await iCloudSyncService.synchronize(
                state: state,
                localModifiedAt: stateModifiedAt,
                deviceID: syncDeviceID
            )
            let syncedAt: Date
            switch outcome {
            case let .uploaded(updatedAt):
                syncedAt = updatedAt
                stateModifiedAt = updatedAt
                iCloudHasCloudCopy = true
                if showMessage {
                    iCloudSyncMessage = "本机数据已加密同步到你的 iCloud 私有空间。"
                }
            case let .downloaded(profile, updatedAt):
                // 云端只回手输数据，并进本机而不是替换：本机的健康历史
                // 从来没上过云，整体替换会把它抹掉。
                var merged = state
                merged.merge(profile)
                merged.refreshBiologicalAge()
                try stateStore.save(merged)
                state = merged
                stateModifiedAt = updatedAt
                syncedAt = updatedAt
                iCloudHasCloudCopy = true
                if showMessage {
                    iCloudSyncMessage = "已从你的 iCloud 恢复并解密最新数据。"
                }
            case let .noChange(updatedAt):
                syncedAt = updatedAt ?? Date()
                if showMessage {
                    iCloudSyncMessage = "本机与 iCloud 已是最新状态。"
                }
            }
            iCloudSyncConnection = .connected
            iCloudLastSyncedAt = syncedAt
            UserDefaults.standard.set(syncedAt, forKey: ICloudDefaultsKey.lastSyncedAt)
            UserDefaults.standard.set(
                iCloudHasCloudCopy,
                forKey: ICloudDefaultsKey.hasCloudCopy
            )
        } catch {
            iCloudSyncConnection = .unavailable
            iCloudSyncMessage = "iCloud 同步失败：\(error.localizedDescription)"
        }
    }

    func deleteICloudCopy() async -> Bool {
        do {
            try await iCloudSyncService.deleteCloudCopy()
            cloudSyncTask?.cancel()
            iCloudSyncEnabled = false
            iCloudSyncConnection = .notRequested
            iCloudHasCloudCopy = false
            iCloudLastSyncedAt = nil
            UserDefaults.standard.set(false, forKey: ICloudDefaultsKey.hasCloudCopy)
            UserDefaults.standard.set(false, forKey: ICloudDefaultsKey.enabled)
            UserDefaults.standard.removeObject(forKey: ICloudDefaultsKey.lastSyncedAt)
            iCloudSyncMessage = "iCloud 中的加密副本和同步密钥已删除，本机数据仍保留。"
            return true
        } catch {
            iCloudSyncMessage = "无法删除 iCloud 副本：\(error.localizedDescription)"
            return false
        }
    }

    func deleteAllPersonalData() async {
        if let googleHealthService {
            try? await googleHealthService.disconnect()
        }
        await healthKitService.stopStressMonitoring()
        isStressMonitoringConfigured = false
        // 不落这一位的话，下一次刷新就把 Apple 健康重新读回来，用户眼里
        // 就是「删了又自己长回来」。系统授权仍在，所以只能靠这一位拦住。
        setAppleHealthDisconnected(true)
        appleHealthOrigins = nil
        appleTrainingLoads = []
        // 逐个 setEnabled(false) 只清得掉水/久坐/压力那几条固定 slot，
        // 简报和自适应压力各有自己的 identifier。全量清一次才不留孤儿通知。
        reminderService.removeAllScheduledAndDeliveredNotifications()
        // 天气建议缓存了一份粗定位（约 11 公里网格的经纬度）——那是本机
        // 留下的最后一处位置信息，删除数据时必须一并清掉。
        locationProvider.clearCache()
        latestWeather = nil
        var cloudDeletionMessage: String?
        var localDeletionMessage: String?
        if iCloudHasCloudCopy {
            let deleted = await deleteICloudCopy()
            if !deleted {
                cloudDeletionMessage = iCloudSyncMessage
            }
        }
        // 内存里的状态必须在删文件之前就清空。resetAIConfiguration() 清
        // agentInsight 时会顺手 persistState()，那一次写盘若发生在 delete()
        // 之后，就把刚删掉的健康记录原样写了回去，下次冷启动全部复活。
        state = AsterState.production
        resetAIConfiguration()
        // 上一行清的是 agentInsight，但 state 已经空了、它读不到旧值，
        // 于是不会去重置卡片文案——那一屏得由这里自己收拾。
        resetAgentInsightPresentation()
        discardDataExport()
        // 某一处坏文件不能拦住后面的原始信封和密钥清理。
        let deletionResults: [Result<Void, Error>] = [
            Result { try stateStore.delete() },
            Result { try rawEnvelopeStore.deleteAll() },
            Result { try SecureLocalData.deleteAllSecrets() },
        ]
        let deletionErrors = deletionResults.compactMap { result in
            if case let .failure(error) = result {
                return error.localizedDescription
            }
            return nil
        }
        stateStore = stateStore.rekeyed(
            encryptionKey: SecureLocalData.stateEncryptionKey()
        )
        if !deletionErrors.isEmpty {
            localDeletionMessage =
                "部分本机数据未能删除：" + deletionErrors.joined(separator: "；")
        }
        wellnessProfile = nil
        stressRemindersEnabled = false
        hydrationRemindersEnabled = false
        sedentaryRemindersEnabled = false
        eveningRoutineRemindersEnabled = false
        healthNudgeRemindersEnabled = false
        UserDefaults.standard.removeObject(forKey: ReminderDefaultsKey.eveningRoutine)
        UserDefaults.standard.removeObject(forKey: ReminderDefaultsKey.healthNudge)
        UserDefaults.standard.removeObject(
            forKey: ReminderDefaultsKey.preferredBedtimeMinutes
        )
        dailyBriefingEnabled = false
        dismissedHomeCards = []
        clearGoogleHealthRefreshHistory()
        // 全部提醒、简报、天气、首页偏好和 iCloud 记账位都跟着一起清。
        // 漏掉任何一条，下次启动就会把某段个人痕迹又读回来。
        let defaults = UserDefaults.standard
        [
            ReminderDefaultsKey.profile,
            ReminderDefaultsKey.stress,
            ReminderDefaultsKey.stressLastNotifiedAt,
            ReminderDefaultsKey.stressDeliveredAt,
            ReminderDefaultsKey.stressBreachedAt,
            ReminderDefaultsKey.hydration,
            ReminderDefaultsKey.sedentary,
            ReminderDefaultsKey.dailyBriefing,
            ReminderDefaultsKey.dailyBriefingDeliveredAt,
            ReminderDefaultsKey.milestonesDeliveredDay,
            ReminderDefaultsKey.milestonesDelivered,
            ReminderDefaultsKey.dismissedHomeCards,
            ReminderDefaultsKey.dismissedHomeCardsDay,
            ICloudDefaultsKey.lastSyncedAt,
            ICloudDefaultsKey.hasCloudCopy,
            ICloudDefaultsKey.deviceID,
            BreathingDefaultsKey.minutes,
        ].forEach(defaults.removeObject(forKey:))
        defaults.set(false, forKey: ICloudDefaultsKey.enabled)
        iCloudHasCloudCopy = false
        iCloudLastSyncedAt = nil
        iCloudSyncEnabled = false
        iCloudSyncConnection = .notRequested
        healthConnection = .notRequested
        calendarConnection = .notRequested
        googleHealthConnection = googleHealthService == nil ? .unavailable : .notRequested
        // Apple 健康和日历的系统授权 iOS 不让 App 撤销，只能停止读取。
        // 把这半步说出来，用户才知道剩下那半步在哪里做。
        let systemPermissionNote =
            "Apple 健康与日历的系统授权需要你到「设置」和「健康」App 中自行关闭。"
        if let localDeletionMessage {
            privacyMessage = localDeletionMessage
                + (cloudDeletionMessage.map { "；\($0)" } ?? "")
                + systemPermissionNote
        } else if let cloudDeletionMessage {
            privacyMessage = "本机数据已删除；\(cloudDeletionMessage)\(systemPermissionNote)"
        } else {
            privacyMessage =
                "本机健康记录、iCloud 加密副本、AI 对话、API Key 与连接会话已删除，"
                + "并已停止读取 Apple 健康。\(systemPermissionNote)"
        }
    }

    /// 设备端识别。认出来就写进草稿；一个食物类别都没命中时抛错，由调用方
    /// 说明白，而不是编一条「餐食 500 kcal」——那条假记录一保存就进了当天的
    /// 热量汇总。
    private func analyzeMealOnDevice(imageData: Data) async throws {
        let response = try await localMealAnalyzer.analyzeMeal(jpegData: imageData)
        applyMealAnalysis(response)
        mealAnalysisMessage = L("store.meal.analyzedOnDevice")
    }

    private func applyMealAnalysis(_ response: MealAnalysisResponse) {
        state.currentMeal = response.mealDraft
        persistState()
    }

    private func updateReminderPreference(
        _ kind: WellnessReminderKind,
        enabled: Bool
    ) {
        switch kind {
        case .stress:
            stressRemindersEnabled = enabled
            UserDefaults.standard.set(enabled, forKey: ReminderDefaultsKey.stress)
        case .hydration:
            hydrationRemindersEnabled = enabled
            UserDefaults.standard.set(enabled, forKey: ReminderDefaultsKey.hydration)
        case .dailyBriefing:
            // 简报走 setDailyBriefing 自己那条路：它除了通知开关，
            // 还要管天气和定位缓存。
            dailyBriefingEnabled = enabled
            UserDefaults.standard.set(
                enabled,
                forKey: ReminderDefaultsKey.dailyBriefing
            )
        case .milestone:
            // 没有自己的偏好项，跟着「自动分析」走。
            break
        case .sedentary:
            sedentaryRemindersEnabled = enabled
            UserDefaults.standard.set(enabled, forKey: ReminderDefaultsKey.sedentary)
        case .eveningRoutine:
            eveningRoutineRemindersEnabled = enabled
            UserDefaults.standard.set(enabled, forKey: ReminderDefaultsKey.eveningRoutine)
        case .healthNudge:
            healthNudgeRemindersEnabled = enabled
            UserDefaults.standard.set(enabled, forKey: ReminderDefaultsKey.healthNudge)
        }
    }

    private func evaluateStressReminderIfNeeded(now: Date = Date()) async {
        guard !isMockAccount else { return }
        let assessment = DailyLoadEstimator.assess(
            history: state.healthHistory,
            today: now
        )
        let lastNotifiedAt = UserDefaults.standard.object(
            forKey: ReminderDefaultsKey.stressLastNotifiedAt
        ) as? Date
        guard AdaptiveStressReminderPolicy.shouldNotify(
            assessment: assessment,
            isEnabled: stressRemindersEnabled,
            lastNotifiedAt: lastNotifiedAt,
            now: now
        ) else {
            return
        }
        await sendStressReminder(
            title: "今天的压力与恢复值得留意",
            body: "HRV 或静息心率偏离了你的近期基线。今天可以降低强度，并结合体感决定是否休息。",
            now: now
        )
    }

    /// 一次同步进来之后，看看今天有没有跨过自己的某条基线。
    ///
    /// 判定全在本机做，跨过了才去动那条洞察——这样云端调用跟着「今天真的
    /// 发生了什么」走，而不是跟着同步频率走。判定用的也正是要发给模型的
    /// 那份输入，所以推送里的数字和洞察里的数字必然是同一批。
    func evaluateMilestoneInsightIfNeeded(now: Date = Date()) async {
        guard !isMockAccount, autoDailyInsightEnabled else { return }

        let input = AgentInsightInput.make(
            from: state,
            weather: latestWeather,
            at: now
        )
        guard let milestone = MilestonePolicy.nextToDeliver(
            candidates: MilestonePolicy.detect(input: input),
            deliveredToday: milestonesDeliveredToday(now: now)
        ) else {
            return
        }
        guard let body = milestone.body(input: input) else { return }

        // 先把洞察刷新一次再发通知，而且带上这个节点：`ReminderCopyComposer`
        // 只认当天的快照，顺序反了这条推送就永远只带本机文案；不带节点的话
        // 用户点开推送看到的会是一段和推送无关的当天概况。
        await refreshAgentInsight(force: true, now: now, milestone: milestone)

        let copy = ReminderCopyComposer.compose(
            title: milestone.title(),
            body: body,
            insight: state.agentInsight,
            isAutoInsightEnabled: autoDailyInsightEnabled,
            now: now
        )
        guard (try? await reminderService.scheduleMilestone(
            milestone,
            title: copy.title,
            body: copy.body,
            origin: copy.origin,
            providerLabel: copy.providerLabel
        )) == true else {
            return
        }
        recordMilestoneDelivery(milestone, now: now)
        recordDeliveredReminder(
            DeliveredReminder(
                requestIdentifier: reminderService.milestoneRequestIdentifier(
                    for: milestone
                ),
                kind: .milestone,
                title: copy.title,
                body: copy.body,
                deliveredAt: now,
                origin: copy.origin,
                providerLabel: copy.providerLabel
            ),
            now: now
        )
    }

    /// 今天已经推过的节点。跨过零点自动作废——存的日期不是今天就当空。
    private func milestonesDeliveredToday(now: Date) -> [HealthMilestone] {
        let defaults = UserDefaults.standard
        guard
            let day = defaults.object(
                forKey: ReminderDefaultsKey.milestonesDeliveredDay
            ) as? Date,
            Calendar.autoupdatingCurrent.isDate(day, inSameDayAs: now)
        else {
            return []
        }
        let raw = defaults.stringArray(
            forKey: ReminderDefaultsKey.milestonesDelivered
        ) ?? []
        return raw.compactMap(HealthMilestone.init(rawValue:))
    }

    private func recordMilestoneDelivery(
        _ milestone: HealthMilestone,
        now: Date
    ) {
        let defaults = UserDefaults.standard
        let delivered = milestonesDeliveredToday(now: now) + [milestone]
        defaults.set(now, forKey: ReminderDefaultsKey.milestonesDeliveredDay)
        defaults.set(
            delivered.map(\.rawValue),
            forKey: ReminderDefaultsKey.milestonesDelivered
        )
    }

    /// 发一条压力提醒，并把真正发出去的那段文字留在首页的提醒记录里。
    ///
    /// 文案先过 `ReminderCopyComposer`：本机测出来的那句永远保留，
    /// 只有当天真的跑过一次 AI 分析时，才在后面补一句行动建议。
    /// 模型不可用、开关没开、分析是昨天的，这条提醒照发，只是纯本机文案。
    private func sendStressReminder(
        title: String,
        body: String,
        now: Date
    ) async {
        let copy = ReminderCopyComposer.compose(
            title: title,
            body: body,
            insight: state.agentInsight,
            isAutoInsightEnabled: autoDailyInsightEnabled,
            now: now
        )
        guard (try? await reminderService.scheduleAdaptiveStressReminder(
            title: copy.title,
            body: copy.body,
            origin: copy.origin,
            providerLabel: copy.providerLabel
        )) == true else {
            return
        }
        recordStressReminderDelivery(at: now)
        recordDeliveredReminder(
            DeliveredReminder(
                requestIdentifier: reminderService.adaptiveStressRequestIdentifier,
                kind: .stress,
                title: copy.title,
                body: copy.body,
                deliveredAt: now,
                origin: copy.origin,
                providerLabel: copy.providerLabel
            ),
            now: now
        )
    }

    func configureAdaptiveStressMonitoringIfNeeded() async {
        // 压力提醒是靠 HealthKit 的后台投递活着的。断开之后还留着它，
        // 等于「已停止读取」下面挂着一条一直在读心率的后台查询。
        guard !isMockAccount, stressRemindersEnabled, !appleHealthDisconnected else {
            if isStressMonitoringConfigured {
                await healthKitService.stopStressMonitoring()
                isStressMonitoringConfigured = false
            }
            return
        }

        guard !isStressMonitoringConfigured else {
            await evaluateAcuteStressReminderIfNeeded()
            return
        }

        do {
            try await healthKitService.startStressMonitoring { [weak self] in
                await self?.evaluateAcuteStressReminderIfNeeded()
            }
            isStressMonitoringConfigured = true
            await evaluateAcuteStressReminderIfNeeded()
        } catch {
            isStressMonitoringConfigured = false
        }
    }

    private func evaluateAcuteStressReminderIfNeeded(now: Date = Date()) async {
        guard !isMockAccount, stressRemindersEnabled, !appleHealthDisconnected else {
            return
        }
        guard let signal = try? await healthKitService.fetchAcuteStressSignal(now: now) else {
            return
        }
        let assessment = AcuteStressReminderPolicy.assess(
            signal: signal,
            history: state.healthHistory,
            isEnabled: stressRemindersEnabled,
            deliveredAt: stressReminderDeliveryHistory,
            breachedAt: stressBreachHistory,
            now: now
        )
        if let breachObservedAt = assessment.breachObservedAt {
            recordStressBreach(at: breachObservedAt)
        }
        guard assessment.shouldNotify else { return }
        await sendStressReminder(
            title: assessment.title,
            body: assessment.body,
            now: now
        )
    }

    // MARK: - 提醒记录

    /// 首页铃铛背后的列表：最近发出去的提醒，新的在前。
    var reminderHistory: [DeliveredReminder] {
        state.reminderInbox.entries
    }

    var unreadReminderCount: Int {
        state.reminderInbox.unreadCount
    }

    var hasAnyReminderEnabled: Bool {
        stressRemindersEnabled || hydrationRemindersEnabled || sedentaryRemindersEnabled
            || eveningRoutineRemindersEnabled || healthNudgeRemindersEnabled
    }

    /// 把系统通知中心里还留着的提醒补进本机记录。
    ///
    /// 喝水和久坐提醒响的时候 App 通常没在运行，只有回到前台才补得上；
    /// 用户如果已经在通知中心清掉了，这里就读不到——列表因此只声称是
    /// 「最近的提醒」，不声称是完整历史。
    func syncDeliveredReminders(now: Date = Date()) async {
        guard !isMockAccount else { return }
        let delivered = await reminderService.deliveredReminders()
        guard !delivered.isEmpty else { return }
        var didChange = false
        for reminder in delivered.sorted(by: { $0.deliveredAt < $1.deliveredAt }) {
            didChange = state.recordDeliveredReminder(reminder, now: now) || didChange
        }
        if didChange {
            persistState()
        }
    }

    /// 打开列表就等于看过了。
    func markRemindersRead(at date: Date = Date()) {
        guard state.markRemindersRead(at: date) else { return }
        persistState()
    }

    /// 让通知能把用户送到该去的那一屏。在 App 启动时装一次即可。
    func configureReminderRouting() {
        guard reminderRouter == nil else { return }
        let router = WellnessReminderNotificationRouter { [weak self] kind, destination in
            self?.handleReminderTap(kind: kind, destination: destination)
        }
        reminderRouter = router
        reminderService.installRouter(router)
    }

    private func handleReminderTap(
        kind: WellnessReminderKind,
        destination: WellnessReminderDestination,
        now: Date = Date()
    ) {
        selectedTab = .home
        pendingReminderDestination = destination
        // 点开的是哪条就标记哪条，别顺手把没看过的其它提醒也标成已读。
        if state.markLatestReminderRead(kind: kind, at: now) {
            persistState()
        }
        Task { [weak self] in
            await self?.syncDeliveredReminders()
        }
    }

    private func recordDeliveredReminder(
        _ reminder: DeliveredReminder,
        now: Date = Date()
    ) {
        guard state.recordDeliveredReminder(reminder, now: now) else { return }
        persistState()
    }

    private var stressReminderDeliveryHistory: [Date] {
        UserDefaults.standard.array(forKey: ReminderDefaultsKey.stressDeliveredAt)?
            .compactMap { $0 as? Date } ?? []
    }

    /// 已记录的 HRV 越界样本时间。急性提醒要求连续两次越界才发。
    private var stressBreachHistory: [Date] {
        UserDefaults.standard.array(forKey: ReminderDefaultsKey.stressBreachedAt)?
            .compactMap { $0 as? Date } ?? []
    }

    private func recordStressBreach(at date: Date) {
        var history = stressBreachHistory
        guard !history.contains(date) else { return }
        // 只保留 1 小时，比策略里 45 分钟的确认窗口略长即可；
        // 留更久没有意义，还会让「连续」名不副实。
        let retentionStart = date.addingTimeInterval(-60 * 60)
        history = (history + [date])
            .filter { $0 >= retentionStart }
            .sorted()
        UserDefaults.standard.set(history, forKey: ReminderDefaultsKey.stressBreachedAt)
    }

    private func recordStressReminderDelivery(at date: Date) {
        let retentionStart = Calendar.autoupdatingCurrent.date(
            byAdding: .day,
            value: -2,
            to: date
        ) ?? date
        let history = (stressReminderDeliveryHistory + [date])
            .filter { $0 >= retentionStart }
            .sorted()
        UserDefaults.standard.set(history, forKey: ReminderDefaultsKey.stressDeliveredAt)
        UserDefaults.standard.set(date, forKey: ReminderDefaultsKey.stressLastNotifiedAt)
    }

    private func recordGoogleHealthAttempt(at date: Date) {
        googleHealthLastAttemptAt = date
        UserDefaults.standard.set(
            date,
            forKey: GoogleHealthDefaultsKey.lastAttemptAt
        )
    }

    private func recordGoogleHealthSuccess(at date: Date) {
        googleHealthLastSuccessfulRefreshAt = date
        googleHealthLastAttemptAt = date
        UserDefaults.standard.set(
            date,
            forKey: GoogleHealthDefaultsKey.lastSuccessfulRefreshAt
        )
        UserDefaults.standard.set(
            date,
            forKey: GoogleHealthDefaultsKey.lastAttemptAt
        )
    }

    private func clearGoogleHealthRefreshHistory() {
        googleHealthLastSuccessfulRefreshAt = nil
        googleHealthLastAttemptAt = nil
        UserDefaults.standard.removeObject(
            forKey: GoogleHealthDefaultsKey.lastSuccessfulRefreshAt
        )
        UserDefaults.standard.removeObject(
            forKey: GoogleHealthDefaultsKey.lastAttemptAt
        )
    }

    /// 恢复分公式升级后重算存量记录。版本 1 引入个人基线，版本 2 修正
    /// RMSSD 在没有同口径个人基线时误用 SDNN 固定区间的问题。
    ///
    /// 写成 `static`：它要在 `init` 里、所有存储属性都还没初始化完的时候跑，
    /// 那时候碰不了 `self`。
    /// 版本驱动重放：陈旧与否问每条记录自己的 `recoveryAlgorithmVersion`，
    /// 不再靠一个"这台设备迁移过没有"的全局开关。
    ///
    /// 换掉那个开关是因为它只覆盖得住本机升级这一种情况：iCloud 同步进来的
    /// 旧记录、从备份恢复的旧记录，在开关已经置位之后就永远没人再看它们一眼。
    private static func migrateRecoveryScoresIfNeeded(
        _ state: inout AsterState,
        store: AsterStateFileStore
    ) {
        if state.recomputeRecoveryScores() > 0 {
            try? store.save(state)
        }
    }

    private func persistState() {
        guard !isMockAccount else {
            return
        }
        do {
            try stateStore.save(state)
            stateModifiedAt = Date()
            scheduleICloudSync()
        } catch {
            integrationMessage = "本地数据暂时无法写入，请确认设备存储空间。"
        }
    }

    private func saveState(_ nextState: AsterState) throws {
        try stateStore.save(nextState)
        state = nextState
        stateModifiedAt = Date()
        scheduleICloudSync()
    }

    private func scheduleICloudSync() {
        guard iCloudSyncEnabled, !isMockAccount else { return }
        cloudSyncTask?.cancel()
        cloudSyncTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await self?.syncICloudNow(showMessage: false)
        }
    }

    private static func loadSyncDeviceID() -> String {
        if let existing = UserDefaults.standard.string(forKey: ICloudDefaultsKey.deviceID) {
            return existing
        }
        let value = UUID().uuidString.lowercased()
        UserDefaults.standard.set(value, forKey: ICloudDefaultsKey.deviceID)
        return value
    }

    private static func loadAIConfiguration() -> AIProviderConfiguration {
        let defaults = UserDefaults.standard
        guard let rawKind = defaults.string(forKey: AIDefaultsKey.provider) else {
            return .local
        }
        guard
            let kind = AIProviderKind(rawValue: rawKind),
            kind != .local,
            let endpoint = defaults.string(forKey: AIDefaultsKey.endpoint),
            let model = defaults.string(forKey: AIDefaultsKey.model)
        else {
            return .local
        }
        guard let configuration = AIProviderConfiguration(
            kind: kind,
            endpoint: endpoint,
            model: model
        ) else {
            return .local
        }
        if kind == .gemini && !ReleaseFeaturePolicy.geminiEnabled {
            return .local
        }
        return configuration
    }
}
