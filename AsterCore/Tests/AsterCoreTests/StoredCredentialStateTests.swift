import Foundation
import Testing
@testable import AsterCore

@Suite("Stored credential state")
struct StoredCredentialStateTests {
    @Test("只有确认不存在时才允许删同步数据", arguments: [
        (StoredCredentialState.absent, true),
        (.present, false),
        (.unreadable, false),
    ])
    func discardPermission(_ pair: (StoredCredentialState, Bool)) {
        #expect(pair.0.allowsDiscardingSyncedData == pair.1)
    }

    /// 这条是本文件存在的全部理由：锁屏读不到 keychain 时，
    /// 后台刷新绝不能把用户的同步历史当成「已撤销授权」删掉。
    @Test("读不到 ≠ 不存在：结论不明时一律不删")
    func unreadableNeverDiscards() {
        #expect(StoredCredentialState.unreadable.allowsDiscardingSyncedData == false)
        #expect(StoredCredentialState.unreadable.isUsable == false)
    }

    @Test("只有确认存在时才拿去发请求", arguments: [
        (StoredCredentialState.present, true),
        (.absent, false),
        (.unreadable, false),
    ])
    func usability(_ pair: (StoredCredentialState, Bool)) {
        #expect(pair.0.isUsable == pair.1)
    }
}
