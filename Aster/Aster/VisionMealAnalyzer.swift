import Foundation
import Vision

protocol OnDeviceMealAnalyzing: Sendable {
    func analyzeMeal(jpegData: Data) async throws -> MealAnalysisResponse
}

enum VisionMealAnalyzerError: LocalizedError, Sendable {
    case invalidImage
    /// 设备端分类器一个食物类别都没命中。以前这里会编一条 500 kcal 的
    /// 「餐食（待确认）」，对着一包湿巾也照给。
    case noFoodRecognized

    var errorDescription: String? {
        switch self {
        case .invalidImage: L("svc.meal.invalidImage")
        case .noFoodRecognized: L("svc.meal.noFoodRecognized")
        }
    }
}

actor VisionMealAnalyzer: OnDeviceMealAnalyzing {
    func analyzeMeal(jpegData: Data) async throws -> MealAnalysisResponse {
        guard !jpegData.isEmpty else {
            throw VisionMealAnalyzerError.invalidImage
        }

        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(data: jpegData, options: [:])
        try handler.perform([request])

        let labels = (request.results ?? [])
            .prefix(12)
            .map { result in
                MealImageLabel(
                    identifier: result.identifier,
                    confidence: Double(result.confidence)
                )
            }
        guard let response = LocalMealClassifier.analyze(labels: labels) else {
            throw VisionMealAnalyzerError.noFoodRecognized
        }
        return response
    }
}
