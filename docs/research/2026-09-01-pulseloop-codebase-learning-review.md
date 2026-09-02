# PulseLoop 全仓学习与 Aster 适配评估

审阅日期：2026-09-01（Asia/Shanghai）。

## 结论

PulseLoop 最值得 Aster 学习的是可穿戴设备的工程边界：驱动/能力分层、BLE
连接可靠性、历史同步状态机、测量稳定性门槛、来源质量标签和隐私诊断。Aster
已经有本地加密状态、HealthKit、运动、MiniPi 工具循环和自己的产品交互，因此不应
整体复制 PulseLoop 的 SwiftData、AI Coach、页面或设计系统。

对 Mako 当前的 Cenew F618/LuckRing，公开协议只能取得固件处理后的步数、睡眠阶段、
心率等记录，没有原始三轴 IMU。可以把固件的 `wake` 结束标记呈现为“戒指记录的
睡眠已结束”，再用结束后的活动桶做“睡眠后有活动”的佐证；两者都不能被包装成
“确定已经离床”。

## 实现状态（2026-09-02）

Aster 已按本报告落地：显式 `wakeMarker`、保守的睡眠结束/后续活动证据、连接内
30 分钟刷新、管理页来源与新鲜度、稳定心率门槛，以及 200 条内存白名单诊断。
Cenew 定向回归 53 项全部通过，iOS 模拟器构建成功。

真机签名安装被本机 Xcode 凭据和开发证书状态阻塞，连续三晚观察尚未开始。厂商
闭源 SDK 未提供书面 X/Y/Z、许可与离线材料，Colmi R02 实机也不在当前硬件范围；
因此没有创建推测性适配器、发送 A1 命令或宣称 F618 已提供原始 IMU。

## 审阅范围与方法

主审快照：

