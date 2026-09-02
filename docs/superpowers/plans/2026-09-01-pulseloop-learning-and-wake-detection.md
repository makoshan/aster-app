# PulseLoop 学习迁移与保守起床证据 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在不伪造原始 IMU、实时性或“已经离床”结论的前提下，把 PulseLoop 中适合 Aster 的可穿戴工程经验落地：保留 F618 明确的睡眠结束标记、用后续活动作佐证、提高连接内同步新鲜度，并补齐来源/隐私/真机验收；原始 IMU 走独立的厂商 SDK 或 Colmi R02 实验轨。

**Architecture:** 保留 Aster 现有的 `CenewBandProtocol` / `CenewBandRecords` / 加密 `AsterState` / `CenewBandService` 四层边界。P0 只新增纯值类型和纯策略，让解码层保留证据、状态层幂等合并、服务层调度连接内刷新、视图层显示诚实文案；不引入 SwiftData、PulseLoop Coach、品牌资源或新第三方包。只有第二个戒指协议正式进入产品范围时，才抽取通用 `WearableDriver`。

**Tech Stack:** Swift 6.2, Swift Testing, SwiftUI, CoreBluetooth, HealthKit（仅可选交叉证据）, Aster 本地加密 JSON 状态；上游参考 PulseLoopiOS `89024c8847609d7a25103804fa2361eff0f0a5d6`（CC BY 4.0）。

---

## 范围和交付门槛

### P0 交付

- 保存“睡眠会话为何结束”，只把固件 type 4 标为 `wakeMarker`。
- 生成两个用户可见事实：`sleepEnded` 和 `activityAfterSleep`。
- 戒指已连接且服务活跃时，每 30 分钟最多刷新一次历史；回到管理页时按同一策略补刷。
- 页面显示来源、同步时间和数据新鲜度，不使用“实时”“已离床”措辞。
- 完整的纯逻辑测试、现有 Cenew 定向回归、模拟器构建和真机清单。

### P1 交付

- 测量稳定窗口、连接恢复、隐私诊断、电量提醒分别评估和实现；每项独立提交。
- Apple Health 睡眠/活动只能作为另一来源的交叉证据，不覆盖戒指事实。

### 明确不做

- 不把 F618 的内部加速度计写成可读取的原始 IMU。
- 不用手部运动、步数或睡眠结束标记宣称“确定离床”。
- 不把原始 BLE hex、设备 UUID、健康记录、APK、反编译代码或闭源 SDK 二进制提交到公开仓库。
- 不迁移 PulseLoop 的 SwiftData、Coach、Views、DesignSystem、Strava 或 OpenFoodFacts。
- 不给未知硬件版本刷 Colmi 或 F618 固件。

## Task 1: 保留明确的睡眠结束原因

**Files:**

- Modify: `AsterCore/Sources/AsterCore/CenewBandRecords.swift`
- Modify: `AsterCore/Tests/AsterCoreTests/CenewBandRecordDecoderTests.swift`
- Modify: `AsterCore/Tests/AsterCoreTests/CenewBandStateTests.swift`

- [x] **Step 1: 写失败测试，区分固件 wake 与流边界**

在 `CenewBandRecordDecoderTests` 增加：

```swift
@Test("only firmware type 4 marks an explicit wake")
func explicitWakeTermination() throws {
    let explicit = try #require(
        decoder.decode(
            envelope(
                CenewDataType.sleep,
                sleepPayload(pages: [(3, [(1, base), (2, base + 300), (4, base + 900)])])
            )
        ).first?.sleepSession
    )
    #expect(explicit.termination == .wakeMarker)

    let truncated = try #require(
        decoder.decode(
            envelope(
                CenewDataType.sleep,
                sleepPayload(pages: [(2, [(1, base), (2, base + 300)])])
            )
        ).first?.sleepSession
    )
    #expect(truncated.termination == .streamBoundary)
}
```

