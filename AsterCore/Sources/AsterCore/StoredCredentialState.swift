import Foundation

/// 本机凭据这一刻处于什么状态。
///
/// 存在的理由只有一个：**「读不到」和「不存在」不是同一件事。**
/// iOS 的 keychain 在锁屏时读不出 `WhenUnlocked` 那类条目，后台刷新恰恰
/// 跑在锁屏时。把这两种情况都当成「用户撤销了授权」，就会在用户什么都没做
/// 的情况下删掉他的同步历史——而那份历史删了就回不来了。
public enum StoredCredentialState: Equatable, Sendable {
    /// 确实读到了凭据。
    case present
    /// 确实读过了，确实没有——用户撤销或从未连接。
    case absent
    /// 这一刻读不出来（设备锁着、keychain 报错）。**结论不明。**
    case unreadable

    /// 允不允许把这条来源已经同步下来的数据删掉。
    ///
    /// 只有 `.absent` 允许。`.unreadable` 一律不删——宁可多显示一会儿
    /// 用户已经撤销的数据（下次解锁就会纠正），也不能删掉他还拥有的历史。
    /// 这两种错误的代价不对称。
    public var allowsDiscardingSyncedData: Bool {
        self == .absent
    }

    /// 能不能拿这条凭据去发请求。
    public var isUsable: Bool {
        self == .present
    }
}
