import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

@MainActor
protocol GoogleHealthProviding {
    var isConfigured: Bool { get }
    /// 凭据这一刻的状态。**破坏性操作（删同步数据）必须看这个，不能看
    /// `hasStoredSession`**——后者把「锁屏读不到」也算成 false。
    var storedSessionState: StoredCredentialState { get }
    var hasStoredSession: Bool { get }

    func connectAndFetch() async throws -> GoogleHealthSummary
    func refresh() async throws -> GoogleHealthSummary
    func disconnect() async throws
}

enum GoogleHealthServiceError: LocalizedError, Sendable {
    case notConfigured
    case randomGenerationFailed
    case authorizationCouldNotStart
    case authorizationCancelled
    case invalidCallback
    case authorizationRejected(String)
    case notConnected
    case invalidResponse
    case metricRequestsFailed(networkOnly: Bool, message: String)
    case server(statusCode: Int, data: Data, message: String)
    case keychain(status: OSStatus)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            L("svc.google.notConfigured")
        case .randomGenerationFailed:
            L("svc.google.randomGenerationFailed")
        case .authorizationCouldNotStart:
            L("svc.google.authorizationCouldNotStart")
        case .authorizationCancelled:
            L("svc.google.authorizationCancelled")
        case .invalidCallback:
            L("svc.google.invalidCallback")
        case let .authorizationRejected(code):
            L("svc.google.authorizationRejected", code)
        case .notConnected:
            L("svc.google.notConnected")
        case .invalidResponse:
            L("svc.google.invalidResponse")
        case let .metricRequestsFailed(_, message):
            message
        case let .server(statusCode, _, message):
            message.isEmpty
                ? L("svc.google.serverUnavailable", "\(statusCode)")
                : message
        case let .keychain(status):
            L("svc.google.keychainSaveFailed", "\(status)")
        }
    }
}

@MainActor
final class GoogleHealthService: NSObject, GoogleHealthProviding {
    private let configuration: GoogleHealthDirectConfiguration?
    private let keychain: GoogleHealthKeychainStore
    private let session: URLSession
    private let decoder = JSONDecoder()
    private var authenticationSession: ASWebAuthenticationSession?
    private var fallbackWindow: UIWindow?

    /// nil 表示这台设备上不留原始副本（测试与预览走这条）。
    private let rawEnvelopeStore: RawEnvelopeStore?

    init(
        configuration: GoogleHealthDirectConfiguration?,
        keychainService: String = "org.example.aster.google-health",
        rawEnvelopeStore: RawEnvelopeStore? = AppEnvironment.rawEnvelopeStore
    ) {
        self.configuration = configuration
        self.rawEnvelopeStore = rawEnvelopeStore
        keychain = GoogleHealthKeychainStore(service: keychainService)
        try? keychain.deleteLegacyGatewaySession()

        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.timeoutIntervalForRequest = 20
        sessionConfiguration.timeoutIntervalForResource = 30
        // 从 ASWebAuthenticationSession 返回的瞬间，无线常常还没重新握手好。
        // 令牌交换的 POST 若此刻发出、又不等待连通，就会立刻拿到 -1009，
        // 把刚刚完成的授权白白丢掉，逼用户重新登录一次。让它短暂等待连通。
        sessionConfiguration.waitsForConnectivity = true
        sessionConfiguration.httpCookieStorage = nil
        session = URLSession(configuration: sessionConfiguration)
        super.init()
    }

    static func deleteLegacyGatewaySession(
        keychainService: String = "org.example.aster.google-health"
    ) {
        try? GoogleHealthKeychainStore(service: keychainService)
            .deleteLegacyGatewaySession()
    }

    var isConfigured: Bool {
        configuration != nil
    }

    /// `readTokenSet()` 本来就分得清「没有」（nil）和「读不出来」（throw）——
    /// 这里不再用 `try?` 把两者压成同一个 false。token 存的是
    /// `WhenUnlockedThisDeviceOnly`，锁屏时必然读不出来，而后台刷新正好
    /// 跑在锁屏时。
    var storedSessionState: StoredCredentialState {
        do {
            return try keychain.readTokenSet() != nil ? .present : .absent
        } catch {
            return .unreadable
        }
    }

    var hasStoredSession: Bool {
        storedSessionState.isUsable
    }

