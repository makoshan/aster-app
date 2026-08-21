import Foundation

enum AsterAPIError: LocalizedError, Sendable {
    case invalidResponse
    case server(statusCode: Int)
    case encoding
    /// 模型看了图但没找到食物。这是照片的问题，不是服务的问题，
    /// 所以要给一句用户能照着做的话，而不是一个状态码。
    case noFoodDetected

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            "后端返回了无法识别的响应。"
        case let .server(statusCode):
            "后端暂时不可用（\(statusCode)）。"
        case .encoding:
            "无法准备要发送的数据。"
        case .noFoodDetected:
            L("store.meal.noFoodDetected")
        }
    }
}

actor AsterAPIClient: AsterBackend {
    private struct DailyInsightRequest: Encodable {
        let health: LiveHealthSummary
        let calendar: LiveCalendarSummary
        let locale: String
    }

    private struct MealAnalysisRequest: Encodable {
        let images: [String]
        let locale: String
    }

    private let configuration: BackendConfiguration
    private let session: URLSession
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(configuration: BackendConfiguration) {
        self.configuration = configuration

        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.timeoutIntervalForRequest = 20
        sessionConfiguration.timeoutIntervalForResource = 30
        sessionConfiguration.waitsForConnectivity = false
        session = URLSession(configuration: sessionConfiguration)

        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    func dailyInsight(
        health: LiveHealthSummary,
        calendar: LiveCalendarSummary
    ) async throws -> DailyInsightResponse {
        try await postJSON(
            path: "v1/insights/daily",
            payload: DailyInsightRequest(
                health: health,
                calendar: calendar,
                // 后端据此决定用哪种语言写建议。写死中文的话，界面切成英文后
                // 每日建议还是整段中文——最显眼的一块内容反而没跟着切。
                locale: LocalizationStore.shared.current.speechLanguageTag
            )
        )
    }

    /// 后端只是把照片转给视觉模型再把结构化结果送回来，不存照片。
    /// 用 data URL 而不是 multipart：模型接口本来就要 base64，让 Worker
    /// 原样透传，省掉它在边缘节点上重新编码几 MB 图片的那份 CPU。
    func analyzeMeal(jpegImages: [Data]) async throws -> MealAnalysisResponse {
        var request = URLRequest(url: endpoint(path: "v1/meals/analyze"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = configuration.appAccessToken {
            request.setValue(token, forHTTPHeaderField: "x-aster-app-token")
        }
        request.httpBody = try encoder.encode(
            MealAnalysisRequest(
                images: jpegImages.map {
                    "data:image/jpeg;base64,\($0.base64EncodedString())"
                },
                locale: LocalizationStore.shared.current.speechLanguageTag
            )
        )

        let (data, response) = try await session.data(for: request)
        try validate(response)
        return try decoder.decode(MealAnalysisResponse.self, from: data)
    }

    private func postJSON<Payload: Encodable, Response: Decodable>(
        path: String,
        payload: Payload
    ) async throws -> Response {
        var request = URLRequest(url: endpoint(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            request.httpBody = try encoder.encode(payload)
        } catch {
            throw AsterAPIError.encoding
        }

        let (data, response) = try await session.data(for: request)
        try validate(response)
        return try decoder.decode(Response.self, from: data)
    }

    private func endpoint(path: String) -> URL {
        configuration.baseURL.appending(path: path)
    }

    private func validate(_ response: URLResponse) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AsterAPIError.invalidResponse
        }
        if httpResponse.statusCode == 422 {
            throw AsterAPIError.noFoodDetected
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw AsterAPIError.server(statusCode: httpResponse.statusCode)
        }
    }

    private func append(_ string: String, to data: inout Data) {
        guard let encoded = string.data(using: .utf8) else {
            return
        }
        data.append(encoded)
    }
}
