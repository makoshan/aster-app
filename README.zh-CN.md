# Aster（星律）

简体中文 | [English](README.md)

Aster 是一款面向 iOS 17+ 的原生 SwiftUI 健康伴侣。核心原则是本地保存、按需申请系统权限、由用户决定披露什么数据，以及用户自带 API Key（BYOK）。

这是 2026-08-21 制作的隐私净化开源副本。它从全新的 Git 历史开始，没有复制私有开发仓库及其提交历史。

## 这个仓库包含什么

- `Aster/`：iOS SwiftUI App 与 Xcode 工程。
- `AsterCore/`：健康模型、本地规则、证据边界和测试组成的 Swift Package。
- App 图片、本地化文本、呼吸引导音频，以及可选网络接口约定。

## 明确没有复制什么

- 原私有仓库的 Git 历史。
- 后端部署、部署密钥、网站、原型、Android 工程和内部报告。
- APK/XAPK、反编译 App 源码、私人抓包、日志、凭据、OAuth plist、导出的 App 和构建产物。仓库只包含一份基于公开资料、保留署名的 Cenew F618 线协议干净实现。
- 个人 Apple Team ID、个人 Bundle ID、Google OAuth Client ID、私有域名、Tailnet 主机、局域网地址和真实 API 配置。

## 依赖和外部服务

仓库没有第三方 SDK、二进制 Framework、CocoaPods 或外部 Swift Package 依赖。App 使用 SwiftUI、HealthKit、Vision、CryptoKit、Keychain、EventKit、CoreBluetooth、CloudKit、AuthenticationServices 等 Apple 平台能力。LuckRing 支持直接由仓库中经过审查的 Swift 源码编译，不是捆绑的厂商 SDK；改编部分及 CC BY 4.0 署名见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

“没有第三方 SDK”不等于“完全不访问第三方网络服务”。以下功能可以直接调用公开 HTTP API：

| 服务 | 什么时候访问 | 会发送什么 | 默认状态 |
| --- | --- | --- | --- |
| Cenew F618 / LuckRing | 用户点击扫描、允许蓝牙权限并选择附近戒指后 | 蓝牙指令，以及戒指计算所需的个人资料；不会发起互联网请求 | 用户扫描前不启用 |
| Apple HealthKit | 用户授予系统权限后 | 只在 App 进程内读取 | 可用，但必须授权 |
| Google Health API | 用户配置 OAuth 并主动连接账号后 | OAuth 数据和所请求的健康记录，设备与 Google 直连 | 未配置时关闭 |
| BYOK AI 服务商 | 用户选择服务商、填写 Key 并发送问题后 | 当前问题，以及用户本次明确授权的数据或图片 | 默认离线本地模式 |
| 自托管 OpenAI-compatible 服务 | 用户配置回环、私有局域网或 HTTPS 地址后 | 与 BYOK AI 相同 | 未配置时关闭 |
| Open-Meteo | 用户启用天气上下文并允许定位后 | 查询预报所需的坐标 | 必须授权 |
| 可选 Aster-compatible 后端 | 仅当配置了非空后端地址 | `Aster/BACKEND_API.md` 定义的摘要 | 默认关闭 |

服务商预设只是 URL 便捷项，不是内置 SDK，也不代表背书。各服务商自己的条款、数据保留规则、地区可用性和费用仍然适用。

## 隐私边界

- 生产模式首次启动不会生成示例健康历史。
- 健康记录、对话和用户手动输入记录会加密保存在 App 沙盒中。
- API Key 和 Google OAuth token 保存在设备 Keychain。
- HealthKit 派生数据不会同步到 iCloud；当前发布策略关闭 iCloud 同步。
- 健康、日历、相机、麦克风、语音识别、定位、运动、照片和蓝牙权限，只会在用户操作后申请。
- LuckRing 数据通过蓝牙直读，不需要厂商账号或厂商云。Aster 只把电量、固件、步数、距离、心率、血氧和睡眠等标准化事实写入本地加密状态，不保存原始蓝牙包。
- LuckRing 连接诊断最多只在内存中保留 200 条白名单运行事件。只有用户点击导出后才生成临时 JSON，且不包含标识符、健康值、个人资料、原始包或 API 配置。
- Google Health 使用 iOS OAuth Client、PKCE 和系统浏览器；App 中不应存在 Google Client Secret。
- 云端 AI 默认关闭。披露所选健康数值或附加图片前，App 会再显示一次独立授权步骤。
- 餐食图片默认使用 Apple Vision 在设备端处理；可选餐食服务地址默认为空。
- App 提供健康管理参考，不是医疗器械，不诊断、不处方，也不能替代专业医疗服务。

一旦启用外部服务，数据边界就会改变。启用前应阅读对应服务商的隐私政策。

## 配置说明

源码中的项目专用网络配置全部为空：

| Build Setting | 用途 | 仓库中的值 |
| --- | --- | --- |
| `PULSE_DIARY_API_BASE_URL` | 可选 Aster-compatible 摘要后端 | 空 |
| `PULSE_DIARY_APP_TOKEN` | 可选后端 token，通常构建时通过 `ASTER_APP_TOKEN` 提供 | 未提交 token |
| `PULSE_DIARY_MEAL_VISION_URL` | 可选餐食分析地址 | 空 |
| `PULSE_DIARY_GOOGLE_HEALTH_CLIENT_ID` | Google iOS OAuth Client ID | 空 |
| `PULSE_DIARY_GOOGLE_HEALTH_CALLBACK_SCHEME` | 反转后的 Google iOS OAuth Client ID | 空 |

