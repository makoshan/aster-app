# Aster feature map

**这份文件的用途**：让 agent 在模拟器里**不用瞎点**就能找到任何功能。
没有它，agent 拿到一句"右边那个页面卡住了"只能到处 grep，浪费大量时间还找不对。

**核实日期**：2026-09-12（来源：`ContentView.swift`、`AppStore.swift`、`AsterUITests/CoachStreamingUITests.swift`）
**维护铁律**：改了导航或新增屏幕，同步改这里。过期的地图比没有地图更坏。

---

## 根导航

5 个根 tab，各自包在独立 `NavigationStack` 里（定义在 `ContentView.swift`）。

Tab 枚举在 `AppStore.swift` 的 `enum Tab`，无障碍标识统一是 **`rootTab_<case>`**（`ContentView.swift:190`，字符串插值生成）。

| Tab | 选择器 | 根视图 | 所在文件 |
|---|---|---|---|
| 首页 | `rootTab_home` | `HomeView` | `HomeView.swift` |
| 时间线 | `rootTab_timeline` | `TimelineView` | `TimelineView.swift` |
| 运动 | `rootTab_workout` | `WorkoutHubView` | `WorkoutHubView.swift` |
| 教练 | `rootTab_coach` | `CoachView` | `CoachView.swift` |
| 我的 | `rootTab_profile` | `ProfileView` | **`IntegrationSettingsView.swift`**（注意：不在同名文件里） |

**tab 栏可被隐藏**：某些全屏场景（如 `BreathingSessionView`）调用 `.hidesRootTabBar()`，此时底部 tab 栏消失。
→ 如果你发现点不到 tab，先确认当前是不是处在这类全屏场景，需要先退出。

## 首启会挡路的两个 sheet

冷启动后可能先弹出这两个，**不处理掉就够不到主界面**（`ContentView.swift:101-105`）：

| Sheet | 触发状态 | 说明 |
|---|---|---|
| `DataSourceChoiceView` | `showDataSourceChoice` | 选数据来源 |
| 首启引导 | `showFirstRunIntro` | 包在 `NavigationStack` 里 |

→ 自动化脚本靠**卸载重装**回到确定的首启状态（见 `Aster/scripts/run_coach_e2e.sh`）。

## 已埋点的路径：Coach 流式回复

全 app 目前**只有这条**有完整稳定选择器，是其他屏幕该抄的样板：

| 元素 | 选择器 | 类型 |
|---|---|---|
| 进入教练 tab | `rootTab_coach` | button |
| 输入框 | `coachPromptField` | textField |
| 发送 | `coachSendButton` | button |
| 流式气泡 | `coachStreamingBubble` | otherElement |
| 助手回复气泡 | `coachAssistantBubble` | otherElement |
| 思考中指示 | `coachThinkingIndicator` | otherElement |
| 错误横幅 | `coachErrorBanner` | otherElement |

自动化入口：`Aster/scripts/run_coach_e2e.sh`
测试：`AsterUITests/CoachStreamingUITests/testCoachStreamsAReplyAfterSendingAPrompt`

## 其他已知选择器

| 选择器 | 位置 |
|---|---|
| `history-window-picker` | 历史区间选择 |
| `homeRestoreDismissedCards` | 首页恢复已关闭的卡片 |

## 屏幕清单（按功能分组）

app 层共 41 个 Swift 文件（`Aster/Aster/*.swift`），其中屏幕/表单类：

**健康数据**：`BiomarkerDetailView`、`HealthDetailViews`、`MetricInfoViews`、`LabReportImportView`
**记录输入**：`MealLogView`、`ManualEventSheet`、`MoodCheckInSheet`、`PersonalBasicsSheet`、`CameraPicker`
**运动**：`WorkoutHubView`、`BreathingSessionView`
**设备**：`BandDeviceView`、`DataSourceChoiceView`
**AI / 教练**：`CoachView`、`AISettingsView`、`InsightsView`
**设置 / 集成**：`IntegrationSettingsView`（含 `ProfileView`）、`ReminderInboxView`

服务层（非屏幕，排查时可能要看）：`AsterAPIClient`、`AIProviderService`、`GoogleHealthService`、`CenewBandService`、`BluetoothHeartRateService`、`ICloudSyncService`、`WorkoutTrackingService`、`VisionMealAnalyzer`、`WeatherService`、`SystemDataServices`、`SecureLocalData`、`MiniPiCoordinator`、`MiniPiProviderAdapter`。

## 最大的缺口

**除 Coach 外，其他屏幕几乎没有无障碍标识。** 走查只能靠无障碍树里的可见文案定位，
而这个 app 有中英双语（`zh-Hans.lproj` / `en.lproj`），**一换语言定位就全崩**。

→ 约定：**你验证到哪个屏幕，就顺手给它补上 `.accessibilityIdentifier("…")`**，命名抄 Coach 那套
（`<屏幕>Xxx`，小驼峰）。补一个少一个，别指望某天专门抽时间补完。
