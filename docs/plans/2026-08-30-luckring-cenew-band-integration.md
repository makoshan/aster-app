# LuckRing 手环本地数据接入 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 不依赖厂商账号或云端 API，优先复用并署名 PulseLoop 的 CC BY 4.0 LuckRing/TK18 协议实现，把真实返回的活动、心率、血氧和睡眠数据接入开源 Aster；若以后取得合法 Cenew iOS SDK，再通过可选适配层接入，不把 SDK 二进制提交到公开仓库。

**Architecture:** 采用 PulseLoop 已公开并以 CC BY 4.0 授权的 LuckRing 实现作为协议来源，保留署名并标明修改；不复制 APK、反编译源码、账号或厂商云逻辑。AsterCore 负责帧重组、记录解码、字段真实性和落盘模型；iOS App target 只用 Apple CoreBluetooth 完成扫描、连接、通知订阅和命令队列。

**Tech Stack:** Swift 6.2、Swift Testing、CoreBluetooth、现有 `AsterState`/`DailyHealthRecord`/`HealthDetails`，无第三方二进制 SDK；最终兼容性仍由 Xcode 真机验证确认。

---

## 结论先行

截至 2026-08-31，软件接入已经完成，实体戒指已确认连接并返回数据；完整验收尚未完成：

- 已实现 F618/B001/B002 扫描、连接、通知和无响应写入。
- 已实现 20 字节分帧、ACK、启动配置、四类历史同步和超时推进。
- 已实现上次设备主动重连、同步进度、测量停止/60 秒超时和互斥操作状态。
- 只导入固件直接返回且已定义的电量、固件、步数、距离、心率、血氧、核心/深睡事实；不生成 REM、卡路里、压力或医学结论。
- LuckRing 与本地化定向回归共 48 项通过，完整 iOS 模拟器工程构建通过。
- Mako 已确认实体戒指成功返回数据；这仍不证明每个字段单位、断线恢复、固件差异和长期稳定性，真机清单仍是独立交付门槛。
- 公开驱动没有提供表盘操作码、资源格式或传输流程，因此屏幕内容修改保持不支持，不发送猜测指令。

“破解”的范围限定为兼容性逆向：不绕过账号认证、不提取密钥、不复制 APK 源码、不调用厂商私有云、不读取他人设备。

## 2026-08-31 路线更新：采用 PulseLoop 开源驱动

GitHub 已找到并本地验证 `saksham2001/PulseLoopiOS` 的 LuckRing/TK18 实现：

- 上游提交：`b35646d0c02329a43b447c8ef708fa9e84fc7695`。
- 上游 PR：`https://github.com/saksham2001/PulseLoopiOS/pull/90`。
- 上游许可：CC BY 4.0；Aster 主体仍为 MIT。
- 上游真机声明：TK18 的配对、电量、实时心率/血氧/HRV 和历史同步已验证；当时血压与整夜睡眠仍待验证。
- 本地复核：五个 LuckRing 测试类共 45 项通过、0 失败。

执行时只移植协议、编码、解码、历史队列和必要的 CoreBluetooth 连接逻辑，不复制产品图片、PulseLoop UI、AI 功能或其他手环驱动。所有改编文件必须标记来源、上游提交和本地修改；根目录新增 `THIRD_PARTY_NOTICES.md`，README 明确这些文件使用 CC BY 4.0，其余 Aster 代码继续使用 MIT。

## 开源边界

可以提交：

- 自己编写的 Swift 协议实现。
- 按 CC BY 4.0 署名并标明修改的 PulseLoop LuckRing/TK18 改编代码。
- 公开的 GATT UUID、字节布局和命令/响应语义。
- 使用固定虚构数值制作的合成 fixture。
- 自有设备的验收结论与观察日期。

禁止提交：

- APK/XAPK、DEX、反编译 Java、厂商资源或二进制 SDK。
- HCI 原始抓包、MAC、账号、token、真实健康数据或日志。
- 从 APK 中提取的私钥、会话密钥或服务端签名材料。

## 实际文件结构

### 新建

