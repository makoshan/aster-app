import Foundation
import Testing
@testable import AsterCore

/// 把界面语言钉在简体中文。
///
/// 仓库里绝大多数测试断言的是中文文案。不钉的话，`LocalizationStore` 会去读
/// 机器的系统语言——同一份测试在英文系统的 Mac 或 CI 上会整批失败，而失败原因
/// 跟被测逻辑毫无关系。
///
/// 只设不还原：所有用到它的套件要的都是同一个值，并发设同一个值没有竞态；
/// 还原反而会让先跑完的套件把后跑的套件掀翻。
struct PinnedChineseTrait: SuiteTrait, TestTrait, TestScoping {
    func provideScope(
        for test: Test,
        testCase: Test.Case?,
        performing function: () async throws -> Void
    ) async throws {
        LocalizationStore.shared.override = .chineseSimplified
        try await function()
    }
}

extension Trait where Self == PinnedChineseTrait {
    static var pinnedChinese: Self { Self() }
}

@Suite("Interface language")
struct LocalizationTests {
    @Test("system language resolution accepts the tags Apple actually hands out")
    func systemLanguageResolution() {
        #expect(AppLanguage.matching(preferredLanguages: ["zh-Hans-CN"]) == .chineseSimplified)
        #expect(AppLanguage.matching(preferredLanguages: ["en-US"]) == .english)
        #expect(AppLanguage.matching(preferredLanguages: ["en"]) == .english)
        // 首选语言不受支持时不该跳过后面那些受支持的。
        #expect(AppLanguage.matching(preferredLanguages: ["fr-FR", "en-GB"]) == .english)
    }

    @Test("unsupported Chinese variants fall back to Simplified, not English")
    func chineseVariantsFallBackToChinese() {
        // 繁体和粤语用户看简体，比看英文近得多。
        #expect(AppLanguage.matching(preferredLanguages: ["zh-Hant-TW"]) == .chineseSimplified)
        #expect(AppLanguage.matching(preferredLanguages: ["yue-Hans"]) == .chineseSimplified)
        #expect(AppLanguage.matching(preferredLanguages: []) == .chineseSimplified)
    }