在 `CenewBandStateTests.persistenceCompatibility()` 里增加一个缺少
`termination` 字段的旧睡眠会话 JSON，断言可解码且结果为 `nil`，锁住旧加密档案兼容。

- [x] **Step 2: 运行测试并确认按预期失败**

Run:

```bash
swift test --package-path AsterCore --filter CenewBandRecordDecoderTests
```

Expected: FAIL，`CenewSleepTermination` 或 `termination` 尚未定义。

- [x] **Step 3: 实现最小证据字段**

在 `CenewBandRecords.swift` 增加：

```swift
public enum CenewSleepTermination: String, Codable, Equatable, Sendable {
    case wakeMarker
    case streamBoundary
}
```

给 `CenewSleepSession` 增加可选字段，默认 `nil` 以兼容已有调用和旧档案：

```swift
public let termination: CenewSleepTermination?

public init(
    startedAt: Date,
    endedAt: Date,
    segments: [CenewSleepSegment],
    termination: CenewSleepTermination? = nil
) {
    self.startedAt = startedAt
    self.endedAt = max(startedAt, endedAt)
    self.segments = segments
    self.termination = termination
}
```

把 `decodeSleep` 内部的 `flush()` 改成 `flush(_ termination:)`。遇到 type 4
调用 `flush(.wakeMarker)`；遇到新的 type 1 或输入结尾调用
`flush(.streamBoundary)`。不要从 `endedAt` 反推原因。

- [x] **Step 4: 运行定向测试**

Run:

```bash
swift test --package-path AsterCore --filter CenewBandRecordDecoderTests
swift test --package-path AsterCore --filter CenewBandStateTests
```

Expected: 两组均 PASS；旧状态仍能解码。

- [x] **Step 5: 提交**

```bash
git add AsterCore/Sources/AsterCore/CenewBandRecords.swift AsterCore/Tests/AsterCoreTests/CenewBandRecordDecoderTests.swift AsterCore/Tests/AsterCoreTests/CenewBandStateTests.swift
git commit -m "feat: preserve LuckRing sleep termination evidence"
```

## Task 2: 生成保守的起床证据，不生成离床结论

**Files:**

- Create: `AsterCore/Sources/AsterCore/CenewWakeEvidence.swift`
- Create: `AsterCore/Tests/AsterCoreTests/CenewWakeEvidenceTests.swift`

- [x] **Step 1: 写证据规则测试**

覆盖以下四种情况：

1. `wakeMarker` 会话得到 `.sleepEnded`；
2. `streamBoundary` 或旧档案 `nil` 不生成证据；
3. 结束后 90 分钟内、开始时间不早于 `endedAt` 的非零活动桶升级为
   `.activityAfterSleep`；
4. 结束前、零步数或 90 分钟后的桶不升级。

核心断言：

```swift
#expect(evidence.level == .activityAfterSleep)
#expect(evidence.occurredAt == session.endedAt)
#expect(evidence.corroboratedAt == activity.startedAt)
#expect(evidence.isFresh(at: session.endedAt.addingTimeInterval(2 * 60 * 60)))
#expect(!evidence.isFresh(at: session.endedAt.addingTimeInterval(2 * 60 * 60 + 1)))
```

- [x] **Step 2: 运行测试并确认失败**

```bash
swift test --package-path AsterCore --filter CenewWakeEvidenceTests
```

Expected: FAIL，目标类型尚未定义。

- [x] **Step 3: 实现纯值类型和解析器**

使用以下公开形状：

```swift
public enum CenewWakeEvidenceLevel: String, Codable, Equatable, Sendable {
    case sleepEnded
    case activityAfterSleep
}

public struct CenewWakeEvidence: Codable, Equatable, Sendable {
    public let occurredAt: Date
    public let corroboratedAt: Date?
    public let level: CenewWakeEvidenceLevel
    public let source: String

    public func isFresh(
        at now: Date,
        maximumAge: TimeInterval = 2 * 60 * 60
    ) -> Bool {
        now >= occurredAt && now.timeIntervalSince(occurredAt) <= maximumAge
    }
}

public enum CenewWakeEvidenceResolver {
    public static func latest(
        sessions: [CenewSleepSession],
        activity: [CenewActivityBucket],
        now: Date,
        corroborationWindow: TimeInterval = 90 * 60
    ) -> CenewWakeEvidence?
}
```