- `THIRD_PARTY_NOTICES.md`：PulseLoop、作者、上游提交、许可链接和修改说明。
- `docs/protocols/cenew-f618.md`：脱敏后的公开互操作协议说明。
- `docs/guides/luckring.md`、`docs/guides/luckring.zh-CN.md`：连接、隐私、删除、排障和真机验收。
- `AsterCore/Sources/AsterCore/CenewBandProtocol.swift`：20 字节帧重组和 ACK。
- `AsterCore/Sources/AsterCore/CenewBandCommands.swift`：启动命令、测量命令和历史同步状态机。
- `AsterCore/Sources/AsterCore/CenewBandRecords.swift`：固件返回记录的保守解码。
- `AsterCore/Sources/AsterCore/CenewBandState.swift`：最小手环快照和 AsterState 合并/删除规则。
- `AsterCore/Tests/AsterCoreTests/CenewBandProtocolTests.swift`：协议 fixture 测试。
- `AsterCore/Tests/AsterCoreTests/CenewBandRecordDecoderTests.swift`：缺失值、范围、时间和睡眠分期测试。
- `AsterCore/Tests/AsterCoreTests/CenewBandStateTests.swift`：持久化、去重和删除测试。
- `AsterCore/Tests/AsterCoreTests/CenewBandSyncTests.swift`：历史队列、超时和启动命令测试。
- `AsterCore/Tests/AsterCoreTests/Fixtures/Cenew/*.json`：只含虚构值的合成 fixture。
- `Aster/Aster/CenewBandService.swift`：CoreBluetooth 传输、状态恢复和同步队列。
- `Aster/Aster/CenewBandView.swift`：扫描、配对、连接状态和手环数据页面。

### 修改

- `AsterCore/Sources/AsterCore/AsterCore.swift`：为 `AsterState` 增加向后兼容的本地手环快照字段。
- `Aster/Aster/AppStore.swift`：持有一个 Cenew 会话，并通过现有加密状态文件落盘。
- `Aster/Aster/IntegrationSettingsView.swift`：在现有数据来源区域增加“LuckRing 手环”入口。
- `Aster/Aster/Info.plist`：核对蓝牙权限说明，不加入位置、账号或网络权限。
- `Aster/Aster.xcodeproj/project.pbxproj`：加入新 Swift 文件和测试。
- `Aster/Aster/en.lproj/Localizable.strings`：英文连接和能力文案。
- `Aster/Aster/zh-Hans.lproj/Localizable.strings`：中文连接和能力文案。
- `README.md`、`README.zh-CN.md`：兼容设备、隐私边界和验证状态。

## P0 数据范围

| 设备数据 | Aster 去向 | 规则 |
| --- | --- | --- |
| 今日步数 | `DailyHealthRecord.steps` 对应的现有日记录入口 | 设备累计值与已有来源取较大值 |
| 距离 | LuckRing 本地快照 | 暂按公开协议的米单位保存，仍需真机核对；不导入卡路里 |
| 普通心率历史 | LuckRing 本地快照与最近读数 | bpm；保留采样时间，不混入其他设备的通用心率序列 |
| 血氧历史 | 手环快照/健康详情 | 百分比；0 表示缺失 |
| 昨夜睡眠 | `HealthDetails.sleep` | 保留开始、结束和已确认的分期 |

P0 已包含用户主动发起的单次心率/血氧测量。体温、厂商 HRV/压力评分、血压、血糖、ECG、医疗解释、OTA、表盘、支付、联系人和通知镜像不进入本计划。

## 执行状态

Task 2–7 的软件实现、文档、定向测试、静态隐私检查和模拟器构建已经完成。Task 1 中原定的 APK/HCI 抓包路线已由可署名的公开源码路线取代，因此没有生成或提交原始抓包。Task 8 只有自动测试和模拟器构建完成；真机安装、前台/离线矩阵、后台行为和 24 小时佩戴仍保持未完成。下方复选框保留原始计划轨迹，不应被解读为当前产品支持声明。

---

### Task 1: 生成清洁室协议说明和合成 fixture

**Files:**
- Create: `docs/protocols/cenew-f618.md`
- Create: `AsterCore/Tests/AsterCoreTests/Fixtures/Cenew/manifest.json`
- Create: `AsterCore/Tests/AsterCoreTests/Fixtures/Cenew/*.json`

- [ ] **Step 1: 在私有临时目录完成自有设备抓包**

开启 Android 的 Bluetooth HCI snoop log，每次只做一个动作并记录相对时间：扫描、首次连接、设备信息、活动、心率、血氧、睡眠、断线重连。原始 `.pcapng` 只放 `/private/tmp/luckring-capture-<date>/`，不进入 Git。

- [ ] **Step 2: 做两轮值对照**