    func connectAndFetch() async throws -> GoogleHealthSummary {
        let configuration = try requiredConfiguration()
        let verifier = try makeVerifier()
        let state = try makeVerifier()
        let challenge = GoogleHealthPKCE.challenge(for: verifier)
        guard let startURL = configuration.authorizationURL(
            state: state,
            codeChallenge: challenge
        ) else {
            throw GoogleHealthServiceError.authorizationCouldNotStart
        }

        // 在打开浏览器之前，先用一个无关紧要的请求触发 iOS 的「使用无线数据」系统
        // 弹框，让用户在这里（登录之前）就把联网权限点掉。否则这个弹框会推迟到
        // 令牌交换那一刻才出现、挡下交换请求，导致刚完成的授权被丢弃、要重新登录。
        // 浏览器（ASWebAuthenticationSession）走的是独立网络栈，不会触发 app 自身
        // URLSession 的这个权限，所以必须由我们主动触发一次。
        await primeNetworkPermission()

        let callbackURL = try await authorize(
            at: startURL,
            callbackScheme: configuration.callbackScheme
        )
        let code = try validateCallback(
            callbackURL,
            expectedScheme: configuration.callbackScheme,
            expectedState: state
        )
        let request = configuration.tokenExchangeRequest(
            code: code,
            codeVerifier: verifier
        )
        let response: GoogleHealthOAuthTokenResponse = try await decodeResponse(
            for: request,
            retryingTransient: true
        )
        let tokenSet = GoogleHealthOAuthTokenSet(
            response: response,
            previous: nil
        )
        try keychain.save(tokenSet)

        // 授权已经完成、令牌已落盘。哪怕首次数据同步失败，也不能删掉令牌——
        // 否则下次连接会被当成"从未授权"，把整套 Google 登录重来一遍。
        // 让失败向上抛，由上层保留会话、稍后 refresh() 重试即可。
        return try await fetchSummary(
            configuration: configuration,
            tokenSet: tokenSet
        )
    }

    func refresh() async throws -> GoogleHealthSummary {
        let configuration = try requiredConfiguration()
        guard var tokenSet = try keychain.readTokenSet() else {
            throw GoogleHealthServiceError.notConnected
        }
        if tokenSet.needsRefresh() {
            guard let refreshToken = tokenSet.refreshToken, !refreshToken.isEmpty else {
                try? keychain.delete()
                throw GoogleHealthServiceError.notConnected
            }
            do {
                let response: GoogleHealthOAuthTokenResponse = try await decodeResponse(
                    for: configuration.refreshTokenRequest(
                        refreshToken: refreshToken
                    ),
                    retryingTransient: true
                )
                tokenSet = GoogleHealthOAuthTokenSet(
                    response: response,
                    previous: tokenSet
                )
                try keychain.save(tokenSet)
            } catch let error as GoogleHealthServiceError {
                if case let .server(_, _, message) = error,
                   message.localizedCaseInsensitiveContains("invalid_grant")
                {
                    try? keychain.delete()
                }
                throw error
            }
        }
        return try await fetchSummary(
            configuration: configuration,
            tokenSet: tokenSet
        )
    }

    func disconnect() async throws {
        defer { try? keychain.delete() }
        guard
            let configuration,
            let tokenSet = try keychain.readTokenSet()
        else {
            return
        }
        let token = tokenSet.refreshToken ?? tokenSet.accessToken
        let (data, response) = try await session.data(
            for: configuration.revokeRequest(token: token)
        )
        try Self.validate(response, data: data)
    }

    private func fetchSummary(
        configuration: GoogleHealthDirectConfiguration,
        tokenSet: GoogleHealthOAuthTokenSet
    ) async throws -> GoogleHealthSummary {
        let now = Date()
        let range = Self.civilRange(for: now)
        let probes = await Self.fetchProbes(
            configuration: configuration,
            tokenSet: tokenSet,
            range: range,
            now: now,
            session: session
        )

        // 解析之前先旁路一份原文。算法一改，只有这份东西能让历史重算——
        // 解析完即丢的响应，重算时是拿不回来的。
        let envelopeIDs = Self.archive(
            probes: probes,
            day: now,
            store: rawEnvelopeStore
        )

        // 取消不是读取失败。scenePhase 一变（切后台、下拉通知中心、进 App 切换器）
        // SwiftUI 就取消刷新 Task，在飞的请求全部抛 URLError(.cancelled)；
        // fetchProbes 只收集不抛，于是这份「每一项都失败」的快照会被当成成功结果
        // 覆盖并持久化掉上一次的真实数据。抛出去，让上层走保留旧数据的分支。
        try Task.checkCancellation()

        let summary = GoogleHealthDirectSummaryBuilder.build(
            probes: probes,
            pairedDevicesData: nil,
            now: now,
            rawEnvelopeIDs: envelopeIDs
        )
        if summary.allRequestedMetricsFailed {
            throw GoogleHealthServiceError.metricRequestsFailed(
                networkOnly: summary.allRequestedMetricFailuresAreNetwork,
                message: summary.metrics.compactMap(\.error?.message).first
                    ?? L("svc.google.invalidResponse")
            )
        }
        return summary
    }

