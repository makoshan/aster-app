import CryptoKit
import Foundation

public enum VideoDemoPlaybackStep: String, Equatable, Sendable {
    case focusAction
    case expandAction
    case acceptAction
    case openTimeline
    case openInsights
    case openCoach
    case openProfile
}

public struct VideoDemoPlaybackCue: Equatable, Sendable {
    public let step: VideoDemoPlaybackStep
    public let offsetSeconds: TimeInterval

    public init(step: VideoDemoPlaybackStep, offsetSeconds: TimeInterval) {
        self.step = step
        self.offsetSeconds = offsetSeconds
    }
}

public enum VideoDemoPlaybackPlan {
    public static let cues: [VideoDemoPlaybackCue] = [
        VideoDemoPlaybackCue(step: .focusAction, offsetSeconds: 0.8),
        VideoDemoPlaybackCue(step: .expandAction, offsetSeconds: 2.2),
        VideoDemoPlaybackCue(step: .acceptAction, offsetSeconds: 4.0),
        VideoDemoPlaybackCue(step: .openTimeline, offsetSeconds: 7.0),
        VideoDemoPlaybackCue(step: .openInsights, offsetSeconds: 10.5),
        VideoDemoPlaybackCue(step: .openCoach, offsetSeconds: 14.0),
        VideoDemoPlaybackCue(step: .openProfile, offsetSeconds: 18.0),
    ]
}

public struct VideoDemoLaunchConfiguration: Equatable, Sendable {
    public let isEnabled: Bool
    public let usesMockAccount: Bool
    public let usesBaselineLearningPreview: Bool

    /// 只影响「这是模拟数据」这类归属标记的显示，不影响任何行为——模拟账户
    /// 照旧写自己的状态文件、照旧禁用会污染真实数据的操作。
    ///
    /// 存在的唯一理由是拍 App Store 截图：界面本身要真实，但顶部那条调试横幅
    /// 和各处「模拟」角标是开发期脚手架，不该出现在商店页上。
    ///
    /// 调用方在 Release 下传空数组构造本结构，所以这个开关在正式包里恒为 false。
    public let hidesMockAttribution: Bool

    public init(arguments: [String]) {
        isEnabled = arguments.contains("--video-demo-playback")
        usesBaselineLearningPreview = arguments.contains("--mock-baseline-learning")
        hidesMockAttribution = arguments.contains("--screenshot-mode")
        usesMockAccount =
            isEnabled ||
            usesBaselineLearningPreview ||
            hidesMockAttribution ||
            arguments.contains("--mock-account")
    }
}

public enum AsterStateFileStoreError: Error, Equatable, Sendable {
    case invalidEncryptionKey
    case invalidEncryptedPayload
}

public struct AsterStateFileStore: Sendable {
    private static let encryptedHeader = Data("PULSE1".utf8)

    public let fileURL: URL
    private let encryptionKey: Data?

    public init(fileURL: URL, encryptionKey: Data? = nil) {
        self.fileURL = fileURL
        self.encryptionKey = encryptionKey
    }

    /// The same file under a different key. Deleting everything also throws
    /// away the old data key, and this store captured that key at init — every
    /// write after the wipe would be sealed with a key the Keychain no longer
    /// has, and would be unreadable on next launch. Rekeying keeps the store
    /// usable while making the discarded ciphertext permanently unopenable.
    public func rekeyed(encryptionKey: Data?) -> AsterStateFileStore {
        AsterStateFileStore(fileURL: fileURL, encryptionKey: encryptionKey)
    }

    /// A sibling store in the same directory with the same encryption key.
    /// Used to keep QA mock-account state in its own file so it can never
    /// leak into the production state file.
    public func variant(fileName: String) -> AsterStateFileStore {
        AsterStateFileStore(
            fileURL: fileURL
                .deletingLastPathComponent()
                .appendingPathComponent(fileName),
            encryptionKey: encryptionKey
        )
    }

