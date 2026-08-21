import Foundation
import Testing
@testable import AsterCore

@Suite("Chat scroll policy")
struct ChatScrollPolicyTests {
    private static let ids = (0 ..< 8).map { _ in UUID() }

    private static func snapshot(_ count: Int, lastLength: Int = 10) -> ChatScrollPolicy.Snapshot {
        ChatScrollPolicy.Snapshot(ids: Array(ids.prefix(count)), lastContentLength: lastLength)
    }

    @Test("首帧直接定位到底，不动画")
    func firstRenderJumps() {
        #expect(
            ChatScrollPolicy.decide(
                old: Self.snapshot(0), new: Self.snapshot(3),
                isAtBottom: true, hasRendered: false
            ) == .jump
        )
    }

    @Test("用户翻历史时流式增长不把他拽回底部")
    func streamingDoesNotYankScrolledUpReader() {
        #expect(
            ChatScrollPolicy.decide(
                old: Self.snapshot(3, lastLength: 10), new: Self.snapshot(3, lastLength: 40),
                isAtBottom: false, hasRendered: true
            ) == .none
        )
    }

    @Test("用户翻历史时新消息到达也不打扰")
    func appendDoesNotYankScrolledUpReader() {
        #expect(
            ChatScrollPolicy.decide(
                old: Self.snapshot(3), new: Self.snapshot(4),
                isAtBottom: false, hasRendered: true
            ) == .none
        )
    }

    @Test("停在底部时流式增长带动画")
    func streamingGrowthAnimates() {
        #expect(
            ChatScrollPolicy.decide(
                old: Self.snapshot(3, lastLength: 10), new: Self.snapshot(3, lastLength: 11),
                isAtBottom: true, hasRendered: true
            ) == .animated
        )
    }

    @Test("id 和长度都没变就不滚")
    func idleDoesNothing() {
        #expect(
            ChatScrollPolicy.decide(
                old: Self.snapshot(3, lastLength: 10), new: Self.snapshot(3, lastLength: 10),
                isAtBottom: true, hasRendered: true
            ) == .none
        )
    }

    @Test("尾部追加少量消息带动画", arguments: [1, 2, 3])
    func smallAppendAnimates(_ added: Int) {
        #expect(
            ChatScrollPolicy.decide(
                old: Self.snapshot(3), new: Self.snapshot(3 + added),
                isAtBottom: true, hasRendered: true
            ) == .animated
        )
    }

    @Test("一次注水超过阈值不逐条动画")
    func bulkAppendJumps() {
        #expect(
            ChatScrollPolicy.decide(
                old: Self.snapshot(3), new: Self.snapshot(8),
                isAtBottom: true, hasRendered: true
            ) == .jump
        )
    }

    @Test("换会话（前缀对不上）直接跳到底")
    func conversationSwitchJumps() {
        let other = ChatScrollPolicy.Snapshot(
            ids: [UUID(), UUID()], lastContentLength: 5
        )
        #expect(
            ChatScrollPolicy.decide(
                old: Self.snapshot(3), new: other,
                isAtBottom: true, hasRendered: true
            ) == .jump
        )
    }

    @Test("流式那条被最终消息替换时跳到底，不当成新会话丢掉滚动")
    func streamingReplacedByFinalMessageJumps() {
        let streaming = ChatScrollPolicy.Snapshot(
            ids: Array(Self.ids.prefix(2)) + [UUID()], lastContentLength: 40
        )
        let final = ChatScrollPolicy.Snapshot(
            ids: Array(Self.ids.prefix(2)) + [UUID()], lastContentLength: 40
        )
        #expect(
            ChatScrollPolicy.decide(
                old: streaming, new: final,
                isAtBottom: true, hasRendered: true
            ) == .jump
        )
    }

    @Test("消息被清空后回到首帧语义")
    func clearedTranscriptJumps() {
        #expect(
            ChatScrollPolicy.decide(
                old: Self.snapshot(5), new: Self.snapshot(0, lastLength: 0),
                isAtBottom: true, hasRendered: true
            ) == .jump
        )
    }
}
