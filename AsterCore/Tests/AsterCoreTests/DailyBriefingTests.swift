import Foundation
import Testing
@testable import AsterCore

@Suite("Daily briefing")
struct DailyBriefingTests {
    private let calendar = Calendar.autoupdatingCurrent

    private func morning(hour: Int = 8) -> Date {
        calendar.date(
            bySettingHour: hour,
            minute: 0,
            second: 0,
            of: Date(timeIntervalSince1970: 1_800_000_000)
        ) ?? Date(timeIntervalSince1970: 1_800_000_000)
    }

    private func weather(
        condition: WeatherCondition = .thunderstorm,
        apparentHigh: Double? = 41.2,
        low: Double? = 28,
        precipitation: Int? = 80,
        observedAt: Date
    ) -> WeatherSnapshot {
        WeatherSnapshot(
            observedAt: observedAt,
            condition: condition,
            apparentHighCelsius: apparentHigh,
            highCelsius: 38,
            lowCelsius: low,
            precipitationProbability: precipitation
        )
    }

    private func insight(
        title: String = "今天优先给身体留出余量",
        body: String = "昨晚睡了 7 小时 50 分，恢复分 53。",
        action: String? = "室内做 15 分钟拉伸",
        generatedAt: Date
    ) -> AgentInsightSnapshot {
        AgentInsightSnapshot(
            insight: DailyInsightResponse(
                title: title,
                body: body,
                evidence: ["睡眠", "恢复"],
                findings: [],
                actions: action.map { [InsightAction(title: $0, detail: nil)] } ?? []
            ),
            generatedAt: generatedAt,
            providerLabel: "DeepSeek",
            sharedFields: ["睡眠时长", "恢复分", "今日天气（不含位置坐标）"],
            dataDigest: "d"
        )
    }

    // MARK: - 坐标粗化

    @Test("坐标离开设备前被压到约 11 公里的网格")
    func coordinatesLeaveTheDeviceCoarse() {
        let precise = CoarseCoordinate(latitude: 23.129_112, longitude: 113.264_385)

        // 1 位小数 ≈ 11 公里：够查天气，不够指向某个地址。
        #expect(precise.latitude == 23.1)
        #expect(precise.longitude == 113.3)
        #expect(precise.isPlausible)
        #expect(!CoarseCoordinate(latitude: 200, longitude: 0).isPlausible)
    }

    // MARK: - 天气

    @Test("WMO 代码映射到会改变建议的那几类天气")
    func weatherCodesMapToActionableConditions() {
        #expect(WeatherCondition(wmoCode: 0) == .clear)
        #expect(WeatherCondition(wmoCode: 95) == .thunderstorm)
        #expect(WeatherCondition(wmoCode: 71) == .snow)
        #expect(WeatherCondition(wmoCode: 61) == .rain)
        #expect(WeatherCondition(wmoCode: 999) == .unknown)

        // 雨雪雷把户外建议直接否掉；晴和多云不否。
        #expect(WeatherCondition.thunderstorm.discouragesOutdoorActivity)
        #expect(WeatherCondition.snow.discouragesOutdoorActivity)
        #expect(!WeatherCondition.clear.discouragesOutdoorActivity)
        #expect(!WeatherCondition.unknown.discouragesOutdoorActivity)
    }

    @Test("天气摘要能按显式英语生成，不回读全局中文")
    func weatherSummaryUsesExplicitEnglish() {
        let snapshot = weather(observedAt: morning())

        #expect(snapshot.condition.title(language: .english) == "Thunderstorms")
        #expect(snapshot.summaryLine(language: .english).contains("Feels-like high 41.2°C"))
        #expect(snapshot.summaryLine(language: .english).contains("Precipitation chance 80%"))
        #expect(snapshot.summaryLine(language: .english).range(of: "[一-龥]", options: .regularExpression) == nil)
    }