每项至少执行两次，记录 LuckRing 界面显示值与对应通知 payload。只有两轮都能复现的字段才写进公开协议；一次性猜测标为“未确认”，不进代码。

- [ ] **Step 3: 输出不含来源代码的协议文档**

文档固定包含：

```text
Service UUID
Notify characteristic UUID
Write characteristic UUID
20-byte framing
Request command -> response data type
Record byte layout and endian
Time epoch/timezone behavior
Unit and zero-value semantics
Observed firmware/device model/date
```

- [ ] **Step 4: 制作合成 fixture**

把真实 payload 按相同布局重新编码为虚构值，例如心率 60/72 bpm、血氧 96/98%、步数 1234；时间统一为 `2026-01-02T03:04:05Z`。fixture 不允许通过逐字节搜索还原真实记录。

`manifest.json`：

```json
{
  "schemaVersion": 1,
  "service": "0000F618-0000-1000-8000-00805F9B34FB",
  "fixtures": [
    {"id": "heart-history", "file": "heart-history.json", "synthetic": true},
    {"id": "oxygen-history", "file": "oxygen-history.json", "synthetic": true},
    {"id": "activity", "file": "activity.json", "synthetic": true},
    {"id": "sleep", "file": "sleep.json", "synthetic": true}
  ]
}
```

- [ ] **Step 5: 检查开源边界并提交**

```bash
rg -n -i 'com\.kewo|cenewbluesdk|classes[0-9]*\.dex|\.pcap|\.xapk|\.apk' .
git add docs/protocols/cenew-f618.md AsterCore/Tests/AsterCoreTests/Fixtures/Cenew
git commit -m "docs: publish clean-room Cenew BLE protocol facts"
```

Expected: 搜索结果只允许协议说明中的产品/协议名称，不出现二进制、反编译路径或原始抓包。

---

### Task 2: 用 TDD 实现 20 字节帧重组

**Files:**
- Create: `AsterCore/Sources/AsterCore/CenewBandProtocol.swift`
- Create: `AsterCore/Tests/AsterCoreTests/CenewBandProtocolTests.swift`

- [ ] **Step 1: 写首包/续包失败测试**

覆盖不足 20 字节、续包先到、页号跳变、重复页、声明长度与 payload 不符和完整多页包。

```swift
@Test("continuation page cannot skip an index")
func rejectsSkippedPage() throws {
    var decoder = CenewFrameDecoder()
    let header = try #require(CenewFixture.frame("multi-page", index: 0))
    _ = try decoder.consume(header)
    var page = try #require(CenewFixture.frame("multi-page", index: 1))
    page[0] = 2
    #expect(throws: CenewProtocolError.unexpectedPage) {
        try decoder.consume(page)
    }
}
```

- [ ] **Step 2: 运行测试确认失败**

```bash
swift test --package-path AsterCore --filter CenewBandProtocolTests
```

Expected: FAIL，`CenewFrameDecoder` 尚未定义。

- [ ] **Step 3: 实现最小协议类型**

```swift
public struct CenewEnvelope: Equatable, Sendable {
    public let pid: UInt8
    public let sequence: UInt8
    public let command: UInt8
    public let dataType: UInt8
    public let payload: Data
}

public struct CenewFrameDecoder: Sendable {
    public mutating func consume(_ frame: Data) throws -> CenewEnvelope?
    public mutating func reset()
}
```

实现依据 `docs/protocols/cenew-f618.md`、上述 PulseLoop 上游提交和本地 APK 静态交叉检查；未知字段保留原始整数，不创造名字或意义。改编文件头必须注明 PulseLoop 来源和 CC BY 4.0。

- [ ] **Step 4: 运行帧测试并提交**

```bash
swift test --package-path AsterCore --filter CenewBandProtocolTests
git add AsterCore/Sources/AsterCore/CenewBandProtocol.swift AsterCore/Tests/AsterCoreTests/CenewBandProtocolTests.swift
git commit -m "feat: decode Cenew BLE frames"
```

---

### Task 3: 解码 P0 健康记录并保留真实性边界

**Files:**
- Modify: `AsterCore/Sources/AsterCore/CenewBandProtocol.swift`
- Create: `AsterCore/Sources/AsterCore/BandHealth.swift`
- Modify: `AsterCore/Tests/AsterCoreTests/CenewBandProtocolTests.swift`
- Create: `AsterCore/Tests/AsterCoreTests/BandHealthTests.swift`

- [ ] **Step 1: 为每种合成 fixture 写期望值测试**