解析器只选择 `termination == .wakeMarker`、`endedAt <= now` 的最近会话。活动
佐证必须 `steps > 0` 且 `startedAt` 位于 `[endedAt, endedAt + 90min]`。`source`
固定使用 `CenewBandSnapshot.sourceName`。不要增加 `outOfBed`、`standing` 或
`confirmedAwake` 枚举值。

- [x] **Step 4: 运行测试**

```bash
swift test --package-path AsterCore --filter CenewWakeEvidenceTests
```

Expected: PASS。

- [x] **Step 5: 提交**

```bash
git add AsterCore/Sources/AsterCore/CenewWakeEvidence.swift AsterCore/Tests/AsterCoreTests/CenewWakeEvidenceTests.swift
git commit -m "feat: derive conservative LuckRing wake evidence"
```

## Task 3: 增加可测试的 30 分钟连接内刷新策略

**Files:**

- Create: `AsterCore/Sources/AsterCore/CenewHistoryRefreshPolicy.swift`
- Create: `AsterCore/Tests/AsterCoreTests/CenewHistoryRefreshPolicyTests.swift`
- Modify: `Aster/Aster/CenewBandService.swift`

- [x] **Step 1: 写纯策略测试**

测试连接、同步/测量互斥、首次刷新、29:59 不刷新、30:00 刷新和未来时间戳防御。

```swift
#expect(CenewHistoryRefreshPolicy.shouldRefresh(
    interaction: .init(phase: .connected),
    lastCompletedAt: now.addingTimeInterval(-30 * 60),
    now: now
))
```

- [x] **Step 2: 运行测试并确认失败**

```bash
swift test --package-path AsterCore --filter CenewHistoryRefreshPolicyTests
```

Expected: FAIL，刷新策略尚未定义。

- [x] **Step 3: 实现纯策略**

```swift
public enum CenewHistoryRefreshPolicy {
    public static let interval: TimeInterval = 30 * 60

    public static func shouldRefresh(
        interaction: CenewBandInteractionState,
        lastCompletedAt: Date?,
        now: Date = Date()
    ) -> Bool {
        guard interaction.canSync else { return false }
        guard let lastCompletedAt else { return true }
        let age = now.timeIntervalSince(lastCompletedAt)
        return age >= interval && age >= 0
    }
}
```

- [x] **Step 4: 接入服务生命周期**

在 `CenewBandService` 增加：

```swift
private var periodicRefreshTask: Task<Void, Never>?
private var lastHistoryCompletedAt: Date?

func refreshHistoryIfDue(now: Date = Date()) {
    guard CenewHistoryRefreshPolicy.shouldRefresh(
        interaction: interactionState,
        lastCompletedAt: lastHistoryCompletedAt,
        now: now
    ) else { return }
    syncHistory()
}
```

在 `.completed` 时设置 `lastHistoryCompletedAt = Date()`；连接协议启动后启动一个
30 分钟循环，只调用 `refreshHistoryIfDue()`；在 `resetTransientOperations()`、
`disconnect()`、`forget()` 和连接失败时取消任务。任务只能承诺“服务存活且连接仍在
时刷新”，不得在注释或 UI 写成系统保证的后台定时器。

- [x] **Step 5: 运行测试和模拟器构建**

```bash
swift test --package-path AsterCore --filter CenewHistoryRefreshPolicyTests
xcodebuild -project Aster/Aster.xcodeproj -scheme Aster -sdk iphonesimulator -configuration Debug build CODE_SIGNING_ALLOWED=NO
```