不要把生产密钥写进 `project.pbxproj`、plist、源码、截图、Issue 或提交。`.gitignore` 已忽略本地 `.xcconfig`、签名材料、OAuth plist 和常见密钥文件扩展名。

如果密钥曾经进入提交历史，只删除当前文件没有用：必须立即轮换密钥，并重写或替换受影响的公开历史。

## 构建

要求：

- macOS，Xcode 26 或更高版本。
- Swift 6.2 或更高版本。
- App Target 为 iOS 17 或更高版本。

打开 `Aster/Aster.xcodeproj`，选择 `Aster` Scheme 和一台 iPhone 模拟器，然后构建运行。

要在真实 iPhone 上运行：

1. 把 `org.example.aster` 换成你控制的 Bundle ID。
2. 选择你自己的 Apple Developer Team。
3. 为该 App ID 和 Provisioning Profile 开启 HealthKit。
4. 只配置你确实准备测试的外部服务。
5. 在设备上亲自授予权限；模拟器构建成功不等于真机权限可用。

### LuckRing / Cenew F618

不需要原厂 App APK、厂商账号、API Key 或闭源 SDK。在真实 iPhone 上进入 **设置 → 数据来源 → LuckRing**，点击 **扫描戒指**，然后选择附近设备。连接后 Aster 会读取电量与固件，并依次同步活动、睡眠、心率和血氧四类历史。

管理页会区分固件明确的睡眠结束标记与不完整数据流，只把结束后的非零活动显示为佐证，并始终说明这不等于确认离床。App 存活且戒指连接时，历史刷新最多每 30 分钟一次；单次心率会经过预热和稳定性门槛后才保存。

目前只支持暴露 Cenew F618 Service 以及 B001/B002 特征的设备。安装、删除、排障和真机验收步骤见 [docs/guides/luckring.zh-CN.md](docs/guides/luckring.zh-CN.md)；协议细节和证据边界见 [docs/protocols/cenew-f618.md](docs/protocols/cenew-f618.md)；当前真机门槛见 [起床证据验证记录](docs/validation/luckring-wake-evidence.md)。

## 测试

```sh
swift test --package-path AsterCore
xcodebuild \
  -project Aster/Aster.xcodeproj \
  -scheme Aster \
  -configuration Debug \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

2026-08-21 的导出验证结果：

- AsterCore：77 个 Suite、728 项测试全部通过。
- iOS：通用模拟器无签名构建成功。
- 静态扫描：未发现复制进来的个人服务地址、OAuth Client ID、Apple Team ID、私钥特征、凭据文件、导出 App 或第三方 SDK 引用。

这些结果不证明真实 iPhone 权限、Google 同意流程、外部 API 响应、通知送达、蓝牙行为、App Store 审核，也不自动证明每个图片和音频素材都拥有再分发权。

2026-08-31 的 LuckRing 集成验证结果：

- LuckRing 与本地化定向回归共 48 项测试通过，覆盖分包、指令、解码、同步进度、交互状态、持久化、删除和中英文占位符。
- 完整 iOS 模拟器 Target 已成功构建 arm64 与 x86_64 两种架构。
- AsterCore 全量运行了 765 项测试；仍有 13 个与本次集成无关、原先已经存在的 Mini-Pi/AHDS 问题。LuckRing 和本地化 Suite 均可单独通过。
- Mako 已确认实体戒指能够连接并返回数据；数值逐项准确性、断线恢复和完整 24 小时记录仍需按验收清单验证，通过前不应宣称某个具体型号已完整支持。

2026-09-02 的 LuckRing 起床证据验证结果：

- Cenew 定向回归共 10 个 Suite、53 项测试全部通过，覆盖显式睡眠结束、保守起床证据、刷新限频、稳定心率和诊断隐私。
- 完整 iOS 模拟器 Target 无签名构建成功。
- AsterCore 全量运行 87 个 Suite、781 项测试；53 项 Cenew 测试通过，仍有同样的 13 个无关 Mini-Pi/AHDS 既有问题（12 个提醒疲劳预期、1 个缺失 AHDS golden fixture）。
- 已配对 iPhone 在线，但本机 Xcode 账号凭据不可用且开发证书失效，因而未完成签名安装。连续三晚、厂商 SDK 合同和 Colmi 实机实验仍待外部条件满足，本文不把它们写成已完成。

## 公开发布前还要做什么

- 确认每个图片和音频素材都拥有公开再分发权。
- 补齐分发渠道要求的公开隐私政策、服务条款、数据删除说明和外部服务商披露。
- 对最终提交及其完整历史再运行一次独立密钥扫描。
- 使用非个人测试账号，在真实 iPhone 上验证权限和数据删除。
- 不要在截图、Fixture、Issue 或 CI 日志中使用生产健康账号或可复用 API Key。

## 网络接口约定

`Aster/BACKEND_API.md` 只是可选兼容接口约定。本仓库不包含后端实现或部署凭据；后端 URL 保持为空时，这条路径不会启用。

## 安全问题反馈

不要在公开 Issue 中附带 token、健康记录、私人账号截图或漏洞利用细节。请私下联系仓库所有者；如果凭据已经暴露，应立即轮换。

## 许可证

除文件或 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 另有说明外，代码和文档使用 MIT License，见 [LICENSE](LICENSE)。改编的 Cenew F618/LuckRing 协议部分使用 CC BY 4.0。正式公开前仍需确认媒体素材的再分发权。