```swift
@Test("heart fixture preserves bpm and sample time")
func decodesHeartHistory() throws {
    let records = try CenewFixture.decode("heart-history")
    #expect(records.contains(.heartRate(time: CenewFixture.fixedDate, bpm: 72)))
}
```

- [ ] **Step 2: 实现记录类型**

```swift
public enum CenewHealthRecord: Equatable, Sendable {
    case activity(start: Date, steps: Int, distanceMeters: Int, kilocalories: Int)
    case heartRate(time: Date, bpm: Int)
    case bloodOxygen(time: Date, percent: Int)
    case sleep(start: Date, end: Date, stage: BandSleepStage)
}
```

- [ ] **Step 3: 实现最小快照和缺失值规则**

`BandHealthSnapshot` 必须区分“设备没返回”和“真实为零”。心率、血氧、睡眠分期、距离和热量只接受协议已确认范围；越界值丢弃并记诊断，不写历史。

- [ ] **Step 4: 防止厂商评分冒充医学单位**

测试确认任何厂商 HRV/压力 score 都不能写进 `DailyHealthRecord.hrvMilliseconds`。静息心率只有协议明确标记 resting 才能写；普通实时心率只进 `heartRateSeries`。

- [ ] **Step 5: 运行测试并提交**

```bash
swift test --package-path AsterCore --filter CenewBandProtocolTests
swift test --package-path AsterCore --filter BandHealthTests
git add AsterCore/Sources/AsterCore/CenewBandProtocol.swift AsterCore/Sources/AsterCore/BandHealth.swift AsterCore/Tests/AsterCoreTests/CenewBandProtocolTests.swift AsterCore/Tests/AsterCoreTests/BandHealthTests.swift
git commit -m "feat: map verified LuckRing health records"
```

---

### Task 4: 实现 BLE-only 的 iOS 服务

**Files:**
- Create: `AsterCore/Sources/AsterCore/CenewBandStateMachine.swift`
- Create: `AsterCore/Tests/AsterCoreTests/CenewBandStateMachineTests.swift`
- Create: `Aster/Aster/CenewBandService.swift`
- Modify: `Aster/Aster.xcodeproj/project.pbxproj`

- [ ] **Step 1: 在 AsterCore 中写不依赖 CoreBluetooth 的同步状态机**

```swift
public enum CenewBandEvent: Equatable, Sendable {
    case connected
    case frame(CenewEnvelope)
    case timedOut
    case disconnected
}
```

状态机输出下一条写命令、完成的健康记录或失败原因。测试直接输入事件并断言输出动作，禁止依赖实体蓝牙。

- [ ] **Step 2: 写命令严格串行测试**

连接后依次读取设备信息、活动、心率、血氧、睡眠；前一条未结束不得发送下一条。同一通知重复到达只消费一次，单命令 12 秒超时。

```bash
swift test --package-path AsterCore --filter CenewBandStateMachineTests
```

Expected: FAIL，`CenewBandStateMachine` 尚未定义；实现最小状态机后 PASS。

- [ ] **Step 3: 实现 CoreBluetooth 连接**

`CBCentralManager` 只扫描 `F618`；发现协议文档允许的 notify/write characteristic 后才订阅和写入。保存 `CBPeripheral.identifier`，不把 MAC 当跨设备身份。

- [ ] **Step 4: 加状态恢复和隐私日志**

使用 `CBCentralManagerOptionRestoreIdentifierKey`。日志只写状态、data type、长度、超时和系统错误码；不得写 payload、健康值、设备名或地址。

- [ ] **Step 5: 明确禁止网络**

```bash
rg -n 'URLSession|http://|https://|NWConnection|Alamofire' Aster/Aster/CenewBandService.swift
```

Expected: 无匹配。

- [ ] **Step 6: 构建并提交**

```bash
xcodebuild -project Aster/Aster.xcodeproj -scheme Aster -sdk iphonesimulator -configuration Debug CODE_SIGNING_ALLOWED=NO -derivedDataPath /tmp/aster-cenew-sim build
git add AsterCore/Sources/AsterCore/CenewBandStateMachine.swift AsterCore/Tests/AsterCoreTests/CenewBandStateMachineTests.swift Aster/Aster/CenewBandService.swift Aster/Aster.xcodeproj/project.pbxproj
git commit -m "feat: add local-only LuckRing BLE service"
```

Expected: `BUILD SUCCEEDED`。

---

### Task 5: 接入 AsterState 和现有加密落盘