Expected: 测试 PASS；`** BUILD SUCCEEDED **`。

- [x] **Step 6: 提交**

```bash
git add AsterCore/Sources/AsterCore/CenewHistoryRefreshPolicy.swift AsterCore/Tests/AsterCoreTests/CenewHistoryRefreshPolicyTests.swift Aster/Aster/CenewBandService.swift
git commit -m "feat: refresh LuckRing history while connected"
```

## Task 4: 在管理页面展示来源、新鲜度和起床证据

**Files:**

- Modify: `Aster/Aster/AppStore.swift`
- Modify: `Aster/Aster/CenewBandView.swift`
- Modify: `Aster/Aster/zh-Hans.lproj/Localizable.strings`
- Modify: `Aster/Aster/en.lproj/Localizable.strings`

- [x] **Step 1: 添加成对的本地化键**

增加以下中英文同名键：

```text
settings.cenew.wake.sleepEnded
settings.cenew.wake.activityAfterSleep
settings.cenew.wake.sourceNote
settings.cenew.wake.stale
settings.cenew.wake.unknown
```

中文文案固定为：

- `戒指记录的睡眠已结束`
- `睡眠结束后有活动`
- `来自 LuckRing 固件算法，不等于确认离床`
- `数据可能已过期，请同步戒指`
- `尚无明确的睡眠结束标记`

- [x] **Step 2: 暴露只读派生值**

在 `AppStore` 增加：

```swift
var latestCenewWakeEvidence: CenewWakeEvidence? {
    CenewWakeEvidenceResolver.latest(
        sessions: state.cenewBand.sleepSessions,
        activity: state.cenewBand.activityBuckets,
        now: Date()
    )
}
```

不要持久化重复的证据对象；它应从已落盘事实每次派生。

- [x] **Step 3: 加到现有 LuckRing 管理页**

在 `CenewBandDetailView` 的同步状态区域下方增加一个信息卡，只显示：证据级别、
发生时间、最近同步时间、来源说明。超过 2 小时仍可查看历史，但显示“数据可能已
过期”；没有明确 marker 时显示 unknown，不从最后一个睡眠段猜测。

不要在 Home、通知或自动化中触发动作；这一步只做可审查的管理页展示。
在页面 `.onAppear` 调用 `service.refreshHistoryIfDue()`；未连接时策略返回 false，
不得为了补刷而自动扫描或连接。

- [x] **Step 4: 校验本地化文件并构建**

```bash
plutil -lint Aster/Aster/zh-Hans.lproj/Localizable.strings Aster/Aster/en.lproj/Localizable.strings
for key in settings.cenew.wake.sleepEnded settings.cenew.wake.activityAfterSleep settings.cenew.wake.sourceNote settings.cenew.wake.stale settings.cenew.wake.unknown; do test "$(rg -l "\"$key\"" Aster/Aster/{zh-Hans,en}.lproj/Localizable.strings | wc -l | tr -d ' ')" = 2; done
xcodebuild -project Aster/Aster.xcodeproj -scheme Aster -sdk iphonesimulator -configuration Debug build CODE_SIGNING_ALLOWED=NO
```

Expected: 两个 strings 文件均 `OK`，每个 key 恰好命中两份语言表，且
`** BUILD SUCCEEDED **`。

- [x] **Step 5: 提交**

```bash
git add Aster/Aster/AppStore.swift Aster/Aster/CenewBandView.swift Aster/Aster/zh-Hans.lproj/Localizable.strings Aster/Aster/en.lproj/Localizable.strings
git commit -m "feat: show LuckRing wake evidence honestly"
```

## Task 5: 改编稳定 HR 测量门槛（P1，独立发布）

**Files:**

- Create: `AsterCore/Sources/AsterCore/CenewHeartRateWindow.swift`
- Create: `AsterCore/Tests/AsterCoreTests/CenewHeartRateWindowTests.swift`
- Modify: `Aster/Aster/CenewBandService.swift`
- Modify: `Aster/Aster/CenewBandView.swift`
- Modify: `THIRD_PARTY_NOTICES.md`