    public func load() -> AsterState? {
        guard
            let data = try? Data(contentsOf: fileURL),
            let plaintext = try? decodeStoredData(data),
            let state = try? JSONDecoder().decode(AsterState.self, from: plaintext)
        else {
            return nil
        }
        return state
    }

    public func save(_ state: AsterState) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        try excludeFromBackup(directory)
        let plaintext = try JSONEncoder().encode(state)
        let storedData = try encodeStoredData(plaintext)
        #if os(iOS)
        try storedData.write(
            to: fileURL,
            options: [.atomic, .completeFileProtection]
        )
        #else
        try storedData.write(to: fileURL, options: [.atomic])
        #endif
        try excludeFromBackup(fileURL)
    }

    public func migrateLegacyFileIfNeeded() throws {
        guard
            encryptionKey != nil,
            let storedData = try? Data(contentsOf: fileURL),
            !storedData.starts(with: Self.encryptedHeader)
        else {
            return
        }
        let state = try JSONDecoder().decode(AsterState.self, from: storedData)
        try save(state)
    }

    public func delete() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path()) else {
            return
        }
        try FileManager.default.removeItem(at: fileURL)
    }

    private func encodeStoredData(_ plaintext: Data) throws -> Data {
        guard let encryptionKey else {
            return plaintext
        }
        guard encryptionKey.count == 32 else {
            throw AsterStateFileStoreError.invalidEncryptionKey
        }
        let sealed = try AES.GCM.seal(
            plaintext,
            using: SymmetricKey(data: encryptionKey)
        )
        guard let combined = sealed.combined else {
            throw AsterStateFileStoreError.invalidEncryptedPayload
        }
        return Self.encryptedHeader + combined
    }

    private func decodeStoredData(_ storedData: Data) throws -> Data {
        guard storedData.starts(with: Self.encryptedHeader) else {
            return storedData
        }
        guard let encryptionKey, encryptionKey.count == 32 else {
            throw AsterStateFileStoreError.invalidEncryptionKey
        }
        let combined = storedData.dropFirst(Self.encryptedHeader.count)
        guard !combined.isEmpty else {
            throw AsterStateFileStoreError.invalidEncryptedPayload
        }
        let box = try AES.GCM.SealedBox(combined: combined)
        return try AES.GCM.open(
            box,
            using: SymmetricKey(data: encryptionKey)
        )
    }

    private func excludeFromBackup(_ url: URL) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableURL = url
        try mutableURL.setResourceValues(values)
    }
}

public struct ChineseDayHeader: Equatable, Sendable {
    public let greeting: String
    public let dateText: String

    public init(greeting: String, dateText: String) {
        self.greeting = greeting
        self.dateText = dateText
    }

    public static func make(
        at date: Date = Date(),
        calendar inputCalendar: Calendar = .autoupdatingCurrent,
        language: AppLanguage = LocalizationStore.shared.current
    ) -> ChineseDayHeader {
        var calendar = inputCalendar
        calendar.locale = language.locale
        let hour = calendar.component(.hour, from: date)

        // 中文把白天切成五段（上午/中午/下午…），英文只有 morning /
        // afternoon / evening。所以分档不能共用一套边界，各写各的。
        let greetingKey: String
        switch language {
        case .chineseSimplified:
            greetingKey = switch hour {
            case 0..<5: "day.greeting.lateNight"
            case 5..<9: "day.greeting.earlyMorning"
            case 9..<12: "day.greeting.morning"
            case 12..<14: "day.greeting.noon"
            case 14..<18: "day.greeting.afternoon"
            default: "day.greeting.evening"
            }
        case .english:
            greetingKey = switch hour {
            case 0..<5: "day.greeting.lateNight"
            case 5..<12: "day.greeting.morning"
            case 12..<18: "day.greeting.afternoon"
            default: "day.greeting.evening"
            }
        }

        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = language.locale
        formatter.timeZone = calendar.timeZone
        // 格式串本身就是要翻的东西：`M月d日，EEEE` 在英文下会原样打出汉字。
        // 这里不用 `setLocalizedDateFormatFromTemplate`，因为它会把中文里那个
        // 全角逗号吃掉，改动现有中文输出。
        formatter.dateFormat = L("day.header.dateFormat", language: language)

        return ChineseDayHeader(
            greeting: L(greetingKey, language: language),
            dateText: formatter.string(from: date)
        )
    }
}

