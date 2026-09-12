# AGENTS.md

给在这个仓里干活的 agent（Codex / Claude Code / 其他）的入口规则。**10 行以内能读完的部分就是全部硬要求。**

## 铁律

1. **说"完成"之前必须先跑** `scripts/check-hard.sh`，并把输出贴进回复。
2. **没有证据不算完成。** 证据 = 命令输出 + （碰 UI 时）截图 + 一句明确结论。
3. **退出码 0 不等于验证过。** 测试被跳过也是 0；空测试套件也是 0。检查脚本已内置这两种检测，别绕过它。
4. **别让人替你验证。** 不要说"你打开看看"、"帮我贴一下报错"——你自己跑得到。
5. **改动拆小。** 一个 PR 讲清楚一件事，方便回滚和定位。

## 怎么验证

- 硬门禁（每次必跑）：`scripts/check-hard.sh`
- 走真实用户路径（碰 UI 时）：见 `skills/verify-aster/SKILL.md`
- 屏幕怎么找：见 `skills/verify-aster/features/map.md`

## 架构硬约束（CI 会拦，不是建议）

- **`AsterCore` 是纯逻辑层**：只许依赖 Foundation 这类纯库，**不许** import UIKit / SwiftUI / AppKit / HealthKit / CoreBluetooth / WatchKit。平台能力属于 app 层（`Aster/Aster/*Service.swift`）。
- **不许提交密钥**。走环境变量或 Keychain。

这两条由 `scripts/check-hard.sh` 强制，CI 红了不准合。

## 约定（软规则，尽量遵守）

- 新增屏幕时补 `.accessibilityIdentifier("…")`，命名抄 Coach 那套（见 feature map）。否则后续 agent 没法在模拟器里稳定定位它。
- 改了导航结构或新增屏幕 → 同步更新 `skills/verify-aster/features/map.md`。
- 软规则会被忘记，所以**凡是能变成 `check-hard.sh` 里一条硬检查的，就别只写在这里**。
  每次你在 review 里重复说同一句话，就该考虑把它变成硬检查。
