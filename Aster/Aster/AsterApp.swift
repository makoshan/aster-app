import BackgroundTasks
import SwiftUI
import UIKit

@main
struct AsterApp: App {
    nonisolated private static let googleHealthRefreshTaskIdentifier =
        "org.example.aster.google-health-refresh"

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("pulse.appearance.darkMode") private var darkModeEnabled = false
    @StateObject private var store: AppStore

    /// 顺序有意义：`AppStore` 一构造就去钥匙串里读上次的授权，所以残留清理
    /// 必须先跑完。写成显式 init 而不是属性默认值，就是为了锁住这个顺序。
    init() {
        FreshInstallKeychainCleanup.purgeIfFreshInstall()
        _store = StateObject(wrappedValue: AppStore())
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .localizedRoot()
                .preferredColorScheme(darkModeEnabled ? .dark : nil)
                // id 只认「是否在后台」，不认 .active/.inactive 的来回切换：
                // 下拉通知中心、进 App 切换器、来电横幅都会短暂变 .inactive，
                // 按 scenePhase 本身做 id 会把正在跑的刷新一并取消掉。
                .task(id: scenePhase == .background) {
                    // 代理要先装上，点开通知才落得到对应的那一屏。
                    store.configureReminderRouting()
                    await store.configureAdaptiveStressMonitoringIfNeeded()
                    guard scenePhase != .background else { return }
                    // Mini-Pi：记一次「打开 App」，规则层按自然日去重。
                    store.recordAgentSessionStart()
                    // 定时提醒响的时候 App 多半没在运行，回到前台补记一次。
                    await store.syncDeliveredReminders()
                    await store.refreshProductionDataOnLaunch()
                    #if DEBUG
                    let arguments = ProcessInfo.processInfo.arguments
                    if
                        arguments.contains("--analyze-bundled-meal"),
                        store.mealAnalysisMessage == nil,
                        let image = UIImage(named: "SalmonMeal"),
                        let data = image.boundedJPEGData()
                    {
                        await store.analyzeMeal(imageData: data)
                    }
                    #endif

                    await store.refreshGoogleHealthIfDue()
                    // 回到前台就检查一次每日分析：开关没开或数据没变时
                    // 这一步不会发起任何网络请求。
                    await store.refreshAgentInsightIfDue()
                    await store.evaluateMilestoneInsightIfNeeded()
                    await store.deliverDailyBriefingIfDue()
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(60))
                        guard !Task.isCancelled else { return }
                        // 这一轮真的同步到了新数据才往下走。开着 App 坐一小时
                        // 的人，中途拿到的新读数不该等到下次冷启动才被看见。
                        guard await store.refreshGoogleHealthIfDue() else { continue }
                        await store.refreshAgentInsightIfDue()
                        await store.evaluateMilestoneInsightIfNeeded()
                    }
                }
                .onChange(of: scenePhase) { _, nextPhase in
                    if nextPhase == .background {
                        Self.scheduleGoogleHealthRefresh()
                    }
                }
        }
        .backgroundTask(
            .appRefresh(Self.googleHealthRefreshTaskIdentifier)
        ) {
            Self.scheduleGoogleHealthRefresh()
            await store.refreshGoogleHealthIfDue()
            // 后台唤醒是每日简报唯一有机会「不用打开 App 就送达」的
            // 时机。系统给不给这次唤醒由它决定，这里只负责给了就用。
            await store.refreshAgentInsightIfDue()
            await store.evaluateMilestoneInsightIfNeeded()
            await store.deliverDailyBriefingIfDue()
        }
    }

    nonisolated private static func scheduleGoogleHealthRefresh() {
        BGTaskScheduler.shared.cancel(
            taskRequestWithIdentifier: googleHealthRefreshTaskIdentifier
        )
        let request = BGAppRefreshTaskRequest(
            identifier: googleHealthRefreshTaskIdentifier
        )
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            #if DEBUG
            print("Google Health background refresh scheduling failed: \(error)")
            #endif
        }
    }
}