- [x] **Step 1: 用合成时间和 bpm 写测试**

锁住规则：前 5 秒丢弃；至少 6 个样本；稳定簇为中位数 `±8 bpm`；至少 60%
样本进入稳定簇；收到有效样本后 3 秒断流视为接触丢失。所有测试只用虚构数值。

- [x] **Step 2: 确认失败后实现纯类型**

```bash
swift test --package-path AsterCore --filter CenewHeartRateWindowTests
```

Expected before implementation: FAIL。实现后：PASS。

类型应有 `begin(at:)`、`collect(_:at:)`、`contactLost(at:)` 和 `stableValue`，不依赖
CoreBluetooth 或 UI。只用它决定 spot measurement 的完成状态；历史 HR 仍按原规则
保存，避免把一次交互过滤器误用到历史数据。

- [x] **Step 3: 标注改编来源**

文件头和 `THIRD_PARTY_NOTICES.md` 增加 PulseLoop 当前快照、原文件
`PulseLoop/Services/RingSyncCoordinator.swift`、CC BY 4.0 和 Aster 修改说明。

- [x] **Step 4: 定向回归和提交**

```bash
swift test --package-path AsterCore --filter CenewHeartRateWindowTests
swift test --package-path AsterCore --filter CenewBand
git add AsterCore/Sources/AsterCore/CenewHeartRateWindow.swift AsterCore/Tests/AsterCoreTests/CenewHeartRateWindowTests.swift Aster/Aster/CenewBandService.swift Aster/Aster/CenewBandView.swift THIRD_PARTY_NOTICES.md
git commit -m "feat: require stable LuckRing heart-rate readings"
```

Expected: 两组测试 PASS。

## Task 6: 增加隐私安全的连接诊断（P1）

**Files:**

- Create: `AsterCore/Sources/AsterCore/CenewDiagnostics.swift`
- Create: `AsterCore/Tests/AsterCoreTests/CenewDiagnosticsTests.swift`
- Modify: `Aster/Aster/CenewBandService.swift`
- Modify: `Aster/Aster/CenewBandView.swift`
- Modify: `docs/guides/luckring.md`
- Modify: `docs/guides/luckring.zh-CN.md`

- [x] **Step 1: 先写隐私负面测试**

诊断 JSON 允许：App 版本、系统版本、固件版本、连接阶段、订阅是否成功、同步阶段、
各事件计数、耗时和错误类别。断言输出不包含设备 UUID、BLE 地址、原始 hex、心率、
SpO2、步数、睡眠时间、年龄、身高、体重或 API 配置。

- [x] **Step 2: 实现 200 条内存环形日志和显式导出**

日志不进入 `AsterState`；App 退出即消失。用户在管理页点击“导出连接诊断”时才生成
临时 JSON 文件。Release 与 Debug 使用同一去标识规则，不增加原始包开关。

- [x] **Step 3: 测试、文档和提交**

```bash
swift test --package-path AsterCore --filter CenewDiagnosticsTests
```

Expected: 测试 PASS；测试内对序列化后的诊断 JSON 做负面断言，确认禁用字段均不存在。

```bash
git add AsterCore/Sources/AsterCore/CenewDiagnostics.swift AsterCore/Tests/AsterCoreTests/CenewDiagnosticsTests.swift Aster/Aster/CenewBandService.swift Aster/Aster/CenewBandView.swift docs/guides/luckring.md docs/guides/luckring.zh-CN.md
git commit -m "feat: add privacy-safe LuckRing diagnostics"
```

## Task 7: 真机验证 P0，不把模拟器当完成

> 2026-09-02 status: a paired iPhone is reachable, but the signed build is
> blocked by missing Xcode account credentials and an unusable development
> certificate. Three-night observation has not started; see the anonymous
> validation record. These gates remain unchecked intentionally.

