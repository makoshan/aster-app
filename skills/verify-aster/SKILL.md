---
name: verify-aster
description: 在真机模拟器上把 Aster 跑起来、走一条真实用户路径、留下证据。当你要确认某个改动"真的работ"、复现一份 bug 报告、或在说"完成"之前自证时使用。触发词：验证、verify、跑一下看看、复现、这个改动生效了吗、截图证明。
---

# verify-aster：不靠人当验证器

## 这个 skill 存在的理由

没有它的时候，验证链是这样的：你改代码 → 让人打开模拟器 → 人看到不对 → 人贴截图/报错 → 你再猜。
**人是瓶颈，而且没法并行。**

有了它，你自己开模拟器、自己点、自己截图、自己判断。人只看结论。

## 铁律

1. **没有证据不准说"完成"。** 证据 = 命令输出 + 截图 + 明确的通过/失败判断。
2. **退出码 0 不等于验证过了。** 测试被 skip 也是 0。见 `scripts/check-hard.sh` 里的跳过检测。
3. **不要让用户帮你贴 console。** 你自己拿得到。

## 两层验证，按顺序做

### 第一层：硬门禁（快，先跑，红了别往下走）

```bash
scripts/check-hard.sh
```

包含：AsterCore 架构纯度、密钥扫描、`swift build` + `swift test`（带跳过检测）。
单独跑某一项：`scripts/check-hard.sh purity|secrets|core`。

**这层红了就停**，先修，别去开模拟器浪费时间。

### 第二层：模拟器上走真实路径

只有当改动碰到 UI 或端到端行为时才需要。

#### A. 已有自动化路径（优先复用，别重造）

Coach 流式回复已有完整端到端脚本：

```bash
Aster/scripts/run_coach_e2e.sh
```

它已处理好三件事：首启状态清理（卸载 app 防止上轮对话污染断言）、env 双通道（文件打底 + 进程环境覆盖，因为 xcodebuild 往 UI test runner 转发 env 不可靠）、**跳过检测**。
换模拟器：`ASTER_E2E_SIMULATOR="iPhone 17 Pro" Aster/scripts/run_coach_e2e.sh`

#### B. 交互式走查（没有现成脚本时）

关键事实（2026-09-12 核实）：

| 项 | 值 |
|---|---|
| scheme | `Aster` |
| bundle id | `org.example.aster` |
| 默认模拟器 | `iPhone 17 Pro` |
| 根导航 | 5 个 tab，见 `features/map.md` |
| tab 选择器 | `rootTab_<tab>`，如 `rootTab_coach` |

步骤：

```bash
# 1. 构建到模拟器
xcodebuild build -project Aster/Aster.xcodeproj -scheme Aster \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -derivedDataPath build-sim

# 2. 装 + 起
xcrun simctl install booted build-sim/Build/Products/Debug-iphonesimulator/Aster.app
xcrun simctl launch booted org.example.aster
```

起来之后用 iOS 模拟器控制工具走查：先 `inspect` 拿无障碍树（比截图更准地知道能点什么、控件是什么状态），按 `features/map.md` 找到目标屏幕，`tap` 它的 frame 中心，再 `screenshot` 留证。
**先 inspect 再 tap，别盯着截图猜坐标。**

#### C. 收尾（每次必做）

```bash
xcrun simctl uninstall booted org.example.aster
```

不卸载，下一轮会带着上一轮的状态跑，断言会被污染 —— 这正是 `run_coach_e2e.sh` 开头就卸载的原因。

## 证据格式

回报时贴这三样，缺一不可：

```
1. 硬门禁：scripts/check-hard.sh → 通过 / 失败（贴关键行）
2. 走了哪条路径：<tab> → <屏幕> → <操作>
3. 结果：截图 + 一句话结论（符合预期 / 不符合，哪里不符合）
```

## 已知缺口（别假装没有）

- **无障碍标识稀疏。** 只有 Coach 流完整埋点（`coachPromptField` / `coachSendButton` / `coachStreamingBubble` / `coachAssistantBubble` / `coachThinkingIndicator` / `coachErrorBanner`）。其他屏幕几乎没有稳定选择器，走查只能靠无障碍树里的文案定位，**语言一切换就会脆**。
  → 碰到没有标识的屏幕，顺手补一个 `.accessibilityIdentifier("…")` 再验证，按 Coach 那套命名。
- **UI 测试只有一条**（`AsterUITests/CoachStreamingUITests`）。其他路径目前只能交互式走查。

## 维护

改了导航结构或新增屏幕 → 同步更新 `features/map.md`，否则下一个 agent 会在模拟器里瞎点。