    @Test("过期的天气不会被拿来写今天的建议")
    func staleWeatherIsRejected() {
        let now = morning()
        let fresh = weather(observedAt: now.addingTimeInterval(-3_600))
        let stale = weather(observedAt: now.addingTimeInterval(-12 * 3_600))

        #expect(fresh.isFresh(at: now))
        #expect(!stale.isFresh(at: now))

        // 早上抓的雷阵雨到晚上还拿来写建议，用户看窗外是晴天。
        var state = AsterState.production
        state.mergeHealthHistory([
            DailyHealthRecord(
                date: calendar.startOfDay(for: now),
                sleepMinutes: 470,
                hrvMilliseconds: 58,
                hrvMethod: .sdnn,
                sources: ["Apple Health"]
            ),
        ])
        #expect(
            AgentInsightInput.make(from: state, weather: stale, at: now).weather == nil
        )
        #expect(
            AgentInsightInput.make(from: state, weather: fresh, at: now).weather != nil
        )
    }

    @Test("发给模型的是天气结论，不是坐标")
    func promptCarriesConditionsNotCoordinates() throws {
        let now = morning()
        var state = AsterState.production
        state.mergeHealthHistory([
            DailyHealthRecord(
                date: calendar.startOfDay(for: now),
                sleepMinutes: 470,
                hrvMilliseconds: 58,
                hrvMethod: .sdnn,
                sources: ["Apple Health"]
            ),
        ])
        let input = AgentInsightInput.make(
            from: state,
            weather: weather(observedAt: now),
            at: now
        )
        let payload = AgentInsightPrompt.userMessage(for: input)

        #expect(payload.contains("雷阵雨"))
        #expect(payload.contains("discouragesOutdoor"))
        // 坐标一位都不能出现在请求体里。
        #expect(!payload.contains("latitude"))
        #expect(!payload.contains("23.1"))
        #expect(input.sharedFieldNames.contains("今日天气（不含位置坐标）"))
    }

    @Test("Open-Meteo 的响应解析成快照")
    func decodesOpenMeteoResponse() throws {
        let json = """
        {"daily":{"time":["2026-08-05"],"weather_code":[95],
        "temperature_2m_max":[38.0],"temperature_2m_min":[28.0],
        "apparent_temperature_max":[41.2],"precipitation_probability_max":[80]}}
        """
        let now = morning()
        let snapshot = try #require(
            JSONDecoder()
                .decode(OpenMeteoDailyForecast.self, from: Data(json.utf8))
                .snapshot(at: now)
        )

        #expect(snapshot.condition == .thunderstorm)
        #expect(snapshot.apparentHighCelsius == 41.2)
        #expect(snapshot.precipitationProbability == 80)
        #expect(snapshot.isHot)
        #expect(snapshot.summaryLine.contains("雷阵雨"))
        #expect(snapshot.summaryLine.contains("降水概率 80%"))
    }

    @Test("真实响应里的多余字段不会让解析失败")
    func decodesRealWorldResponse() throws {
        // 2026-08-05 从 api.open-meteo.com 抓的原样响应。真实返回里有
        // daily_units、elevation、generationtime_ms 这些我们不关心的键，
        // 解码必须视而不见，而不是整条崩掉。
        let json = """
        {"latitude":23.093145,"longitude":113.253136,"generationtime_ms":0.133,\
        "utc_offset_seconds":28800,"timezone":"Asia/Shanghai",\
        "timezone_abbreviation":"GMT+8","elevation":13.0,\
        "daily_units":{"time":"iso8601","weather_code":"wmo code",\
        "temperature_2m_max":"°C","temperature_2m_min":"°C",\
        "apparent_temperature_max":"°C","precipitation_probability_max":"%"},\
        "daily":{"time":["2026-08-05"],"weather_code":[3],\
        "temperature_2m_max":[31.6],"temperature_2m_min":[25.7],\
        "apparent_temperature_max":[36.8],"precipitation_probability_max":[49]}}
        """
        let snapshot = try #require(
            JSONDecoder()
                .decode(OpenMeteoDailyForecast.self, from: Data(json.utf8))
                .snapshot(at: morning())
        )

        #expect(snapshot.condition == .cloudy)
        #expect(snapshot.apparentHighCelsius == 36.8)
        // 体感 36.8°C 越过了 33°C，建议里该提避开正午和补水。
        #expect(snapshot.isHot)
        #expect(!snapshot.condition.discouragesOutdoorActivity)
        // 49% 不到 30% 的显示门槛之上但确实存在——低于 30 才不显示。
        #expect(snapshot.summaryLine.contains("降水概率 49%"))
        #expect(snapshot.summaryLine.contains("体感最高 36.8°C"))
    }

    @Test("缺字段的响应不会补造数值")
    func partialForecastOmitsMissingFields() throws {
        let json = #"{"daily":{"time":["2026-08-05"],"weather_code":[1]}}"#
        let snapshot = try #require(
            JSONDecoder()
                .decode(OpenMeteoDailyForecast.self, from: Data(json.utf8))
                .snapshot(at: morning())
        )

        #expect(snapshot.condition == .clear)
        #expect(snapshot.apparentHighCelsius == nil)
        #expect(snapshot.precipitationProbability == nil)
        // 没有温度就只说天气，不写「体感 0°C」。
        #expect(snapshot.summaryLine == "晴")
        #expect(!snapshot.isHot)
    }

    // MARK: - 文案

    @Test("有当天的 AI 分析时，通知说的就是分析里的原话")
    func agentInsightDrivesTheNotification() throws {
        let now = morning()
        let briefing = try #require(
            DailyBriefingComposer.compose(
                insight: insight(generatedAt: now.addingTimeInterval(-600)),
                weather: weather(observedAt: now),
                sleepMinutes: 470,
                recoveryScore: 53,
                now: now
            )
        )

        #expect(briefing.title == "今天优先给身体留出余量")
        #expect(briefing.body.contains("7 小时 50 分"))
        // 说完结论不说该做什么，通知就只是个感叹。
        #expect(briefing.body.contains("室内做 15 分钟拉伸"))
        #expect(briefing.origin == .agentAssisted)
        #expect(briefing.providerLabel == "DeepSeek")
    }

    @Test("昨天的分析不冒充今天的结论")
    func yesterdaysInsightFallsBackToLocalCopy() throws {
        let now = morning()
        let briefing = try #require(
            DailyBriefingComposer.compose(
                insight: insight(generatedAt: now.addingTimeInterval(-26 * 3_600)),
                weather: weather(observedAt: now),
                sleepMinutes: 470,
                recoveryScore: 53,
                now: now
            )
        )

        #expect(briefing.origin == .localRule)
        #expect(briefing.providerLabel == nil)
        #expect(briefing.body.contains("雷阵雨"))
        // 下雨天不给户外建议。
        #expect(briefing.body.contains("室内"))
    }

    @Test("本机版本的天气句里带上城市名")
    func localBriefingIncludesPlaceNameWhenPresent() throws {
        let now = morning()
        let named = weather(observedAt: now).withPlaceName("杭州")
        let briefing = try #require(
            DailyBriefingComposer.compose(
                insight: nil,
                weather: named,
                sleepMinutes: nil,
                recoveryScore: nil,
                now: now
            )
        )

        #expect(briefing.body.contains("今天杭州"))

        // 没有地名时照样发，只是少一个字，不会因为地名查不到就整条消息消失。
        let unnamed = weather(observedAt: now)
        let unnamedBriefing = try #require(
            DailyBriefingComposer.compose(
                insight: nil,
                weather: unnamed,
                sleepMinutes: nil,
                recoveryScore: nil,
                now: now
            )
        )
        #expect(unnamedBriefing.body.contains("今天雷阵雨"))
    }

    @Test("地名只出现在本机拼的正文里，绝不会进入发给模型的 WeatherContext")
    func placeNameNeverReachesTheModel() {
        var state = AsterState.production
        state.mergeHealthHistory([
            DailyHealthRecord(
                date: calendar.startOfDay(for: morning()),
                sleepMinutes: 470,
                hrvMilliseconds: 58,
                hrvMethod: .sdnn,
                sources: ["Apple Health"]
            ),
        ])
        let named = weather(observedAt: morning()).withPlaceName("杭州")
        let input = AgentInsightInput.make(
            from: state,
            weather: named,
            at: morning()
        )
        let payload = AgentInsightPrompt.userMessage(for: input)

        #expect(!payload.contains("杭州"))
        #expect(!payload.contains("placeName"))
    }

    @Test("没有分析也没有天气和读数时，宁可不发")
    func nothingToSayMeansNoNotification() {
        #expect(
            DailyBriefingComposer.compose(
                insight: nil,
                weather: nil,
                sleepMinutes: 0,
                recoveryScore: nil,
                now: morning()
            ) == nil
        )
    }

    @Test("正文截断落在句号上，不留半句话")
    func longBodyIsTruncatedAtASentence() throws {
        let long = String(repeating: "这是一句很长的说明。", count: 40)
        let briefing = try #require(
            DailyBriefingComposer.compose(
                insight: insight(body: long, generatedAt: morning()),
                weather: nil,
                sleepMinutes: nil,
                recoveryScore: nil,
                now: morning()
            )
        )

        #expect(briefing.body.count <= DailyBriefing.bodyLimit)
        #expect(briefing.body.hasSuffix("。"))
    }

    // MARK: - 触发时机

    private func conditions(
        isEnabled: Bool = true,
        isMockAccount: Bool = false,
        notificationsAuthorized: Bool = true
    ) -> DailyBriefingPolicy.Conditions {
        DailyBriefingPolicy.Conditions(
            isEnabled: isEnabled,
            isMockAccount: isMockAccount,
            notificationsAuthorized: notificationsAuthorized
        )
    }

    @Test("开关关闭、模拟账户、没有通知权限都不推")
    func briefingStaysOffByDefault() {
        for condition in [
            conditions(isEnabled: false),
            conditions(isMockAccount: true),
            conditions(notificationsAuthorized: false),
        ] {
            #expect(
                !DailyBriefingPolicy.shouldDeliver(
                    conditions: condition,
                    lastDeliveredAt: nil,
                    now: morning()
                )
            )
        }
    }

    @Test("只在上午推：太早会吵醒人，过了中午就没意义")
    func briefingOnlyFiresInTheMorningWindow() {
        #expect(
            !DailyBriefingPolicy.shouldDeliver(
                conditions: conditions(),
                lastDeliveredAt: nil,
                now: morning(hour: 6)
            )
        )
        #expect(
            DailyBriefingPolicy.shouldDeliver(
                conditions: conditions(),
                lastDeliveredAt: nil,
                now: morning(hour: 7)
            )
        )
        #expect(
            !DailyBriefingPolicy.shouldDeliver(
                conditions: conditions(),
                lastDeliveredAt: nil,
                now: morning(hour: 13)
            )
        )
    }

    @Test("一天只推一条，后台多次唤醒不会连发")
    func briefingIsDeduplicatedPerDay() {
        let now = morning(hour: 9)
        #expect(
            !DailyBriefingPolicy.shouldDeliver(
                conditions: conditions(),
                lastDeliveredAt: now.addingTimeInterval(-3_600),
                now: now
            )
        )
        // 隔天再来一条。
        #expect(
            DailyBriefingPolicy.shouldDeliver(
                conditions: conditions(),
                lastDeliveredAt: now.addingTimeInterval(-24 * 3_600),
                now: now
            )
        )
    }

    @Test("简报在提醒记录里能看出是谁写的")
    func inboxRecordKeepsAttribution() {
        let record = DeliveredReminder(
            requestIdentifier: "pulse.reminder.daily-briefing",
            kind: .dailyBriefing,
            title: "今天优先给身体留出余量",
            body: "昨晚睡了 7 小时 50 分。",
            deliveredAt: morning(),
            origin: .agentAssisted,
            providerLabel: "DeepSeek"
        )

        #expect(record.kind.displayName == "每日简报")
        #expect(record.originLabel.contains("DeepSeek"))
        #expect(record.kind.notificationDestination == .reminderInbox)
        // 简报是现场算出来的，不能挂固定闹钟。
        #expect(WellnessReminderPlan.slots(for: .dailyBriefing).isEmpty)
    }
}