public struct MealImageLabel: Equatable, Sendable {
    public let identifier: String
    public let confidence: Double

    public init(identifier: String, confidence: Double) {
        self.identifier = identifier
        self.confidence = min(max(confidence, 0), 1)
    }
}

public enum LocalMealClassifier {
    private struct Estimate {
        let keywords: [String]
        let name: String
        let calories: Int
    }

    private static let estimates: [Estimate] = [
        Estimate(
            keywords: ["salmon", "fish", "sushi"],
            name: L("meal.estimate.salmon"),
            calories: 650
        ),
        Estimate(
            keywords: ["sandwich", "burger", "hamburger"],
            name: L("meal.estimate.sandwich"),
            calories: 420
        ),
        Estimate(
            keywords: ["salad", "vegetable", "broccoli", "greens"],
            name: L("meal.estimate.salad"),
            calories: 350
        ),
        Estimate(
            keywords: ["rice", "risotto", "pilaf"],
            name: L("meal.estimate.rice"),
            calories: 520
        ),
        Estimate(
            keywords: ["noodle", "pasta", "spaghetti", "ramen"],
            name: L("meal.estimate.noodles"),
            calories: 560
        ),
        Estimate(
            keywords: ["soup", "stew", "chowder"],
            name: L("meal.estimate.soup"),
            calories: 180
        ),
        Estimate(
            keywords: ["coffee", "espresso", "latte", "cappuccino"],
            name: L("meal.estimate.coffee"),
            calories: 120
        ),
        Estimate(
            keywords: ["tea", "teapot"],
            name: L("meal.estimate.tea"),
            calories: 0
        ),
        Estimate(
            keywords: ["egg", "omelet"],
            name: L("meal.estimate.eggs"),
            calories: 160
        ),
        Estimate(
            keywords: ["cake", "dessert", "pastry", "bread"],
            name: L("meal.estimate.pastry"),
            calories: 380
        ),
    ]

    /// 认不出来时返回 nil，而不是编一条「餐食 500 kcal」。
    ///
    /// 那条兜底看着像识别结果：名字、份量、热量、把握度俱全，只是那个 500
    /// 跟照片毫无关系——对着一包湿巾也照给。用户点保存，500 kcal 就进了当天
    /// 的热量汇总。缺一条记录，比多一条假记录好。
    public static func analyze(labels: [MealImageLabel]) -> MealAnalysisResponse? {
        for label in labels.sorted(by: { $0.confidence > $1.confidence }) {
            let normalized = label.identifier.lowercased()
            guard let estimate = estimates.first(where: { estimate in
                estimate.keywords.contains { normalized.contains($0) }
            }) else {
                continue
            }

            // Vision 的置信度说的是"这张图里有蔬菜"，不是"这份是 350 kcal"。
            // 热量在这条路上永远来自上面那张常量表，跟图里的份量无关——
            // 一盒圣女果和一大盆沙拉查到的是同一个数。把这两件事共用一个
            // 0.9 展示出去，用户会以为那个热量也有九成把握。
            // 上限压到 0.5：表值就该看起来像粗估。
            return response(
                name: estimate.name,
                calories: estimate.calories,
                confidence: min(0.5, max(0.35, label.confidence))
            )
        }

        return nil
    }

