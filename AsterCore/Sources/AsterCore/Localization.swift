import Foundation

/// App 支持的界面语言。
///
/// `rawValue` 直接就是 `.lproj` 目录名，因为查表时要拿它去 bundle 里定位子
/// bundle；多写一层映射只会让「加一门语言」变成改两处。
public enum AppLanguage: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case chineseSimplified = "zh-Hans"
    case english = "en"

    public var id: String { rawValue }

    /// 语言自己的名字。语言选择器里不该用当前界面语言去称呼另一门语言——
    /// 一个只看得懂英文的用户在中文界面里找不到「英语」这两个字。
    public var nativeName: String {
        switch self {
        case .chineseSimplified: "简体中文"
        case .english: "English"
        }
    }

    /// 排版和度量换算跟着界面语言走，而不是跟着系统区域走。用户把界面切成
    /// 英文，日期还按 `zh_CN` 格式化的话，那半句中文会突然冒出来。
    public var locale: Locale {
        Locale(identifier: rawValue)
    }

    /// 语音识别、朗读和后端接口要的是带地区的标签。它们都不认 `zh-Hans` 这种
    /// 只有脚本没有地区的写法——传进去会直接拿不到识别器或音色。
    public var speechLanguageTag: String {
        switch self {
        case .chineseSimplified: "zh-CN"
        case .english: "en-US"
        }
    }

    /// 从系统偏好语言列表里挑第一门我们支持的。系统给的是 BCP 47 标签
    /// （`zh-Hans-CN`、`en-US`），只能前缀匹配。
    public static func matching(preferredLanguages: [String]) -> AppLanguage {
        for tag in preferredLanguages {
            let lowered = tag.lowercased()
            if lowered.hasPrefix("zh-hans") || lowered == "zh" || lowered.hasPrefix("zh-cn") {
                return .chineseSimplified
            }
            if lowered.hasPrefix("zh") {
                // 繁体/粤语暂时没有单独译文，回落到简体好过回落到英文。
                return .chineseSimplified
            }
            if lowered.hasPrefix("en") {
                return .english
            }
        }
        return .chineseSimplified
    }
}

/// 当前界面语言的唯一事实来源。
///
/// 放在 Core 而不是 App，是因为叙述引擎自己要出文案：如果语言只存在 App 层，
/// 首页那些句子就永远是中文，切换器等于只翻了标签。
///
/// 用锁而不是 actor：查表调用密集且都是同步的，`await` 会把整个叙述层染成
/// 异步。
public final class LocalizationStore: @unchecked Sendable {
    public static let shared = LocalizationStore()

    /// 用户在 App 内选定的语言；`nil` 表示跟随系统。
    public static let overrideDefaultsKey = "pulse.appLanguageOverride"

    /// 语言变化时发出，App 层据此刷新界面。
    public static let didChangeNotification = Notification.Name(
        "AsterCore.localizationDidChange"
    )

    private let lock = NSLock()
    private let defaults: UserDefaults
    private var storedOverride: AppLanguage?
    private var systemLanguage: AppLanguage
    private var bundleCache: [ObjectIdentifier: [AppLanguage: Bundle]] = [:]

    public init(
        defaults: UserDefaults = .standard,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) {
        self.defaults = defaults
        systemLanguage = AppLanguage.matching(preferredLanguages: preferredLanguages)
        storedOverride = defaults.string(forKey: Self.overrideDefaultsKey)
            .flatMap(AppLanguage.init(rawValue:))
    }

