import CoreLocation
import Foundation

/// 天气来源。
///
/// 用 Open-Meteo 而不是 WeatherKit：WeatherKit 要在 App ID 上开一项能力，
/// 而这个 App 已经因为 iCloud 能力踩过一次装不上机的坑。Open-Meteo 不需要
/// 账号、不需要 Key、不需要改任何签名配置，换回 WeatherKit 时只要替换
/// 这一个文件。
///
/// 离开设备的只有四舍五入到 1 位小数的坐标（约 11 公里）和一个时区名。
/// 不带设备标识、不带任何健康数据。
actor WeatherService {
    private let session: URLSession
    private let decoder = JSONDecoder()

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    func dailyForecast(
        for coordinate: CoarseCoordinate,
        at date: Date = Date()
    ) async throws -> WeatherSnapshot? {
        guard coordinate.isPlausible else { return nil }
        var components = URLComponents(
            string: "https://api.open-meteo.com/v1/forecast"
        )
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: "\(coordinate.latitude)"),
            URLQueryItem(name: "longitude", value: "\(coordinate.longitude)"),
            URLQueryItem(
                name: "daily",
                value: [
                    "weather_code",
                    "temperature_2m_max",
                    "temperature_2m_min",
                    "apparent_temperature_max",
                    "precipitation_probability_max",
                ].joined(separator: ",")
            ),
            URLQueryItem(name: "timezone", value: TimeZone.current.identifier),
            URLQueryItem(name: "forecast_days", value: "1"),
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")

        let (data, response) = try await session.data(for: request)
        guard
            let http = response as? HTTPURLResponse,
            (200..<300).contains(http.statusCode),
            data.count <= 256 * 1_024
        else {
            return nil
        }
        return try decoder
            .decode(OpenMeteoDailyForecast.self, from: data)
            .snapshot(at: date)
    }
}

/// 粗坐标的来源与缓存。
///
/// 只用「使用期间」权限——运动记录已经要过这一项，不为天气再多要一次
/// 后台定位。代价是早上后台刷新时拿不到当前位置，所以这里缓存最近一次
/// 前台取到的粗坐标：天气在 11 公里网格上本来就不敏感，昨天的城市和
/// 今天的城市几乎总是同一个。
@MainActor
final class CoarseLocationProvider: NSObject, CLLocationManagerDelegate {
    private enum DefaultsKey {
        static let latitude = "pulse.weather.coarse-latitude"
        static let longitude = "pulse.weather.coarse-longitude"
        static let updatedAt = "pulse.weather.coarse-updated-at"
        static let placeName = "pulse.weather.place-name"
    }

    private let geocoder = CLGeocoder()

    /// 缓存坐标的保鲜期。超过就当没有，宁可这次不带天气，
    /// 也不要拿上周出差那座城市的天气写今天的建议。
    private static let cacheLifetime: TimeInterval = 3 * 24 * 60 * 60

    private let manager: CLLocationManager?
    private var pendingRequests: [CheckedContinuation<CoarseCoordinate?, Never>] = []

    override init() {
        manager = ProcessInfo.processInfo
            .environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
            ? nil
            : CLLocationManager()
        super.init()
        manager?.delegate = self
        // 天气只需要城市量级的精度，请求更高精度既慢又多耗电。
        manager?.desiredAccuracy = kCLLocationAccuracyReduced
    }

    var cachedCoordinate: CoarseCoordinate? {
        let defaults = UserDefaults.standard
        guard
            let updatedAt = defaults.object(forKey: DefaultsKey.updatedAt) as? Date,
            Date().timeIntervalSince(updatedAt) <= Self.cacheLifetime
        else {
            return nil
        }
        let latitude = defaults.double(forKey: DefaultsKey.latitude)
        let longitude = defaults.double(forKey: DefaultsKey.longitude)
        guard latitude != 0 || longitude != 0 else { return nil }
        let coordinate = CoarseCoordinate(latitude: latitude, longitude: longitude)
        return coordinate.isPlausible ? coordinate : nil
    }

    /// 只在已经授权时取一次位置；没授权就直接返回缓存或 nil，
    /// 不为了天气弹一次系统定位授权框——那不是用户点开 App 想做的事。
    func currentCoordinate() async -> CoarseCoordinate? {
        guard let manager else { return cachedCoordinate }
        let status = manager.authorizationStatus
        guard status == .authorizedWhenInUse || status == .authorizedAlways else {
            return cachedCoordinate
        }
        if let location = manager.location {
            return store(location)
        }
        manager.requestLocation()
        let resolved = await withCheckedContinuation { continuation in
            pendingRequests.append(continuation)
        }
        return resolved ?? cachedCoordinate
    }

    private func store(_ location: CLLocation) -> CoarseCoordinate {
        let coordinate = CoarseCoordinate(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude
        )
        let defaults = UserDefaults.standard
        defaults.set(coordinate.latitude, forKey: DefaultsKey.latitude)
        defaults.set(coordinate.longitude, forKey: DefaultsKey.longitude)
        defaults.set(Date(), forKey: DefaultsKey.updatedAt)
        return coordinate
    }

    func clearCache() {
        let defaults = UserDefaults.standard
        [
            DefaultsKey.latitude,
            DefaultsKey.longitude,
            DefaultsKey.updatedAt,
            DefaultsKey.placeName,
            "\(DefaultsKey.placeName).key",
        ].forEach(defaults.removeObject(forKey:))
    }

    /// 把粗坐标反查成一个城市/地区名，只用于本机通知文案里的「今天杭州…」。
    ///
    /// 这是「查天气」之外单独的一次网络请求（系统地图服务，不经过
    /// open-meteo.com），所以独立缓存、独立可失败——查不到地名不该
    /// 连累天气本身消失，调用方拿到 nil 就照常只显示天气结论。
    /// 结果按坐标缓存：同一个约 11 公里的网格短期内重查没有意义。
    func placeName(for coordinate: CoarseCoordinate) async -> String? {
        let defaults = UserDefaults.standard
        let cacheKey = "\(coordinate.latitude),\(coordinate.longitude)"
        if
            let updatedAt = defaults.object(forKey: DefaultsKey.updatedAt) as? Date,
            Date().timeIntervalSince(updatedAt) <= Self.cacheLifetime,
            defaults.string(forKey: "\(DefaultsKey.placeName).key") == cacheKey,
            let cached = defaults.string(forKey: DefaultsKey.placeName)
        {
            return cached.isEmpty ? nil : cached
        }

        let location = CLLocation(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        let placemarks = try? await geocoder.reverseGeocodeLocation(location)
        let name = placemarks?.first.flatMap {
            $0.locality ?? $0.administrativeArea
        }
        defaults.set(name ?? "", forKey: DefaultsKey.placeName)
        defaults.set(cacheKey, forKey: "\(DefaultsKey.placeName).key")
        return name
    }

    private func resolvePending(with coordinate: CoarseCoordinate?) {
        let requests = pendingRequests
        pendingRequests.removeAll()
        requests.forEach { $0.resume(returning: coordinate) }
    }

    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didUpdateLocations locations: [CLLocation]
    ) {
        guard let location = locations.last else { return }
        Task { @MainActor in
            let coordinate = self.store(location)
            self.resolvePending(with: coordinate)
        }
    }

    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didFailWithError error: Error
    ) {
        Task { @MainActor in
            self.resolvePending(with: nil)
        }
    }
}