    /// 一个 probe 一个文件，落的是响应原文的字节，不是解析后的对象。
    /// 失败与未授权的 probe 没有原文可存，跳过——缺失如实缺失，
    /// 返回的 ID 表里也不会有它。
    private static func archive(
        probes: [GoogleHealthDirectProbe],
        day: Date,
        store: RawEnvelopeStore?
    ) -> [String: String] {
        guard let store else { return [:] }
        var identifiers: [String: String] = [:]
        for probe in probes {
            guard case let .response(data) = probe.outcome else { continue }
            guard
                let identifier = try? store.save(
                    data,
                    source: GoogleHealthSummary.directSourceName,
                    day: day,
                    concept: "\(probe.id).json"
                )
            else { continue }
            identifiers[probe.id] = identifier
        }
        store.prune(now: day)
        return identifiers
    }

    private static func fetchProbes(
        configuration: GoogleHealthDirectConfiguration,
        tokenSet: GoogleHealthOAuthTokenSet,
        range: GoogleHealthCivilRange,
        now: Date,
        session: URLSession
    ) async -> [GoogleHealthDirectProbe] {
        let grantedScopes = tokenSet.grantedScopes
        let indexedTypes = Array(GoogleHealthDirectCatalog.dataTypes.enumerated())
        var results = indexedTypes.compactMap { index, dataType in
            dataType.isAuthorized(by: grantedScopes)
                ? nil
                : (index, GoogleHealthDirectProbe.permissionRequired(id: dataType.id))
        }
        let authorizedTypes = indexedTypes.filter {
            $0.element.isAuthorized(by: grantedScopes)
        }

        for startIndex in stride(from: 0, to: authorizedTypes.count, by: 5) {
            // 已经取消就别再发后面的批次了，反正整份结果都会被丢弃。
            if Task.isCancelled { break }
            let endIndex = min(startIndex + 5, authorizedTypes.count)
            let batch = Array(authorizedTypes[startIndex..<endIndex])
            let batchResults = await withTaskGroup(
                of: (Int, GoogleHealthDirectProbe).self,
                returning: [(Int, GoogleHealthDirectProbe)].self
            ) { group in
                for (index, dataType) in batch {
                    group.addTask {
                    let probe = await fetchProbe(
                        dataType: dataType,
                        configuration: configuration,
                        accessToken: tokenSet.accessToken,
                        range: range,
                        now: now,
                        session: session
                    )
                    return (index, probe)
                    }
                }
                var completed: [(Int, GoogleHealthDirectProbe)] = []
                for await result in group {
                    completed.append(result)
                }
                return completed
            }
            results.append(contentsOf: batchResults)
        }
        return results.sorted { $0.0 < $1.0 }.map(\.1)
    }

