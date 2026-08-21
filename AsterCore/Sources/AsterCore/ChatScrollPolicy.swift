import Foundation

/// 「要不要自动滚到底、滚的时候要不要动画」的全部规则。
///
/// 抽成纯函数是因为这件事只有两个真实 bug，而两个都跟视图无关：
/// 用户往上翻历史时被流式 token 拽回底部；以及批量注水历史时逐条动画。
/// 不碰任何 SwiftUI 类型，可以直接单测。
public enum ChatScrollPolicy {
    /// 判定只需要这两样：id 序列（认得出追加/换会话）和末条长度（认得出流式增长）。
    public struct Snapshot: Equatable, Sendable {
        public let ids: [UUID]
        /// 末条消息的字符数，流式期间就是那条还在长的。
        public let lastContentLength: Int

        public init(ids: [UUID], lastContentLength: Int) {
            self.ids = ids
            self.lastContentLength = lastContentLength
        }
    }

    public enum Decision: Equatable, Sendable {
        /// 用户正在看历史，别动他。
        case none
        /// 直接定位到底，不动画。
        case jump
        /// 带动画滚到底。
        case animated
    }

    /// 一次追加多于这个数就认为是批量注水（读档、切换会话），不逐条动画。
    static let bulkAppendThreshold = 3

    public static func decide(
        old: Snapshot,
        new: Snapshot,
        isAtBottom: Bool,
        hasRendered: Bool
    ) -> Decision {
        // 首帧：先把人放到底部，动画没有意义。
        guard hasRendered else { return .jump }
        // 这条是核心：不在底部说明用户在翻历史，任何自动滚都是打扰。
        guard isAtBottom else { return .none }

        if old.ids == new.ids {
            // id 没变而末条变长 = 流式增长，这是唯一值得动画的情况。
            return new.lastContentLength > old.lastContentLength ? .animated : .none
        }
        if new.ids.count > old.ids.count,
           Array(new.ids.prefix(old.ids.count)) == old.ids,
           new.ids.count - old.ids.count <= bulkAppendThreshold {
            return .animated
        }
        // 前缀对不上（换会话、流式那条被最终消息替换）或一次来太多条：闷头跳到底。
        return .jump
    }
}
