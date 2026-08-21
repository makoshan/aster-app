import Foundation

/// 天气。
///
/// 「今天体感 41°C 且有雷阵雨，建议就在室内拉伸」——这句话里真正有用的
/// 不是天气本身，而是天气把哪条建议否掉了。恢复分再高，外面下暴雨时
/// 「去跑 30 分钟」也是一条没法执行的建议。
///
/// 拿天气要付出的代价是位置。这里的做法是：坐标离开设备之前先四舍五入
/// 到 1 位小数（约 11 公里），够查天气，不够定位到人。整段功能跟着每日
/// 分析的开关一起开关，关掉就一次请求都不会发。
public struct CoarseCoordinate: Codable, Equatable, Sendable {
    /// 11 公里量级的网格。天气在这个尺度上几乎没有差别，
    /// 但足以让坐标不再指向某个具体地址。
    public static let decimals = 1

    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = Self.round(latitude)
        self.longitude = Self.round(longitude)
    }

    private static func round(_ value: Double) -> Double {
        let factor = pow(10.0, Double(decimals))
        return (value * factor).rounded() / factor
    }

    public var isPlausible: Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
}

public enum WeatherCondition: String, Codable, Sendable {
    case clear
    case cloudy
    case fog
    case drizzle
    case rain
    case thunderstorm
    case snow
    case unknown

    /// WMO 天气代码，Open-Meteo 用的就是这套。
    public init(wmoCode: Int) {
        switch wmoCode {
        case 0, 1: self = .clear
        case 2, 3: self = .cloudy
        case 45, 48: self = .fog
        case 51, 53, 55, 56, 57: self = .drizzle
        case 61, 63, 65, 66, 67, 80, 81, 82: self = .rain
        case 71, 73, 75, 77, 85, 86: self = .snow
        case 95, 96, 99: self = .thunderstorm
        default: self = .unknown
        }
    }

    public var title: String {
        title(language: LocalizationStore.shared.current)
    }

    public func title(language: AppLanguage) -> String {
        switch self {
        case .clear: L("weather.condition.clear", language: language)
        case .cloudy: L("weather.condition.cloudy", language: language)
        case .fog: L("weather.condition.fog", language: language)
        case .drizzle: L("weather.condition.drizzle", language: language)
        case .rain: L("weather.condition.rain", language: language)
        case .thunderstorm: L("weather.condition.thunderstorm", language: language)
        case .snow: L("weather.condition.snow", language: language)
        case .unknown: L("weather.condition.unknown", language: language)
        }
    }

    /// 户外活动是否会被这种天气直接否掉。用来决定建议往室内还是室外走，
    /// 不做任何安全判断。
    public var discouragesOutdoorActivity: Bool {
        switch self {
        case .rain, .thunderstorm, .snow: true
        case .clear, .cloudy, .fog, .drizzle, .unknown: false
        }
    }
}

public struct WeatherSnapshot: Codable, Equatable, Sendable {
    /// 超过这个时长就不再用来写今天的建议——早上七点抓的雷阵雨，
    /// 到晚上八点已经是另一件事了。
    public static let freshnessWindow: TimeInterval = 6 * 60 * 60

    public let observedAt: Date
    public let condition: WeatherCondition
    public let apparentHighCelsius: Double?
    public let highCelsius: Double?
    public let lowCelsius: Double?
    public let precipitationProbability: Int?
    /// 城市/地区名，只用来在本机通知文案里写「今天杭州体感 41°C」这类话。
    /// **绝不进入 `AgentInsightInput.WeatherContext`**——那是发给 AI 模型
    /// 的结构，模型不需要、也不该知道用户在哪。反查地名要经过系统地图
    /// 服务，所以这是独立于「查天气」的另一次网络请求，由调用方决定要不要做。
    public let placeName: String?

    public init(
        observedAt: Date,
        condition: WeatherCondition,
        apparentHighCelsius: Double? = nil,
        highCelsius: Double? = nil,
        lowCelsius: Double? = nil,
        precipitationProbability: Int? = nil,
        placeName: String? = nil
    ) {
        self.observedAt = observedAt
        self.condition = condition
        self.apparentHighCelsius = apparentHighCelsius
        self.highCelsius = highCelsius
        self.lowCelsius = lowCelsius
        self.precipitationProbability = precipitationProbability.map {
            min(max($0, 0), 100)
        }
        self.placeName = placeName
    }

