import Combine
import Foundation
import SwiftUI

/// 把 Core 的语言状态接到 SwiftUI 的刷新机制上。
///
/// 查表函数 `L(...)` 在 `AsterCore/Localization.swift`；界面里一律用它，
/// 不要写 `Text("字面量")`。SwiftUI 的 `LocalizedStringKey` 只认系统语言，用户
/// 在 App 内切成英文时它照旧给中文。`L` 返回普通 `String`，交给 `Text` 走的是
/// verbatim 初始化，语言完全由 `LocalizationStore` 说了算。
@MainActor
final class LocalizationManager: ObservableObject {
    static let shared = LocalizationManager()

    private var cancellable: AnyCancellable?

    private init() {
        cancellable = NotificationCenter.default
            .publisher(for: LocalizationStore.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
    }

    /// `nil` 表示跟随系统。
    var override: AppLanguage? {
        get { LocalizationStore.shared.override }
        set { LocalizationStore.shared.override = newValue }
    }

    var current: AppLanguage {
        LocalizationStore.shared.current
    }
}

private struct LocalizedRootModifier: ViewModifier {
    @ObservedObject private var localization = LocalizationManager.shared

    func body(content: Content) -> some View {
        content
            .environment(\.locale, localization.current.locale)
            // 换语言时整棵树重建。SwiftUI 只重算依赖了 `@Published` 的视图，
            // 而绝大多数文案是在 `body` 里直接调 `L(...)` 拿到的普通字符串，
            // 不重建就会留下一半旧语言。
            .id(localization.current)
    }
}

extension View {
    /// 只该用在根视图上。
    func localizedRoot() -> some View {
        modifier(LocalizedRootModifier())
    }
}