- 仓库：[`saksham2001/PulseLoopiOS`](https://github.com/saksham2001/PulseLoopiOS)
- 提交：`89024c8847609d7a25103804fa2361eff0f0a5d6`
- 提交时间：2026-08-31T10:19:19-04:00
- 版本：2.6.0
- 许可：CC BY 4.0

交叉检查：

- [`foureight84/PulseLoopAndroid`](https://github.com/foureight84/PulseLoopAndroid)
  提交 `fe1682b472312c9854359d052c5610cadb265768`；它是同一协议工作的 Kotlin
  端口，不算第二份独立硬件验证。
- Apple 的
  [Core Bluetooth 后台处理](https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/CoreBluetooth_concepts/CoreBluetoothBackgroundProcessingForIOSApps/PerformingTasksWhileYourAppIsInTheBackground.html)
  和 [HealthKit Observer Query](https://developer.apple.com/documentation/healthkit/executing-observer-queries)
  文档，用于约束“后台实时”的产品承诺。

审阅做了两层：先遍历全部已跟踪 Swift 文件、目录、依赖和测试清单，再深读与 Aster
有关的驱动、BLE、同步、睡眠、质量、诊断、持久化、HealthKit、Coach 和集成代表
实现。它是全仓结构审计和相关代码深读，不声称逐行人工复核了每一行 UI 代码。

### 代码规模

| 范围 | 文件/行数 |
| --- | ---: |
| 全仓 Swift | 78,134 行 |
| iOS 主目标 | 59,484 行 |
| 测试 | 86 个 Swift 文件，17,444 行 |
| `RingProtocol` | 46 个文件 |
| `Coach` | 80 个文件 |
| `Views` | 55 个文件 |
| `Services` | 26 个文件 |
| `DesignSystem` | 18 个文件 |
| `Integrations` | 11 个文件 |

项目只有一个远程 Swift Package 依赖：Apple 的 `swift-algorithms`。本报告建议的
P0 迁移不需要新增这个依赖。

## 模块审阅

### 1. Wearables / RingProtocol：高价值，按概念小范围改编

PulseLoop 用 `WearableCoordinator` 负责“这是什么设备、能做什么”，用
`WearableDriver` 负责 GATT 拓扑、帧、解码和连接生命周期，再把命令流程交给
`RingSyncEngine`。这使 UI 不需要理解操作码，也避免一个通用 BLE 类里堆满型号判断。

值得学：

- 能力集合是 UI 的唯一门控来源；未声明的能力不会出现按钮或指标卡。
- 多通知通道必须全部订阅成功后才宣布连接完成。
- 驱动在连接开始/结束时清理分包缓存、计时器和传输状态，避免旧会话污染重连。
- 写队列串行化；协议层接收逻辑命令，驱动负责具体分帧和校验。
- 硬件验证成熟度进入产品模型，未真机验证的型号明确显示有限支持。

Aster 当前只接入一个 F618 戒指族，立即抽象成 PulseLoop 的完整多驱动框架会过早。
第二种戒指协议进入产品范围时，再把 `CenewBandService` 拆成“通用 BLE 传输 +
驱动”最划算；当前先迁移其连接状态和清理原则。

### 2. RingBLEClient / RingSyncCoordinator：最高优先级

相关实现解决了便宜 BLE 设备最常见的真实故障，而不是只处理理想连接：

- CoreBluetooth state restoration 和恢复后的外围设备接管；
- 必需 notify 通道就绪门槛；
- 断线后取消旧同步、旧计时器和旧写队列；
- 同步进度、完成等待、停滞超时和 30 分钟连接内重同步；
- 测量 token 隔离，防止同时进行的 HR、SpO2、BP 或运动采集互相终止；
- HR 前 5 秒缓存回声丢弃，至少 6 个样本，并要求 60% 样本落在中位数
  `±8 bpm` 内；3 秒断样视作接触丢失。

Aster 已有 F618 写队列、历史同步停滞/收敛计时和交互互斥。缺口是完整状态恢复、
连接内周期刷新、测量稳定样本门槛以及可测试的刷新策略。

### 3. 睡眠：可用，但必须保持证据语言

`LuckRingDecoder` 对睡眠类型的解释是：1 开始、2 深睡、3 浅睡、4 醒来并结束
会话、5 翻身/运动。PulseLoop 把 1/3/5 映射为浅睡，2 映射为深睡，4 只用于
闭合会话；协议没有 REM。

Aster 已经保留 `CenewSleepSession.endedAt`，但没有保存会话是由明确的 type 4
结束，还是在数据流尾部被动收束。若要做起床交互，必须先保留这个差异：

- `wakeMarker`：固件明确返回 type 4，可显示“戒指记录的睡眠已结束”；
- `streamBoundary`：只是同步流结束或新会话开始，不得当作醒来事实；
- 结束后出现带时间戳的步数桶：可升级为“睡眠后有活动”；
- 无论哪一级都不写“已离床”，因为手部运动、短暂醒来和真正下床无法由现有数据
  区分。

PulseLoop 的 `SleepSegmentation` 用 60 分钟无数据间隙区分主睡眠和小睡，并用重叠
时间范围保持会话身份稳定。这一算法适合 Aster 将来遇到跨次同步或午睡重复合并时
参考；当前 F618 数据本身已有开始/结束标记，P0 不需要额外重写分段。

### 4. 数据质量、阈值和下采样：选择性吸收

| 模块 | 可学内容 | Aster 判断 |
| --- | --- | --- |
| `SourceQualityResolver` | 新鲜、过期、估算、需校准 | P0：改成 Aster 的来源/新鲜度展示，不复制 SwiftData 类型 |
| `RestingHRBaselineService` | 30 天窗口、10 分位、样本数和跨度门槛 | P1：Aster 已有更完整的来源匹配基线，只借鉴统一门槛的思路 |
| `VitalsThresholdEngine` | 个人化区间与默认区间分离 | P1：逐项对照 Aster 现有 `RecoveryBaseline`，不并存两套阈值 |
| `MetricDownsampler` | 显示层分桶平均，存储层不丢原数据 | P1：图表出现明显密集采样时再引入 |
| `BatteryAlertMonitor` | 去抖、阈值穿越、重复提醒抑制 | P1：戒指长期连接稳定后可用 |
| `WorkoutMetricsEngine` | GPS/HR 覆盖门槛和来源说明 | 学习即可：Aster 已有运动追踪与来源类型 |

不能照搬 PulseLoop 对廉价戒指血糖、血压等估算值的产品范围。Aster 当前只落盘有
明确字节布局和意义的事实，这个边界应继续保留。

### 5. 事件与持久化：思想可用，存储实现不迁移

PulseLoop 通过类型化事件总线把 BLE、持久化、UI 和导出解耦，并对同步突发事件做
0.3 秒合并保存、100 条硬上限、历史键去重和原始包滚动裁剪。这个设计证明同步
数据不应直接驱动每次视图重算。

Aster 已经使用一个加密 `AsterState` 文件，并按设备时间戳幂等合并。为了本地优先
和迁移成本，不引入 SwiftData。未来如果同步量造成 UI 抖动，应在 AppStore 的
提交边界做批处理，而不是更换数据库。

### 6. Diagnostics：高价值，但采用更严格的 Aster 版本

PulseLoop 在 Debug 默认保存原始 BLE 包，在 Release 需要用户显式打开，并能导出
应用、系统、设备、日志和可选原始包。它对远程调试新戒指非常有效，但原始包会含
健康值和设备特征。

Aster 的开源默认应更保守：

- Release 永不持久化原始包；
- 默认只保留内存中的连接、订阅、命令阶段、耗时和错误类别；
- 导出前去掉 UUID、原始 hex、真实健康值和个人资料；
- 真机协议研究由 Mako 在明确授权的本地 Debug 会话中临时抓取，不提交仓库。

### 7. HealthKit / Strava / Nutrition / Widgets：按产品需要排队

- HealthKit 后台 Observer Query 可在 HealthKit 新样本到达时唤醒应用，但它不会让
  F618 主动产生数据。若 Apple Watch 或其他来源写入睡眠，可作为交叉证据，不能
  代替戒指同步。
- Strava 上传适合运动导出，不是当前戒指/起床目标的依赖。
- OpenFoodFacts 与 Aster 的餐食功能相关，但应单独做数据许可和质量评审。
- Widget snapshot 的“统一构造展示模型再发布快照”值得参考；当前没有必要复制
  PulseLoop 的卡片工厂。

### 8. Coach：学习工具边界，不迁移实现

PulseLoop 的 Coach 包含多模型客户端、工具注册、数据访问、趋势/相关性/异常分析、
上下文预算、质量警告、待确认写操作、追踪和通知。设计上最有价值的是：模型只能
通过明确工具读本地数据，质量警告进入上下文，写操作先成为待确认动作。

Aster 已经有 MiniPi 协议、工具注册、权限策略、事件日志、本地/远端模型适配和健康
证据包。复制 PulseLoop 的 80 个 Coach 文件会形成第二套代理运行时。只将以下内容
作为 Aster 的审计检查项：工具参数 schema、上下文预算、质量警告、写前确认和工具
调用可见性。

### 9. Views / DesignSystem：不迁移

PulseLoop 的图表、睡眠 hypnogram、卡片排序、分享卡和配对轮播是完整产品实现，但
与 Aster 的信息架构和视觉语言不同。可参考“能力门控”和“来源/实验性标签”，不复制
页面、资源、品牌图、文案或导航结构。

## 适配优先级

| 优先级 | 项目 | 方式 | 原因 |
| --- | --- | --- | --- |
| P0 | 显式 wake 结束原因 | 在 Aster 解码模型中保留 | 是可信起床交互的证据基础 |
| P0 | 连接内 30 分钟刷新策略 | 纯策略 + `CenewBandService` 调度 | 提高睡眠结束数据新鲜度 |
| P0 | 数据新鲜度/来源文案 | Aster 原生实现 | 避免把历史同步结果说成实时 |
| P0 | 测量稳定样本门槛 | 改编算法，不复制 UI | 避免缓存值或运动伪影显示为成功 |
| P1 | 状态恢复和重连清理 | 按 Aster 单驱动简化 | 提高锁屏/系统终止后的可靠性 |
| P1 | 隐私诊断摘要 | 仅元数据、内存优先 | 支持真机排障，不扩大隐私面 |
| P1 | 电量提醒去抖 | Aster 通知策略 | 戒指长期佩戴后有价值 |
| P2 | 多驱动抽象 | 第二个戒指协议进入范围时再做 | 当前做会过度设计 |
| P2 | 图表下采样、Widget、Strava | 独立产品需求驱动 | 与当前目标无直接依赖 |
| 不迁移 | SwiftData、Coach、整套 UI/DesignSystem | 保留 Aster 现有实现 | 重复架构和产品身份 |

## 原始 IMU 与“起床”潜在方案

### 方案 A：现有 F618 的保守证据链（推荐先做）

数据链：显式 type 4 `wake` → 最近同步时间 → 结束后的非零步数桶。

能回答：戒指算法何时结束了睡眠、之后是否有活动。不能回答：是否真的离开床、站立、
走到某个房间。优点是零新硬件、无厂商云、符合当前开源边界。

### 方案 B：Apple Health / 手机活动作交叉证据

若用户已经有 Apple Watch 或其他会写入 HealthKit 的设备，可监听睡眠样本变化并查询
新数据；手机步数/活动也可用于“之后有活动”。它仍然是多来源推断，且 HealthKit
后台交付只在新样本写入时发生，不能保证固定时刻唤醒 Aster。

### 方案 C：厂商闭源 SDK

可接受，但必须先通过以下合同门：

1. 明确支持 Mako 的确切型号和固件；
2. API 返回带时间戳的 X/Y/Z、单位和可配置采样率，而不是只有步数/睡眠结果；
3. iOS 可离线运行，不强制账号、厂商云、广告或分析 SDK；
4. 许可允许 App Store 分发和开源应用调用；公开仓库只放适配接口和安装说明，不提交
   无再分发权的二进制；
5. 连续 30 分钟实测采样无明显断流，工程目标至少 10 Hz，动作分类实验优先 25 Hz；
6. 原始数据默认只在内存短窗处理，用户未主动导出时不持久化。

如果 SDK 只能返回固件处理后的睡眠、步数或“运动状态”，它没有解决原始 IMU 问题。

### 方案 D：授权的 F618 协议研究

只对 Mako 自有设备和官方 App 做可复现命令对照，检查厂商 App 是否存在动作/手势/
原始传感器调试入口。当前公开的 K6/LuckRing 操作码、PulseLoop Roadmap 和 GitHub
代码搜索均未出现原始加速度计命令，因此这条是 `【待验证】`，不能写进产品承诺。

### 方案 E：Colmi R02 实验戒指

这是当前最具体的公开原始 IMU 路径：

- [`aimindseye/colmi-r02-firmware`](https://github.com/aimindseye/colmi-r02-firmware)
  记录 `A1 04 04` 开始、`A1 02` 停止、`A1 03` 加速度计包；库存固件观察约 1 Hz。
- [`Manezki/colmi_client`](https://github.com/Manezki/colmi_client) 提供离线 BLE
  客户端和协议说明。
- [`atc1441/ATC_RF03_Ring`](https://github.com/atc1441/ATC_RF03_Ring) 提供特定
  BlueX RF03 / STK8321 版本的固件研究和高采样改版。

PulseLoop 已支持 Colmi R02 的普通健康协议，但当前主分支没有实现 `A1` 原始流。若
Mako 愿意增加一枚实验戒指，可在独立研究分支验证；库存约 1 Hz 适合粗运动存在性，
不适合承诺精细手势或离床分类。刷写固件必须先核对硬件/固件版本并准备恢复路径，
不能把其他版本镜像直接刷入。

### 方案 F：F618 自定义固件或 OTA

当前没有公开 SoC、拆机、固件镜像、OTA 格式或恢复工具。收益可能最高，但风险、周期
和变砖概率也最高，不进入 Aster MVP。只有取得精确硬件识别、原厂镜像、读回/恢复
路径和测试样机后才能立项。

## 起床检测的产品验收边界

第一阶段不训练模型，只发布两类事实：

- “睡眠已结束（戒指算法）”；
- “睡眠结束后有活动”。

只有获得原始 IMU 后才进入带标签实验。建议至少收集 20 个本人夜晚，用人工按钮记录
真实离床时刻，按整夜而非随机切窗划分训练/验证；产品门槛为每夜误报不超过 1 次、
中位提示延迟不超过 2 分钟，并始终保留“可能已起床”措辞。达不到门槛就只展示事实，
不触发自动提醒或家庭自动化。

## 许可与隐私

PulseLoop 是 CC BY 4.0。直接改编代码时必须保留作者/项目、许可、来源链接、修改说明，
且适配许可不能阻止接收者履行 CC BY 4.0。Aster 应继续采用“小模块、逐文件来源头、
`THIRD_PARTY_NOTICES.md`”方式，不复制品牌资源和真实健康数据。

本次报告没有把 APK、反编译源码、抓包、设备 UUID、API Key 或个人健康记录放进仓库。

## 限制

- 当前审阅基于 2026-09-01 的公开源码快照；上游后续可能变化。
- 没有在本轮对 PulseLoop 全部 86 个测试做重新构建，也没有用 Mako 的戒指重新跑
  实时抓包。
- F618 无原始 IMU 是“当前公开协议/代码未暴露”的结论，不等于芯片物理上没有
  加速度计。
- Colmi 和其他硬件的公开结果不能外推到 Mako 的 TK18/F618。
