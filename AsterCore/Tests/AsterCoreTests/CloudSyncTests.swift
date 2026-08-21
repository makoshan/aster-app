import Foundation
import Testing
@testable import AsterCore

@Suite("Encrypted iCloud synchronization")
struct CloudSyncTests {
    /// 带一句可识别明文的搬运档：用来证明密文里找不到它。
    private func sampleProfile() -> PortableProfile {
        var profile = PortableProfile()
        profile.biologicalSex = .female
        profile.moodCheckIns = [
            MoodCheckIn(
                recordedAt: Date(timeIntervalSince1970: 1_722_500_000),
                valence: .pleasant,
                note: "等待真实数据"
            ),
        ]
        return profile
    }

    @Test("cloud snapshots are encrypted and round-trip with the same key")
    func encryptedSnapshotRoundTrip() throws {
        let key = Data(repeating: 0x2A, count: 32)
        let snapshot = AsterCloudSnapshot(
            updatedAt: Date(timeIntervalSince1970: 1_722_528_000),
            deviceID: "device-a",
            profile: sampleProfile()
        )

        let payload = try EncryptedCloudSnapshotCodec.seal(snapshot, key: key)

        #expect(payload.range(of: Data("等待真实数据".utf8)) == nil)
        #expect(try EncryptedCloudSnapshotCodec.open(payload, key: key) == snapshot)
    }

    @Test("a different iCloud key cannot decrypt a health snapshot")
    func wrongKeyIsRejected() throws {
        let snapshot = AsterCloudSnapshot(
            updatedAt: Date(timeIntervalSince1970: 1_722_528_000),
            deviceID: "device-a",
            profile: sampleProfile()
        )
        let payload = try EncryptedCloudSnapshotCodec.seal(
            snapshot,
            key: Data(repeating: 0x11, count: 32)
        )

        #expect(throws: CloudSyncError.self) {
            try EncryptedCloudSnapshotCodec.open(
                payload,
                key: Data(repeating: 0x22, count: 32)
            )
        }
    }

    @Test("the newest snapshot wins and equal revisions do not rewrite cloud data")
    func newestSnapshotWins() {
        let older = Date(timeIntervalSince1970: 100)
        let newer = Date(timeIntervalSince1970: 200)

        #expect(
            CloudSyncPolicy.decide(localModifiedAt: newer, remoteUpdatedAt: nil)
                == .uploadLocal
        )
        #expect(
            CloudSyncPolicy.decide(localModifiedAt: newer, remoteUpdatedAt: older)
                == .uploadLocal
        )
        #expect(
            CloudSyncPolicy.decide(localModifiedAt: older, remoteUpdatedAt: newer)
                == .downloadRemote
        )
        #expect(
            CloudSyncPolicy.decide(localModifiedAt: newer, remoteUpdatedAt: newer)
                == .noChange
        )
    }

    @Test("mock account snapshots are never eligible for iCloud upload")
    func mockAccountsStayLocal() {
        #expect(CloudSyncPolicy.mayUpload(isMockAccount: false))
        #expect(!CloudSyncPolicy.mayUpload(isMockAccount: true))
    }

    @Test("manual nap sessions stay out of iCloud snapshots and survive downloads locally")
    func napSessionsStayLocal() throws {
        let now = Date(timeIntervalSince1970: 1_785_412_800)
        var local = AsterState.production
        let nap = try local.recordManualNap(
            startedAt: now.addingTimeInterval(-5 * 60),
            endedAt: now,
            now: now
        )

        local.recordDeliveredReminder(
            DeliveredReminder(
                requestIdentifier: "pulse.reminder.stress.adaptive",
                kind: .stress,
                title: "身体负荷正在升高",
                body: "HRV 较个人基线低 18%。",
                deliveredAt: now
            ),
            now: now
        )

        let upload = local.excludingDeviceOnlyRecordsForCloud()
        #expect(upload.sleepNaps.isEmpty)
        // 提醒正文里带着偏离幅度，和睡眠记录一样不能进 CloudKit。
        #expect(upload.reminderInbox.entries.isEmpty)
        #expect(local.sleepNaps == [nap])
        #expect(local.reminderInbox.entries.count == 1)

        var downloaded = AsterState.production
        downloaded.preserveLocalDeviceOnlyRecords(from: local)
        #expect(downloaded.sleepNaps == [nap])
        #expect(downloaded.reminderInbox == local.reminderInbox)
    }

    @Test("a first upload receives a real modification date")
    func firstUploadDateIsNormalized() {
        let now = Date(timeIntervalSince1970: 300)
        #expect(
            CloudSyncPolicy.normalizedUploadDate(
                localModifiedAt: .distantPast,
                now: now
            ) == now
        )
    }
}