    private static func fetchProbe(
        dataType: GoogleHealthDirectDataType,
        configuration: GoogleHealthDirectConfiguration,
        accessToken: String,
        range: GoogleHealthCivilRange,
        now: Date,
        session: URLSession
    ) async -> GoogleHealthDirectProbe {
        let request: URLRequest?
        // 日汇总 vs 逐条列表。过去这里硬编码只认 steps，于是活动能量、
        // 活跃分钟、心率区间时长这些标了 rollup 的类型全走 list，`points.first`
        // 取到的是**最近一分钟**那一格：全天活动能量显示 0 千卡、活跃分钟
        // 显示 1 分钟。解析层的 `kcalSum` / `activeMinutesRollupByActivityLevel`
        // 早就写好了，只是没人给它发过 rollup 请求。
        if !dataType.supportsList || dataType.supportsDailyRollup {
            request = configuration.dailyRollupRequest(
                dataType: dataType.id,
                accessToken: accessToken,
                range: range
            )
        } else {
            let queryItems: [URLQueryItem]
            if dataType.id == "sleep" {
                let start = now.addingTimeInterval(-48 * 60 * 60)
                let formatter = ISO8601DateFormatter()
                queryItems = [
                    URLQueryItem(name: "pageSize", value: "25"),
                    URLQueryItem(
                        name: "filter",
                        value: "sleep.interval.end_time >= \"\(formatter.string(from: start))\" AND sleep.interval.end_time < \"\(formatter.string(from: now))\""
                    ),
                ]
            } else if dataType.id == "sedentary-period" {
                // The home card claims "today"; an unfiltered list returns the
                // most recent periods across days and undercounts busy days.
                queryItems = [
                    URLQueryItem(name: "pageSize", value: "1000"),
                    URLQueryItem(
                        name: "filter",
                        value: "sedentary_period.interval.civil_start_time >= \"\(range.start.dateOnly)\" AND sedentary_period.interval.civil_start_time < \"\(range.end.dateOnly)\""
                    ),
                ]
            } else if dataType.id == "heart-rate" {
                // 曲线要的是一整天的点。默认的 pageSize 5 只够喂那个单值，
                // 拿它画图会得到一条四个点的折线。
                //
                // ponytail: 只放大 pageSize，不加服务端 filter——心率记录的
                // 时间字段路径还没在真实响应里核实过，filter 猜错是静默返回
                // 空数组，比多取几百条糟得多。取回来后按本地日期筛。
                // 代价：1 分钟粒度下 1000 条只覆盖最近约 16 小时，凌晨那段
                // 会缺；核实字段名后改成服务端按 civil 日期过滤即可。
                queryItems = [URLQueryItem(name: "pageSize", value: "1000")]
            } else {
                queryItems = [URLQueryItem(name: "pageSize", value: "5")]
            }
            request = configuration.healthDataPointsRequest(
                dataType: dataType.id,
                accessToken: accessToken,
                queryItems: queryItems
            )
        }
        guard let request else {
            return GoogleHealthDirectProbe(
                id: dataType.id,
                error: GoogleHealthMetricError(
                    code: "invalid_request",
                    message: L("svc.google.metricRequestCreationFailed")
                )
            )
        }

        do {
            let data = try await fetchData(for: request, session: session)
            return GoogleHealthDirectProbe(id: dataType.id, data: data)
        } catch let error as GoogleHealthServiceError {
            if case let .server(statusCode, data, _) = error {
                return .httpFailure(
                    id: dataType.id,
                    statusCode: statusCode,
                    data: data
                )
            }
            return GoogleHealthDirectProbe(
                id: dataType.id,
                error: GoogleHealthMetricError(
                    code: "google_health_request_failed",
                    message: error.localizedDescription
                )
            )
        } catch {
            return GoogleHealthDirectProbe(
                id: dataType.id,
                error: GoogleHealthMetricError(
                    code: "network_error",
                    message: networkErrorMessage(error)
                )
            )
        }
    }

    /// URLError 的 `localizedDescription` 走的是系统那份文案，跟 app 的语言
    /// 不一定对得上（中文界面里冒出的英文 "cancelled" 就是这么来的）。这里按
    /// 错误码翻成自己的文案，数字码留在括号里供排查。
    private static func networkErrorMessage(_ error: Error) -> String {
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else {
            return L("svc.google.networkFailed", "\(nsError.code)")
        }
        switch nsError.code {
        case NSURLErrorNotConnectedToInternet,
             NSURLErrorNetworkConnectionLost,
             NSURLErrorDataNotAllowed:
            return L("svc.google.networkOffline")
        case NSURLErrorTimedOut:
            return L("svc.google.networkTimeout")
        default:
            return L("svc.google.networkFailed", "\(nsError.code)")
        }
    }