    private static func response(
        name: String,
        calories: Int,
        confidence: Double
    ) -> MealAnalysisResponse {
        MealAnalysisResponse(
            title: L("meal.title"),
            items: [
                MealAnalysisItem(
                    name: name,
                    quantity: 1,
                    unit: L("meal.unit.serving"),
                    caloriesPerUnit: calories,
                    confidence: confidence
                ),
            ]
        )
    }
}

public enum CoachPrompt: String, CaseIterable, Identifiable, Sendable {
    case activity
    case focus
    case food

    public var id: String {
        rawValue
    }

    public var label: String {
        switch self {
        case .activity:
            L("coach.prompt.activity")
        case .focus:
            L("coach.prompt.focus")
        case .food:
            L("coach.prompt.food")
        }
    }
}

public struct CoachAnswer: Equatable, Sendable {
    public let title: String
    public let body: String
    public let evidence: [String]
    public let disclaimer: String

    public init(
        title: String,
        body: String,
        evidence: [String],
        disclaimer: String
    ) {
        self.title = title
        self.body = body
        self.evidence = evidence
        self.disclaimer = disclaimer
    }
}

public enum LocalCoach {
    public static func answer(
        to prompt: CoachPrompt,
        state: AsterState,
        trainingLoads: [TrainingLoadSample] = [],
        now: Date = Date()
    ) -> CoachAnswer {
        let sleep = state.metrics.first { $0.id == .sleep }?.value ?? L("coach.value.unavailable")
        let steps = state.metrics.first { $0.id == .steps }?.value ?? L("coach.value.unavailable")
        let disclaimer = L("coach.disclaimer")

        switch prompt {
        case .activity:
            let combinedTrainingLoads = trainingLoads + state.workouts.map {
                TrainingLoadSample.inferred(from: $0)
            }
            let readiness = ExerciseReadinessEstimator.assess(
                history: state.healthHistory,
                trainingLoads: combinedTrainingLoads,
                now: now
            )
            if readiness.level != .unknown {
                return CoachAnswer(
                    title: prompt.label,
                    body: readiness.guidance,
                    evidence: readiness.evidence,
                    disclaimer: disclaimer
                )
            }
            let body: String
            if state.recovery.score >= 75 {
                body = L("coach.activity.goodRecovery")
            } else if state.recovery.score >= 50 {
                body = L("coach.activity.moderateRecovery")
            } else {
                body = L("coach.activity.lowRecovery")
            }
            return CoachAnswer(
                title: prompt.label,
                body: body,
                evidence: [L("coach.evidence.recovery", "\(state.recovery.score)"), L("coach.evidence.sleep", sleep)],
                disclaimer: disclaimer
            )

        case .focus:
            return CoachAnswer(
                title: prompt.label,
                body: L("coach.focus.body"),
                evidence: [L("coach.evidence.steps", steps), L("coach.evidence.recovery", "\(state.recovery.score)" )],
                disclaimer: disclaimer
            )

        case .food:
            let calories = state.currentMeal.estimatedCalories
            return CoachAnswer(
                title: prompt.label,
                body: L("coach.food.body", "\(calories)"),
                evidence: [L("coach.evidence.mealEstimate"), L("coach.evidence.recognizedItems", "\(state.currentMeal.items.count)")],
                disclaimer: disclaimer
            )
        }
    }
}

/// 语音识别结果如何落进已有的输入框文字。
///
/// 覆盖式写入会吞掉用户已经打好的半句话——先打字、再改用口述是很常见的
/// 顺序，尤其是补记那种「昨晚忘戴手表」的长句。
public enum DictationInput {
    public static func merged(base: String, dictation: String) -> String {
        guard !base.isEmpty else { return dictation }
        // 中文之间不补空格；只有上一段以英文字母或数字结尾时才需要分隔。
        let needsSpace = base.last.map { $0.isASCII && ($0.isLetter || $0.isNumber) } == true
        return base + (needsSpace ? " " : "") + dictation
    }
}