    /// `nil` 表示跟随系统。
    public var override: AppLanguage? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedOverride
        }
        set {
            lock.lock()
            let changed = storedOverride != newValue
            storedOverride = newValue
            if let newValue {
                defaults.set(newValue.rawValue, forKey: Self.overrideDefaultsKey)
            } else {
                defaults.removeObject(forKey: Self.overrideDefaultsKey)
            }
            lock.unlock()
            guard changed else { return }
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    public var current: AppLanguage {
        lock.lock()
        defer { lock.unlock() }
        return storedOverride ?? systemLanguage
    }

    public var locale: Locale {
        current.locale
    }

    /// 在指定 bundle 里查当前语言的文案。
    ///
    /// 回落链是「当前语言 → 简体中文 → key 本身」。少一层中文回落的话，英文
    /// 译文漏掉一条，界面上出现的就是一个裸 key 而不是一句中文。
    ///
    /// `tables` 按顺序试。key 本身带命名空间，不会撞，所以这里只是省掉调用方
    /// 每次都要交代自己的文案放在哪张表里。
    public func string(
        _ key: String,
        tables: [String?],
        in bundle: Bundle,
        language: AppLanguage? = nil
    ) -> String {
        let language = language ?? current
        for table in tables {
            if let hit = lookup(key, table: table, language: language, in: bundle) {
                return hit
            }
        }
        if language != .chineseSimplified {
            for table in tables {
                if let hit = lookup(
                    key,
                    table: table,
                    language: .chineseSimplified,
                    in: bundle
                ) {
                    return hit
                }
            }
        }
        assertionFailure("缺少本地化文案：\(key)")
        return key
    }

    private func lookup(
        _ key: String,
        table: String?,
        language: AppLanguage,
        in bundle: Bundle
    ) -> String? {
        let sentinel = "\u{0}pulse.missing\u{0}"
        let resolved = localizedBundle(for: language, in: bundle)
        let value = resolved.localizedString(forKey: key, value: sentinel, table: table)
        return value == sentinel ? nil : value
    }

    private func localizedBundle(for language: AppLanguage, in bundle: Bundle) -> Bundle {
        let owner = ObjectIdentifier(bundle)
        lock.lock()
        if let cached = bundleCache[owner]?[language] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        // 目录名的大小写不能指望：SwiftPM 打包时会把 `zh-Hans.lproj` 写成
        // `zh-hans.lproj`，Xcode 则原样保留。精确匹配查不到时会静默回落到宿主
        // bundle，于是「指定中文」拿回来的却是系统语言的文案。
        let folder = bundle.localizations.first {
            $0.caseInsensitiveCompare(language.rawValue) == .orderedSame
        } ?? language.rawValue
        let resolved = bundle.path(forResource: folder, ofType: "lproj")
            .flatMap(Bundle.init(path:)) ?? bundle
        lock.lock()
        bundleCache[owner, default: [:]][language] = resolved
        lock.unlock()
        return resolved
    }
}

/// Core 文案所在的 bundle。
///
/// 这些源文件有两个宿主：SwiftPM 编成 `AsterCore` 包（跑单元测试），
/// Xcode 则把同一批文件直接编进 App target。后者没有 `Bundle.module`，所以
/// 这里必须分支——不分支的话 App 根本编不过。
enum LocalizedText {
    /// 先 `Core.strings`（叙述引擎），再 `Localizable.strings`（App 界面）。
    ///
    /// 分成两张表是因为它们的宿主不同：`Core.strings` 同时是 SwiftPM 包的资源，
    /// 单元测试要能读到；`Localizable.strings` 只属于 App target。塞进同一个
    /// 文件名的话，两者在 App bundle 的同一个 `.lproj` 里会互相覆盖。
    static let tables: [String?] = ["Core", nil]

    /// SwiftPM 编成 `AsterCore` 包时有 `Bundle.module`；Xcode 把同一批源
    /// 文件直接编进 App target 时没有，只能落到 `Bundle.main`。
    static var bundle: Bundle {
        #if SWIFT_PACKAGE
        .module
        #else
        .main
        #endif
    }
}

/// 全局文案查表。
///
/// 叙述引擎里的句子几乎都带插值，所以统一走 `String(format:)`：中英文的语序
/// 不一样，占位符必须能在译文里换位置（`%1$@`）。
public func L(_ key: String) -> String {
    LocalizationStore.shared.string(key, tables: LocalizedText.tables, in: LocalizedText.bundle)
}

/// 指定语言查表，不受全局状态影响。
///
/// 给的是纯函数入口：测试要断言「同一份数据在中英文下各出什么句子」，靠改全局
/// 语言再断言的话，并行跑的测试会互相掀桌子。
public func L(_ key: String, language: AppLanguage) -> String {
    LocalizationStore.shared.string(
        key,
        tables: LocalizedText.tables,
        in: LocalizedText.bundle,
        language: language
    )
}

public func L(
    _ key: String,
    language: AppLanguage,
    _ arguments: any CVarArg...
) -> String {
    String(
        format: LocalizationStore.shared.string(
            key,
            tables: LocalizedText.tables,
            in: LocalizedText.bundle,
            language: language
        ),
        locale: language.locale,
        arguments: arguments
    )
}

public func L(_ key: String, _ arguments: any CVarArg...) -> String {
    String(
        format: LocalizationStore.shared.string(
            key,
            tables: LocalizedText.tables,
            in: LocalizedText.bundle
        ),
        locale: LocalizationStore.shared.locale,
        arguments: arguments
    )
}

public extension Date {
    /// 跟界面语言走的日期时间格式化。
    ///
    /// `formatted()` 吃的是系统 locale——用户在 App 内切成英文后，日期还按
    /// 系统语言排（英文界面里冒出「2026年8月9日」）。用户可见的日期一律走
    /// 这个，locale 由 `LocalizationStore` 说了算。
    func pulseFormatted(
        date: Date.FormatStyle.DateStyle = .abbreviated,
        time: Date.FormatStyle.TimeStyle = .shortened
    ) -> String {
        formatted(
            Date.FormatStyle(date: date, time: time)
                .locale(LocalizationStore.shared.locale)
        )
    }
}