    private static func fetchData(
        for request: URLRequest,
        session: URLSession
    ) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        try validate(response, data: data)
        return data
    }

    private func decodeResponse<T: Decodable>(
        for request: URLRequest,
        retryingTransient: Bool = false
    ) async throws -> T {
        // 令牌交换发生在刚从浏览器授权返回、app 第一次联网的那一刻，正好会撞上
        // iOS 的「使用无线数据」系统权限弹框。用户点掉这个框往往要好几秒，期间
        // 请求会一直 -1009。授权码本身有约 10 分钟有效、且这次请求根本没到达
        // Google（没被消费），所以只要在这段时间里坚持重试，用户一授权就能换到
        // 令牌——不必把整套 Google 登录重来。这里给足约 24 秒的重试窗口。
        let deadline: Date? = retryingTransient
            ? Date().addingTimeInterval(24)
            : nil
        let retryInterval: UInt64 = 2_000_000_000 // 2s
        while true {
            do {
                let data = try await Self.fetchData(for: request, session: session)
                do {
                    return try decoder.decode(T.self, from: data)
                } catch {
                    throw GoogleHealthServiceError.invalidResponse
                }
            } catch {
                // 只在“看起来断网、超时、权限未就绪”这类一过性网络错误上重试。
                // 服务端 4xx（如 invalid_grant）不是网络问题，立即抛出。
                guard
                    let deadline,
                    Date() < deadline,
                    Self.isTransientNetworkError(error)
                else {
                    throw error
                }
                try? await Task.sleep(nanoseconds: retryInterval)
            }
        }
    }

    /// 网络层面根本到不了 Google。除了真的断网，DNS 解析失败、连不上主机、
    /// 超时也都归在这里——这正是大陆网络访问 Google 服务时的典型表现，
    /// 所以调用方要据此给出「换个网络环境」而不是「稍后重试」的引导。
    static func isTransientNetworkError(_ error: Error) -> Bool {
        if let error = error as? GoogleHealthServiceError,
           case let .metricRequestsFailed(networkOnly, _) = error
        {
            return networkOnly
        }
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return false }
        switch nsError.code {
        case NSURLErrorNotConnectedToInternet,
             NSURLErrorTimedOut,
             NSURLErrorNetworkConnectionLost,
             NSURLErrorCannotConnectToHost,
             NSURLErrorCannotFindHost,
             NSURLErrorDNSLookupFailed:
            return true
        default:
            return false
        }
    }

    private func requiredConfiguration() throws -> GoogleHealthDirectConfiguration {
        guard let configuration else {
            throw GoogleHealthServiceError.notConfigured
        }
        return configuration
    }

    /// 主动发一个无关紧要的请求，把 iOS 首次联网的「使用无线数据」权限弹框
    /// 顶到 OAuth 浏览器之前。尽力而为：无论成功、失败、超时都不影响后续流程，
    /// 目的只是让系统权限弹框在用户开始登录之前就出现并被处理。
    private func primeNetworkPermission() async {
        guard let url = URL(string: "https://oauth2.googleapis.com/token") else {
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 8
        _ = try? await session.data(for: request)
    }

    private func makeVerifier() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard
            status == errSecSuccess,
            let verifier = GoogleHealthPKCE.verifier(from: bytes)
        else {
            throw GoogleHealthServiceError.randomGenerationFailed
        }
        return verifier
    }

    private func authorize(
        at startURL: URL,
        callbackScheme: String
    ) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let webSession = ASWebAuthenticationSession(
                url: startURL,
                callbackURLScheme: callbackScheme
            ) { [weak self] callbackURL, error in
                Task { @MainActor in
                    self?.authenticationSession = nil
                    if let error = error as NSError? {
                        if
                            error.domain == ASWebAuthenticationSessionError.errorDomain,
                            error.code
                                == ASWebAuthenticationSessionError.Code.canceledLogin.rawValue
                        {
                            continuation.resume(
                                throwing: GoogleHealthServiceError.authorizationCancelled
                            )
                        } else {
                            continuation.resume(throwing: error)
                        }
                        return
                    }
                    guard let callbackURL else {
                        continuation.resume(
                            throwing: GoogleHealthServiceError.invalidCallback
                        )
                        return
                    }
                    continuation.resume(returning: callbackURL)
                }
            }
            webSession.presentationContextProvider = self
            webSession.prefersEphemeralWebBrowserSession = false
            authenticationSession = webSession
            guard webSession.start() else {
                authenticationSession = nil
                continuation.resume(
                    throwing: GoogleHealthServiceError.authorizationCouldNotStart
                )
                return
            }
        }
    }

    private func validateCallback(
        _ url: URL,
        expectedScheme: String,
        expectedState: String
    ) throws -> String {
        guard
            url.scheme?.lowercased() == expectedScheme.lowercased(),
            url.path == "/oauth2redirect",
            let components = URLComponents(
                url: url,
                resolvingAgainstBaseURL: false
            )
        else {
            throw GoogleHealthServiceError.invalidCallback
        }
        let items = components.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == expectedState else {
            throw GoogleHealthServiceError.invalidCallback
        }
        if let code = items.first(where: { $0.name == "code" })?.value,
           !code.isEmpty
        {
            return code
        }
        if let error = items.first(where: { $0.name == "error" })?.value {
            throw GoogleHealthServiceError.authorizationRejected(error)
        }
        throw GoogleHealthServiceError.invalidCallback
    }

    private static func civilRange(for now: Date) -> GoogleHealthCivilRange {
        GoogleHealthCivilRange.currentDay(now: now)
    }

    private static func validate(
        _ response: URLResponse,
        data: Data
    ) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw GoogleHealthServiceError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let object = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any]
            let nested = object?["error"] as? [String: Any]
            let message = nested?["message"] as? String
                ?? object?["error_description"] as? String
                ?? object?["error"] as? String
                ?? ""
            throw GoogleHealthServiceError.server(
                statusCode: httpResponse.statusCode,
                data: data,
                message: message
            )
        }
    }
}