    /// 这条测的是查表本身有没有真的按语言分流。
    ///
    /// 之前 `.lproj` 目录名大小写对不上时，查表会静默回落到宿主 bundle，两种
    /// 语言拿回同一份文案——界面看着「没翻译」，但没有任何报错。
    @Test("each language resolves to its own table, never a silent fallback")
    func languagesResolveToDistinctTables() {
        #expect(L("day.greeting.evening", language: .chineseSimplified) == "晚上好")
        #expect(L("day.greeting.evening", language: .english) == "Good evening")
        #expect(
            L("day.header.dateFormat", language: .chineseSimplified)
                != L("day.header.dateFormat", language: .english)
        )
    }

    /// 漏翻一条 key 在运行时是看不见的：回落链会给出中文，界面上只是「这句
    /// 没翻」，没有报错、没有崩溃，靠人眼一屏屏找。这条测试把它变成红灯。
    @Test("both languages define exactly the same keys")
    func translationTablesCoverTheSameKeys() throws {
        let chinese = try Self.table(for: .chineseSimplified)
        let english = try Self.table(for: .english)

        let missingInEnglish = Set(chinese.keys).subtracting(english.keys).sorted()
        let missingInChinese = Set(english.keys).subtracting(chinese.keys).sorted()
        #expect(missingInEnglish.isEmpty, "英文缺少：\(missingInEnglish)")
        #expect(missingInChinese.isEmpty, "中文缺少：\(missingInChinese)")
    }

    @Test("translation tables never define the same key twice")
    func translationTablesContainNoDuplicateKeys() throws {
        for language in AppLanguage.allCases {
            let duplicates = try Self.duplicateKeys(for: language)
            #expect(duplicates.isEmpty, "\(language.rawValue) 重复定义：\(duplicates)")
        }
    }

    /// 占位符对不上是会出事的，不只是难看：`String(format:)` 拿到比格式串要求
    /// 更少的参数会读到垃圾内存，多了则默默丢掉数值——「今天已走 」后面空一片。
    @Test("placeholders match between languages, argument for argument")
    func placeholdersMatchAcrossLanguages() throws {
        let chinese = try Self.table(for: .chineseSimplified)
        let english = try Self.table(for: .english)

        for (key, zhValue) in chinese {
            guard let enValue = english[key] else { continue }
            #expect(
                Self.placeholders(in: zhValue) == Self.placeholders(in: enValue),
                "\(key) 的占位符不一致：中文 \(Self.placeholders(in: zhValue))，英文 \(Self.placeholders(in: enValue))"
            )
        }
    }

    private static func table(for language: AppLanguage) throws -> [String: String] {
        let folder = try #require(
            Bundle.module.localizations.first {
                $0.caseInsensitiveCompare(language.rawValue) == .orderedSame
            },
            "找不到 \(language.rawValue) 的 lproj"
        )
        let path = try #require(
            Bundle.module.path(forResource: folder, ofType: "lproj")
                .map { $0 + "/Core.strings" }
        )
        let contents = try #require(NSDictionary(contentsOfFile: path) as? [String: String])
        return contents
    }

    private static func duplicateKeys(for language: AppLanguage) throws -> [String] {
        let folder = try #require(
            Bundle.module.localizations.first {
                $0.caseInsensitiveCompare(language.rawValue) == .orderedSame
            }
        )
        let path = try #require(
            Bundle.module.path(forResource: folder, ofType: "lproj")
                .map { $0 + "/Core.strings" }
        )
        let source = try String(contentsOfFile: path, encoding: .utf8)
        let pattern = try NSRegularExpression(pattern: #"(?m)^\s*\"((?:\\.|[^\"\\])+)\"\s*="#)
        let range = NSRange(source.startIndex..., in: source)
        var seen: Set<String> = []
        var duplicates: Set<String> = []
        for match in pattern.matches(in: source, range: range) {
            guard let keyRange = Range(match.range(at: 1), in: source) else { continue }
            let key = String(source[keyRange])
            if !seen.insert(key).inserted {
                duplicates.insert(key)
            }
        }
        return duplicates.sorted()
    }

    /// 只数带序号的占位符（`%1$@`、`%2$d`）。`%%` 是转义的百分号，不是参数。
    private static func placeholders(in value: String) -> [String] {
        let pattern = try? NSRegularExpression(pattern: "%(\\d+\\$)?[@dfs]")
        let range = NSRange(value.startIndex..., in: value)
        let escaped = value.replacingOccurrences(of: "%%", with: "")
        let escapedRange = NSRange(escaped.startIndex..., in: escaped)
        _ = range
        return (pattern?.matches(in: escaped, range: escapedRange) ?? []).compactMap {
            Range($0.range, in: escaped).map { String(escaped[$0]) }
        }.sorted()
    }

    /// 读数在同步那一刻就被拼成了字符串并写进状态文件。这条测的是显示时有没有
    /// 真的重新拼过——否则换语言时数字旁边会一直挂着旧语言的单位。
    @Test("readings are re-rendered at display time, not replayed from storage")
    func readingsAreReformattedNotReplayed() {
        let stale = Self.summary(
            id: "steps",
            displayValue: "8000 步",
            numericValue: 8_000,
            unit: GoogleHealthUnit.steps.rawValue
        )
        // 存的是「8000 步」，重拼后带上千位分隔符——说明走的不是存下来那份。
        #expect(stale.formattedValue == "8,000 步")

        // 旧状态文件里的单位是中文，得认回来。
        let legacy = Self.summary(
            id: "steps",
            displayValue: "8000 步",
            numericValue: 8_000,
            unit: "步"
        )
        #expect(legacy.formattedValue == "8,000 步")

        // 认不出来的单位不该把读数弄丢：退回存下来的那份，好过显示一个裸数字。
        let opaque = Self.summary(
            id: "activity-level",
            displayValue: "较活跃",
            numericValue: nil,
            unit: nil
        )
        #expect(opaque.formattedValue == "较活跃")
    }

    @Test("sleep reads as hours and minutes, never as a raw minute count")
    func sleepUsesDurationFormatting() {
        let sleep = Self.summary(
            id: "sleep",
            displayValue: "6时48分",
            numericValue: 408,
            unit: GoogleHealthUnit.minutes.rawValue
        )
        // 单位是分钟，但「408 分钟」没人想读。
        #expect(sleep.formattedValue == "6时48分")
        #expect(GoogleHealthUnit.durationText(minutes: 45) == "45 分钟")
    }

    /// 数值的精度是同步时就定好的，显示层不该改动它。
    @Test("re-rendering neither truncates decimals nor invents them")
    func reformattingPreservesPrecision() {
        let distance = Self.summary(
            id: "distance",
            displayValue: "5.23 公里",
            numericValue: 5.23,
            unit: GoogleHealthUnit.kilometers.rawValue
        )
        #expect(distance.formattedValue == "5.23 公里")

        let spo2 = Self.summary(
            id: "daily-oxygen-saturation",
            displayValue: "97%",
            numericValue: 97,
            unit: GoogleHealthUnit.percent.rawValue
        )
        // 整数不该长出「.0」，百分号前也不该多个空格。
        #expect(spo2.formattedValue == "97%")
    }

    private static func summary(
        id: String,
        displayValue: String?,
        numericValue: Double?,
        unit: String?
    ) -> GoogleHealthMetricSummary {
        GoogleHealthMetricSummary(
            id: id,
            title: id,
            category: GoogleHealthCategory.activity.rawValue,
            status: .available,
            displayValue: displayValue,
            numericValue: numericValue,
            unit: unit,
            period: GoogleHealthPeriod.today.rawValue,
            source: nil,
            observedAt: nil,
            detail: nil,
            error: nil
        )
    }

    @Test("an explicit choice outlives the launch that made it")
    func overrideIsPersisted() throws {
        let suiteName = "pulse.localization.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LocalizationStore(defaults: defaults, preferredLanguages: ["zh-Hans-CN"])
        #expect(store.override == nil)
        #expect(store.current == .chineseSimplified)

        store.override = .english
        #expect(store.current == .english)

        // 重开一次 App：选择要还在。
        let reopened = LocalizationStore(defaults: defaults, preferredLanguages: ["zh-Hans-CN"])
        #expect(reopened.override == .english)
        #expect(reopened.current == .english)

        // 改回「跟随系统」不是「改成中文」——系统换成英文时它得跟着走。
        reopened.override = nil
        #expect(reopened.current == .chineseSimplified)
        let onEnglishPhone = LocalizationStore(defaults: defaults, preferredLanguages: ["en-US"])
        #expect(onEnglishPhone.current == .english)
    }

    @Test("switching languages notifies the interface")
    func switchingPostsNotification() async throws {
        let suiteName = "pulse.localization.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = LocalizationStore(defaults: defaults, preferredLanguages: ["zh-Hans-CN"])

        let notifications = NotificationCenter.default.notifications(
            named: LocalizationStore.didChangeNotification
        )
        var iterator = notifications.makeAsyncIterator()

        async let received: Notification? = iterator.next()
        try await Task.sleep(for: .milliseconds(20))
        store.override = .english
        #expect(await received != nil)

        // 设成同一个值不该惊动界面：每次都重建视图树会白白丢掉滚动位置。
        store.override = .english
        #expect(store.current == .english)
    }
}