**Files:**

- Create: `docs/validation/luckring-wake-evidence.md`
- Modify: `docs/guides/luckring.md`
- Modify: `docs/guides/luckring.zh-CN.md`

- [ ] **Step 1: 安装到 Mako 的已配对 iPhone**

```bash
xcodebuild -project Aster/Aster.xcodeproj -scheme Aster -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /tmp/aster-derived CODE_SIGN_STYLE=Automatic build
```

Expected: `** BUILD SUCCEEDED **`。随后通过当前已授权的设备安装流程安装并启动；记录
实际设备标识和签名结果，不在文档写 UDID。

- [ ] **Step 2: 连续三晚采样**

每晚记录：戒指是否一直佩戴、入睡/人工确认醒来/实际离床时刻、App 是否前台、连接
是否保持、同步完成时刻、页面 marker、活动佐证时刻、电量。只记录人工时间标签和
派生结果，不提交原始健康包。

- [ ] **Step 3: 验收阈值**

P0 通过需要：

- 三晚都不把 `streamBoundary` 显示为醒来；
- 明确 type 4 到达后页面正确显示 `sleepEnded`；
- 有结束后非零活动桶时升级为 `activityAfterSleep`；
- 重放同一历史不重复；
- 断线/重连不会留下假同步或并发测量；
- 文案始终包含算法/非离床说明；
- 无网络时连接、同步和显示仍工作。

任何一项未满足，在验证文档标 `未通过`，不启用通知或自动化。

- [x] **Step 4: 提交匿名验证记录**

```bash
git add docs/validation/luckring-wake-evidence.md docs/guides/luckring.md docs/guides/luckring.zh-CN.md
git commit -m "docs: record LuckRing wake evidence validation"
```

## Task 8: 厂商闭源 SDK 的准入实验（独立私有工作区）

> 2026-09-02 status: blocked until the vendor supplies the written API and
> license material in Step 1. Per this gate, no speculative adapter or vendor
> binary was added to the public repository.

**Files:**

- Create in public repo only after contract passes: `Aster/Aster/Wearables/MotionSampleSource.swift`
- Create in public repo only after contract passes: `docs/integrations/cenew-sdk.md`
- Do not add the vendor framework to the public repository.

- [ ] **Step 1: 获取书面接口和许可材料**

要求 SDK 文档明确：支持型号/固件、X/Y/Z 回调、时间戳、单位、采样率、后台行为、
离线行为、App Store 权利、再分发限制和隐私清单。只有步数/睡眠聚合接口直接判定
“不能解决 IMU 目标”。

- [ ] **Step 2: 在不含个人数据的样机上做网络和采样审计**

通过条件：飞行模式保留蓝牙时可运行；30 分钟无断流；实测至少 10 Hz，目标 25 Hz；
没有强制登录、厂商云、广告标识或分析上传。未通过时不写公开适配器。

- [ ] **Step 3: 只在通过后定义公开接口**

```swift
public struct RingMotionSample: Equatable, Sendable {
    public let observedAt: Date
    public let xG: Double
    public let yG: Double
    public let zG: Double
}

@MainActor
protocol MotionSampleSource: AnyObject {
    var onSamples: (([RingMotionSample]) -> Void)? { get set }
    func startMotionSampling() throws
    func stopMotionSampling()
}
```

闭源 SDK adapter 留在不可公开的本地 target 或由使用者自行链接；公开仓库只保留上述
接口、编译条件和合法安装说明。

## Task 9: Colmi R02 原始 IMU 备选实验（独立分支/独立硬件）

> 2026-09-02 status: blocked until an owned R02 sample is available and its
> exact hardware/firmware can be read. No command, flashing, or product claim
> was made without that hardware.

**Files:**

- Create after hardware is acquired: `docs/research/colmi-r02-raw-motion-validation.md`
- No Aster product files until the experiment passes.