**Files:**
- Modify: `AsterCore/Sources/AsterCore/BandHealth.swift`
- Modify: `AsterCore/Sources/AsterCore/IntegrationModels.swift`
- Modify: `AsterCore/Sources/AsterCore/HealthDetails.swift`
- Modify: `AsterCore/Tests/AsterCoreTests/BandHealthTests.swift`
- Modify: `Aster/Aster/AppStore.swift`

- [ ] **Step 1: 写来源优先级和去重测试**

同一设备、同一采样时间重复同步不得产生两条；LuckRing 普通心率不得覆盖 HealthKit 的真实静息心率或 HRV；昨夜睡眠按来源和时间窗口合并。

- [ ] **Step 2: 实现 AsterState 合并入口**

```swift
public extension AsterState {
    @discardableResult
    mutating func apply(
        luckRing snapshot: BandHealthSnapshot,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Bool
}
```

该方法只修改手环拥有的字段和 `heartRateSeries`，保持 `Codable` 向后兼容。

- [ ] **Step 3: 在 AppStore 中复用 `saveState`**

连接、读回、转换、`next.apply(luckRing:)`、`saveState(next)` 分成可定位的步骤。连接成功不等于同步成功；落盘失败必须单独提示。

- [ ] **Step 4: 运行 focused tests**

```bash
swift test --package-path AsterCore --filter BandHealthTests
swift test --package-path AsterCore --filter HeartRateSeriesTests
swift test --package-path AsterCore --filter Sleep
```

- [ ] **Step 5: 提交数据层**

```bash
git add AsterCore/Sources/AsterCore/BandHealth.swift AsterCore/Sources/AsterCore/IntegrationModels.swift AsterCore/Sources/AsterCore/HealthDetails.swift AsterCore/Tests/AsterCoreTests/BandHealthTests.swift Aster/Aster/AppStore.swift
git commit -m "feat: persist LuckRing data in Aster"
```

---

### Task 6: 加入用户入口，但不暴露未支持功能

**Files:**
- Create: `Aster/Aster/BandDeviceView.swift`
- Modify: `Aster/Aster/IntegrationSettingsView.swift`
- Modify: `Aster/Aster/en.lproj/Localizable.strings`
- Modify: `Aster/Aster/zh-Hans.lproj/Localizable.strings`
- Modify: `Aster/Aster.xcodeproj/project.pbxproj`

- [ ] **Step 1: 在现有数据来源区增加一行入口**

沿用已有 Integration 设置页面；不新增根 Tab。入口显示“未配对 / 连接中 / 已连接 / 同步失败 / 上次同步时间”。

- [ ] **Step 2: 实现两步配对流程**

用户只需“选择设备 → 连接”。列表按 RSSI 排序并显示可区分的系统 identifier 尾段；App 不自动连接旁边同名手环。

- [ ] **Step 3: 只展示已验证字段**

P0 页面显示活动、心率、血氧、睡眠和刷新。不要显示 UTE 录音、力量训练、血压、血糖、ECG、OTA、表盘或云端 AI。

- [ ] **Step 4: 构建并提交**

```bash
xcodebuild -project Aster/Aster.xcodeproj -scheme Aster -sdk iphonesimulator -configuration Debug CODE_SIGNING_ALLOWED=NO -derivedDataPath /tmp/aster-cenew-ui build
git add Aster/Aster/BandDeviceView.swift Aster/Aster/IntegrationSettingsView.swift Aster/Aster/en.lproj/Localizable.strings Aster/Aster/zh-Hans.lproj/Localizable.strings Aster/Aster.xcodeproj/project.pbxproj
git commit -m "feat: add LuckRing device experience"
```

---

### Task 7: 补齐隐私和开源文档

**Files:**
- Create: `THIRD_PARTY_NOTICES.md`
- Create: `docs/privacy/luckring-band-data.md`
- Modify: `README.md`
- Modify: `README.zh-CN.md`
- Modify: `Aster/Aster/PrivacyInfo.xcprivacy`

- [ ] **Step 1: 写清楚数据流**

```text
LuckRing -> BLE F618 -> CenewBandService -> CenewBandProtocol
-> BandHealthSnapshot -> Aster 本地加密状态文件
```

明确不经过 LuckRing 账号、厂商 API、广告或 Bugly。

- [ ] **Step 2: 更新权限和删除说明**

只说明蓝牙用途；解绑删除设备关联，现有“删除全部健康数据”删除落盘记录。原始 BLE 帧不落盘、不导出、不进 CloudKit。