extension GoogleHealthService: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(
        for session: ASWebAuthenticationSession
    ) -> ASPresentationAnchor {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        if let window {
            return window
        }
        let fallback = UIWindow(frame: .zero)
        fallbackWindow = fallback
        return fallback
    }
}

private struct GoogleHealthKeychainStore {
    private let service: String
    private let account = "oauth-token-set-v1"

    init(service: String) {
        self.service = service
    }

    func readTokenSet() throws -> GoogleHealthOAuthTokenSet? {
        guard let data = try readData() else { return nil }
        do {
            return try JSONDecoder().decode(GoogleHealthOAuthTokenSet.self, from: data)
        } catch {
            throw GoogleHealthServiceError.invalidResponse
        }
    }

    func save(_ tokenSet: GoogleHealthOAuthTokenSet) throws {
        let data = try JSONEncoder().encode(tokenSet)
        let query = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ] as CFDictionary
        let updateStatus = SecItemUpdate(
            query,
            [kSecValueData: data] as CFDictionary
        )
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            if SimulatorKeychainFallback.handles(updateStatus) {
                SimulatorKeychainFallback.saveData(
                    data,
                    service: service,
                    account: account
                )
                return
            }
            throw GoogleHealthServiceError.keychain(status: updateStatus)
        }
        let addStatus = SecItemAdd(
            [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: account,
                kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                kSecValueData: data,
            ] as CFDictionary,
            nil
        )
        guard addStatus == errSecSuccess else {
            if SimulatorKeychainFallback.handles(addStatus) {
                SimulatorKeychainFallback.saveData(
                    data,
                    service: service,
                    account: account
                )
                return
            }
            throw GoogleHealthServiceError.keychain(status: addStatus)
        }
    }

    func delete() throws {
        try delete(account: account)
    }

    func deleteLegacyGatewaySession() throws {
        try delete(account: "mobile-session")
    }

    private func delete(account: String) throws {
        let status = SecItemDelete(
            [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: account,
            ] as CFDictionary
        )
        if status == errSecSuccess || status == errSecItemNotFound {
            SimulatorKeychainFallback.deleteData(
                service: service,
                account: account
            )
            return
        }
        if SimulatorKeychainFallback.handles(status) {
            SimulatorKeychainFallback.deleteData(
                service: service,
                account: account
            )
            return
        }
        throw GoogleHealthServiceError.keychain(status: status)
    }

    private func readData() throws -> Data? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(
            [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: account,
                kSecReturnData: true,
                kSecMatchLimit: kSecMatchLimitOne,
            ] as CFDictionary,
            &result
        )
        if status == errSecItemNotFound {
            return SimulatorKeychainFallback.readData(
                service: service,
                account: account
            )
        }
        if SimulatorKeychainFallback.handles(status) {
            return SimulatorKeychainFallback.readData(
                service: service,
                account: account
            )
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw GoogleHealthServiceError.keychain(status: status)
        }
        return data
    }
}