- [ ] **Step 1: 读取实际硬件/固件版本，不刷机**

记录广播名、硬件版本、固件版本、服务 UUID；与
`aimindseye/colmi-r02-firmware`、`Manezki/colmi_client` 和
`atc1441/ATC_RF03_Ring` 的确切版本表逐项匹配。没有精确匹配就只跑库存固件。

- [ ] **Step 2: 验证库存 `A1` 原始流**

只对 Mako 自有戒指发送公开记录的开始/停止命令，验证 `A1 03` 是否为三轴数据，
测量实际频率、单位、丢包、30 分钟稳定性和电量影响。报告中把未确认字段保持为原始
整数，不猜单位。

- [ ] **Step 3: 做“能否支持起床实验”的门控**

库存约 1 Hz 若只能判断粗运动存在，结论写“可作活动佐证，不足以训练精细动作”。
只有 ≥10 Hz 稳定数据、版本可恢复且 Mako 明确授权刷写时，才另开固件变更计划。

## Task 10: 全量回归、许可和发布审计

**Files:**

- Modify: `README.md`
- Modify: `THIRD_PARTY_NOTICES.md`
- Modify: `docs/research/2026-09-01-pulseloop-codebase-learning-review.md` only if implementation evidence changed

- [x] **Step 1: 运行所有 AsterCore 测试并区分既有失败**

```bash
swift test --package-path AsterCore
```

Expected: 新增 Cenew 测试全部 PASS。若仍有仓库既有 MiniPi/AHDS 失败，记录测试名和
与本改动无关的基线证据；不得写“全量通过”。

- [x] **Step 2: 构建 iOS 模拟器**

```bash
xcodebuild -project Aster/Aster.xcodeproj -scheme Aster -sdk iphonesimulator -configuration Debug build CODE_SIGNING_ALLOWED=NO
```

Expected: `** BUILD SUCCEEDED **`。

- [x] **Step 3: 审计来源、隐私和依赖**

```bash
rg -n '89024c8847609d7a25103804fa2361eff0f0a5d6|CC BY 4.0|PulseLoop' THIRD_PARTY_NOTICES.md AsterCore/Sources/AsterCore docs
rg -n -i 'api[_-]?key|client[_-]?secret|bearer |token\s*=|device.?uuid|raw.?packet|hex.?payload' AsterCore/Sources/AsterCore/Cenew* Aster/Aster/Cenew* docs/guides/luckring* docs/validation
git diff --check
git status --short
```

Expected: 改编文件均能追到来源；无秘密、设备标识或原始健康数据；`git diff --check`
无输出；只出现本计划范围的文件。

- [ ] **Step 4: 文档最终提交**

```bash
git add README.md THIRD_PARTY_NOTICES.md docs/research/2026-09-01-pulseloop-codebase-learning-review.md
git commit -m "docs: explain PulseLoop-derived wearable evidence"
```

若这三个文件在执行阶段没有变化，跳过空提交并在交付说明中注明。

## 后续架构触发条件

只有出现以下任一事实，才启动 PulseLoop 式通用驱动重构：

- 第二个戒指协议通过真机验收并要进入 Aster Release；
- 同一 BLE 服务出现多个不兼容帧格式；
- UI 已出现三处以上能力判断分支；
- 单一 `CenewBandService` 必须处理两个以上 write/notify 拓扑。

届时抽取 `WearableCapability`、`WearableDriver` 和 `WearableSyncEngine`，但保持
`AsterState`、MiniPi 和 SwiftUI 页面不变。此前不为“未来可能支持更多戒指”增加框架。

## 执行顺序

先完成 Task 1–4 和 Task 7，形成可用且诚实的 P0；Task 5–6 各自评审后进入 P1；
Task 8 与 Task 9 是互不依赖的硬件实验，不能阻塞 P0，也不能在通过准入门槛前改变
公开产品声明；最后执行 Task 10。