- [ ] **Step 3: 更新 README 的第三方边界**

说明这是 PulseLoop CC BY 4.0 驱动的 Aster 改编，不是厂商闭源 SDK；列出上游署名、当前已验证设备型号、固件、字段和观察日期，未验证项明确标记。若未来接入 Cenew 闭源 SDK，公开仓库只保留适配接口和安装说明，不提交二进制。

- [ ] **Step 4: 做秘密和二进制扫描**

```bash
rg -n -i 'api[_-]?key|client[_-]?secret|bearer |token\s*=|https?://' AsterCore/Sources/AsterCore/CenewBandProtocol.swift Aster/Aster/CenewBandService.swift
find . -type f \( -name '*.apk' -o -name '*.xapk' -o -name '*.dex' -o -name '*.pcap*' -o -name '*.framework' -o -name '*.xcframework' \)
```

Expected: Cenew 代码无秘密/URL，仓库无 APK、抓包和二进制 SDK。

- [ ] **Step 5: 提交文档**

```bash
git add THIRD_PARTY_NOTICES.md docs/privacy/luckring-band-data.md README.md README.zh-CN.md Aster/Aster/PrivacyInfo.xcprivacy
git commit -m "docs: explain LuckRing privacy and interoperability"
```

---

### Task 8: 真机和 24 小时稳定性验收

**Files:**
- Create: `docs/acceptance/luckring-device-acceptance.md`

- [ ] **Step 1: 运行自动测试和模拟器构建**

```bash
swift test --package-path AsterCore
xcodebuild -project Aster/Aster.xcodeproj -scheme Aster -sdk iphonesimulator -configuration Debug CODE_SIGNING_ALLOWED=NO -derivedDataPath /tmp/aster-cenew-final-sim build
```

分别记录 AsterCore 测试和 iOS 构建，不用一个结果代替另一个。

- [ ] **Step 2: 真机构建、安装、启动**

使用用户自己的 Bundle ID 和 Team。分别记录 build、install、launch；安装成功不能写成手环连接成功。

- [ ] **Step 3: 完成前台矩阵**

验证扫描、指定设备连接、取消连接、解绑重绑、活动、心率、血氧、昨夜睡眠、断线重连、重复同步去重。每个字段保存一张脱敏截图或数值对照，不提交真实健康值。

- [ ] **Step 4: 完成离线测试**

关闭 Wi-Fi 和蜂窝网络、保留蓝牙，重复连接和同步。验收：P0 功能正常，Network Instruments 中无 Cenew/LuckRing 请求。

- [ ] **Step 5: 分开验证后台状态**

分别记录：前台、后台未终止、被用户划掉、被系统回收。只有 CoreBluetooth restoration 真机回调被观察到，才能宣称终止态恢复。

- [ ] **Step 6: 完成 24 小时佩戴**

记录初始/最终手机与手环电量、断线次数、自动恢复次数、同步次数、重复记录和崩溃。最低验收：无崩溃、无重复历史、断线可恢复、离线可同步。

- [ ] **Step 7: 写八个独立结果**

验收文档分别写：协议 fixture、Core 测试、模拟器构建、真机安装、BLE 连接、字段同步、后台、24 小时稳定性。没跑的项目写“未验证”，不能写“完成”。

- [ ] **Step 8: 提交验收证据**

```bash
git add docs/acceptance/luckring-device-acceptance.md
git commit -m "test: record LuckRing device acceptance"
```

---

## 停止条件

- 若读取必须依赖厂商账号 token 或服务端签名，停止直接协议路线，向厂商申请正式互操作授权；不绕过认证。
- 若存在会话加密，记录握手事实并申请协议资料；不从 APK 提取密钥。
- 若实物只返回部分字段，只发布被验证部分，其他 UI 保持隐藏。
- 若官方 App 与 Aster 抢占同一连接，测试时关闭官方 App，并在文档说明不能同时使用。
- 若协议或素材许可证不清晰，协议实现可继续内部验证，但不得合入公开发布分支。

## 预计节奏

- 协议抓包与对照：1–2 天。
- P0 解码器和 CoreBluetooth 连接：2–4 天。
- Aster 数据/UI 接入：1–2 天。
- 24 小时佩戴与修复：至少 2 天。

总计约 6–10 个工作日，前提是手环在手、能正常配对，且 P0 响应不依赖厂商云或未授权加密。
