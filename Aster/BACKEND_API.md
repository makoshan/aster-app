# Aster 网络接口约定

> 本文档只描述可选兼容接口。本开源仓库不包含后端实现、部署配置或任何服务端凭据。
> `PULSE_DIARY_API_BASE_URL` 和相关服务地址保持为空时，App 不会调用这些可选接口。

## Google Health：无 Aster 后端

Google Health 不使用 `PULSE_DIARY_API_BASE_URL`，也没有 Aster 移动授权、
token exchange、摘要或断开接口。iOS 使用原生 OAuth Client ID、PKCE 和系统浏览器，
直接访问以下 Google 官方端点：

- `accounts.google.com/o/oauth2/v2/auth`
- `oauth2.googleapis.com/token`
- `health.googleapis.com/v4/users/me/...`
- `oauth2.googleapis.com/revoke`

access token 与 refresh token 以 `WhenUnlockedThisDeviceOnly` 保存到本机 Keychain；
39 项响应的解析、空状态分类和摘要计算均在 App 进程内完成。Aster 服务器不会
接收 Google 授权码、token 或健康数据。

发布前必须创建类型为 iOS 的 Google OAuth 客户端，并在 Target Build Settings 设置：

```text
PULSE_DIARY_GOOGLE_HEALTH_CLIENT_ID=<client-id>.apps.googleusercontent.com
PULSE_DIARY_GOOGLE_HEALTH_CALLBACK_SCHEME=com.googleusercontent.apps.<client-id-prefix>
```

回调 URI 由 App 固定构造为
`com.googleusercontent.apps.<client-id-prefix>:/oauth2redirect`。客户端不包含
`client_secret`。仓库默认把 Client ID 留空，因此未配置时不会发起 Google 授权。

## 可选建议服务

`PULSE_DIARY_API_BASE_URL` 在 Debug 与 Release 均默认为空，App 不会向 Aster
建议服务发送健康摘要。用户选择 BYOK AI 时，请求直接发送到用户选择的模型服务。

## 每日 Agent 建议

`POST /v1/insights/daily`

请求：

```json
{
  "health": {
    "sleepMinutes": 408,
    "hrvMilliseconds": 62,
    "restingHeartRate": 54,
    "steps": 8426
  },
  "calendar": {
    "totalEvents": 5,
    "eventsBeforeNoon": 3,
    "nextEventTitle": "产品评审",
    "nextEventStart": "2026-07-29T10:00:00Z"
  },
  "locale": "zh-CN"
}
```

字段可能为 `null`，表示 HealthKit 或日历没有返回对应数据。服务端不应把缺失值解释为零。

响应：

```json
{
  "title": "今日 Agent 建议",
  "body": "上午会议较集中，下午 4:30 安排 15 分钟轻量散步。",
  "evidence": ["睡眠", "日历", "恢复"]
}
```

## 餐食识别

`POST /v1/meals/analyze`

兼容接口保留 Content-Type 为 `multipart/form-data` 的约定，但当前隐私策略下客户端不会调用它；餐食照片固定在设备端通过 Apple Vision 识别。

响应：

```json
{
  "title": "午餐",
  "items": [
    {
      "name": "三文鱼饭",
      "quantity": 1,
      "unit": "份",
      "caloriesPerUnit": 650,
      "confidence": 0.86
    }
  ]
}
```

识别结果在客户端始终保持“待确认”状态，用户确认后才能保存。Cloudflare 与本地服务均返回 `503 on_device_fallback`，不会读取或保存图片。

## 状态码与超时

- 所有成功响应必须使用 `2xx`。
- JSON 字段使用 camelCase，日期使用 ISO 8601。
- 客户端请求超时为 20 秒，资源超时为 30 秒。
- 非 `2xx`、解码失败或网络错误都会回退到已有本地内容。

## 安全与隐私

- 生产环境必须使用 HTTPS；明文 HTTP 仅限本机开发地址。
- 不要把 OpenAI Key、数据库密钥或服务端共享密钥放进 App Bundle。
- 推荐由业务后端签发短期会话令牌，并结合 Sign in with Apple 与 App Attest/DeviceCheck。
- 餐食图片应设置短保留期；健康与日历摘要应按目的最小化存储，并提供删除机制。
- 服务端日志不得记录原始健康载荷、图片二进制或鉴权令牌。