    /// 天气本身查完之后再补一个地名上去，而不是让 `placeName` 参与
    /// 天气解析——两件事的失败模式不同：查不到地名不该让天气也消失。
    public func withPlaceName(_ name: String?) -> WeatherSnapshot {
        WeatherSnapshot(
            observedAt: observedAt,
            condition: condition,
            apparentHighCelsius: apparentHighCelsius,
            highCelsius: highCelsius,
            lowCelsius: lowCelsius,
            precipitationProbability: precipitationProbability,
            placeName: name
        )
    }

    public func isFresh(at date: Date) -> Bool {
        let age = date.timeIntervalSince(observedAt)
        return age >= 0 && age <= Self.freshnessWindow
    }

    /// 给模型和通知文案用的一句话。没有的字段直接不出现，
    /// 不补「--」这种占位。
    public var summaryLine: String {
        summaryLine(language: LocalizationStore.shared.current)
    }

    public func summaryLine(language: AppLanguage) -> String {
        var parts = [condition.title(language: language)]
        if let apparentHighCelsius {
            parts.append(
                L(
                    "weather.summary.apparentHigh",
                    language: language,
                    Self.temperature(apparentHighCelsius, language: language)
                )
            )
        } else if let highCelsius {
            parts.append(
                L(
                    "weather.summary.high",
                    language: language,
                    Self.temperature(highCelsius, language: language)
                )
            )
        }
        if let lowCelsius {
            parts.append(
                L(
                    "weather.summary.low",
                    language: language,
                    Self.temperature(lowCelsius, language: language)
                )
            )
        }
        if let precipitationProbability, precipitationProbability >= 30 {
            parts.append(
                L(
                    "weather.summary.precipitation",
                    language: language,
                    precipitationProbability
                )
            )
        }
        return parts.joined(separator: L("weather.summary.separator", language: language))
    }

    /// 热到需要避开正午、还是冷到需要先热身——这两件事都会改变今天
    /// 那条建议，所以单独给模型。
    public var isHot: Bool {
        (apparentHighCelsius ?? highCelsius ?? 0) >= 33
    }

    public var isCold: Bool {
        (lowCelsius ?? highCelsius ?? 99) <= 5
    }

    private static func temperature(_ celsius: Double, language: AppLanguage) -> String {
        "\(celsius.formatted(.number.locale(language.locale).precision(.fractionLength(0...1))))°C"
    }
}

/// Open-Meteo 的每日预报。选它是因为不需要账号和 Key，
/// 也就不需要在 App ID 上加任何能力；换 WeatherKit 只需要替换这一层。
public struct OpenMeteoDailyForecast: Decodable, Sendable {
    private struct Daily: Decodable {
        let time: [String]
        let weatherCode: [Int]?
        let temperatureMax: [Double?]?
        let temperatureMin: [Double?]?
        let apparentTemperatureMax: [Double?]?
        let precipitationProbabilityMax: [Int?]?

        enum CodingKeys: String, CodingKey {
            case time
            case weatherCode = "weather_code"
            case temperatureMax = "temperature_2m_max"
            case temperatureMin = "temperature_2m_min"
            case apparentTemperatureMax = "apparent_temperature_max"
            case precipitationProbabilityMax = "precipitation_probability_max"
        }
    }

    private let daily: Daily

    public func snapshot(at date: Date) -> WeatherSnapshot? {
        guard !daily.time.isEmpty else { return nil }
        let index = 0
        return WeatherSnapshot(
            observedAt: date,
            condition: daily.weatherCode?.first.map(WeatherCondition.init(wmoCode:))
                ?? .unknown,
            apparentHighCelsius: daily.apparentTemperatureMax?[safe: index] ?? nil,
            highCelsius: daily.temperatureMax?[safe: index] ?? nil,
            lowCelsius: daily.temperatureMin?[safe: index] ?? nil,
            precipitationProbability: daily.precipitationProbabilityMax?[safe: index] ?? nil
        )
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
