import CloudKit
import Foundation

enum ICloudSyncServiceError: LocalizedError {
    case accountUnavailable
    case restricted
    case cloudKeyUnavailable
    case invalidCloudRecord
    case unsupportedSnapshot

    var errorDescription: String? {
        switch self {
        case .accountUnavailable:
            "请先在系统设置中登录个人 iCloud 账户。"
        case .restricted:
            "当前设备不允许使用 iCloud。"
        case .cloudKeyUnavailable:
            "加密密钥尚未从 iCloud 钥匙串同步，请稍后重试，并确认已开启 iCloud 钥匙串。"
        case .invalidCloudRecord:
            "iCloud 中的加密数据不完整，未覆盖本机数据。"
        case .unsupportedSnapshot:
            "iCloud 数据来自更高版本的星律，请先更新 App。"
        }
    }
}

enum ICloudSyncOutcome: Sendable {
    case uploaded(Date)
    case downloaded(PortableProfile, Date)
    case noChange(Date?)
}

actor ICloudSyncService {
    static let shared = ICloudSyncService()

    static var isSupportedInCurrentEnvironment: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        true
        #endif
    }

    private static let containerIdentifier = "iCloud.org.example.aster"
    private static let recordType = "EncryptedHealthSnapshot"
    private static let recordName = "current-state-v1"

    private let configuredContainerIdentifier: String
    private lazy var container = CKContainer(
        identifier: configuredContainerIdentifier
    )
    private var database: CKDatabase {
        container.privateCloudDatabase
    }

    init(containerIdentifier: String = containerIdentifier) {
        configuredContainerIdentifier = containerIdentifier
    }

    func synchronize(
        state: AsterState,
        localModifiedAt: Date,
        deviceID: String
    ) async throws -> ICloudSyncOutcome {
        try await requireAvailableAccount()
        let remote = try await fetchRemoteRecord()
        let decision = CloudSyncPolicy.decide(
            localModifiedAt: localModifiedAt,
            remoteUpdatedAt: remote?.updatedAt
        )

        switch decision {
        case .uploadLocal:
            let uploadDate = CloudSyncPolicy.normalizedUploadDate(
                localModifiedAt: localModifiedAt
            )
            let key = try SecureLocalData.cloudStateEncryptionKeyCreatingIfNeeded()
            // 只有 PortableProfile 出得了本机——HealthKit 派生的一切
            // 都不在这个类型里，见 AsterCloudSnapshot 的说明。
            let snapshot = AsterCloudSnapshot(
                updatedAt: uploadDate,
                deviceID: deviceID,
                profile: PortableProfile(from: state.sanitizedForProduction())
            )
            let encrypted = try EncryptedCloudSnapshotCodec.seal(snapshot, key: key)
            try await save(
                encryptedPayload: encrypted,
                updatedAt: uploadDate,
                deviceID: deviceID,
                existingRecord: remote?.record
            )
            return .uploaded(uploadDate)

        case .downloadRemote:
            guard let remote else {
                throw ICloudSyncServiceError.invalidCloudRecord
            }
            guard let key = try SecureLocalData.existingCloudStateEncryptionKey() else {
                // Never generate a replacement key when encrypted cloud data
                // already exists: that would make the old snapshot unreadable.
                throw ICloudSyncServiceError.cloudKeyUnavailable
            }
            let snapshot = try EncryptedCloudSnapshotCodec.open(
                remote.encryptedPayload,
                key: key
            )
            guard snapshot.schemaVersion <= AsterCloudSnapshot.currentSchemaVersion else {
                throw ICloudSyncServiceError.unsupportedSnapshot
            }
            // 云端只回搬运档，由调用方并进本机状态——它永远不会整体替换
            // 本机数据，所以这里不需要再把本机记录捞回来。
            return .downloaded(snapshot.profile, snapshot.updatedAt)

        case .noChange:
            return .noChange(remote?.updatedAt)
        }
    }

    func deleteCloudCopy() async throws {
        try await requireAvailableAccount()
        do {
            _ = try await database.deleteRecord(withID: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            // Already absent is the desired state.
        }
        try SecureLocalData.deleteCloudStateEncryptionKey()
    }

    private var recordID: CKRecord.ID {
        CKRecord.ID(recordName: Self.recordName)
    }

    private func requireAvailableAccount() async throws {
        switch try await container.accountStatus() {
        case .available:
            return
        case .restricted:
            throw ICloudSyncServiceError.restricted
        case .couldNotDetermine, .noAccount, .temporarilyUnavailable:
            throw ICloudSyncServiceError.accountUnavailable
        @unknown default:
            throw ICloudSyncServiceError.accountUnavailable
        }
    }

    private struct RemoteRecord {
        let record: CKRecord
        let encryptedPayload: Data
        let updatedAt: Date
    }

    private func fetchRemoteRecord() async throws -> RemoteRecord? {
        let record: CKRecord
        do {
            record = try await database.record(for: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
        guard
            let asset = record["encryptedPayload"] as? CKAsset,
            let fileURL = asset.fileURL,
            let updatedAt = record["updatedAt"] as? Date,
            let data = try? Data(contentsOf: fileURL)
        else {
            throw ICloudSyncServiceError.invalidCloudRecord
        }
        return RemoteRecord(
            record: record,
            encryptedPayload: data,
            updatedAt: updatedAt
        )
    }

    private func save(
        encryptedPayload: Data,
        updatedAt: Date,
        deviceID: String,
        existingRecord: CKRecord?
    ) async throws {
        let temporaryURL = FileManager.default.temporaryDirectory
            .appending(path: "pulse-cloud-\(UUID().uuidString).bin")
        try encryptedPayload.write(to: temporaryURL, options: [.atomic, .completeFileProtection])
        defer { try? FileManager.default.removeItem(at: temporaryURL) }

        let record = existingRecord ?? CKRecord(
            recordType: Self.recordType,
            recordID: recordID
        )
        record["encryptedPayload"] = CKAsset(fileURL: temporaryURL)
        record["updatedAt"] = updatedAt as CKRecordValue
        record["schemaVersion"] = AsterCloudSnapshot.currentSchemaVersion as CKRecordValue
        record["deviceID"] = deviceID as CKRecordValue
        _ = try await database.save(record)
    }
}
