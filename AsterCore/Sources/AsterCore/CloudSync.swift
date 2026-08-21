import CryptoKit
import Foundation

public enum CloudSyncError: Error, Equatable, Sendable {
    case invalidEncryptionKey
    case invalidEncryptedPayload
    case decryptionFailed
}

/// 上云的信封。
///
/// v2 起装的是 `PortableProfile` 而不是整个 `AsterState`：Apple Developer
/// Program License Agreement 禁止把 HealthKit 数据存进 iCloud，而完整状态里
/// 混着大量 HealthKit 派生指标。让类型系统守住这条边界，比在上传前逐个
/// 排除字段可靠——后者漏一个就是合规事故，而且加字段的人根本不会想到
/// 要去改上传路径。
///
/// v1 从未真正启用过（`ReleaseFeaturePolicy.iCloudSyncEnabled` 一直是 false），
/// 所以云端不存在需要迁移的旧记录。
public struct AsterCloudSnapshot: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 2

    public let schemaVersion: Int
    public let updatedAt: Date
    public let deviceID: String
    public let profile: PortableProfile

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        updatedAt: Date,
        deviceID: String,
        profile: PortableProfile
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.deviceID = deviceID
        self.profile = profile
    }
}

public enum EncryptedCloudSnapshotCodec {
    private static let header = Data("PDCLOUD1".utf8)

    public static func seal(
        _ snapshot: AsterCloudSnapshot,
        key: Data
    ) throws -> Data {
        guard key.count == 32 else {
            throw CloudSyncError.invalidEncryptionKey
        }
        let plaintext = try JSONEncoder().encode(snapshot)
        let box = try AES.GCM.seal(
            plaintext,
            using: SymmetricKey(data: key),
            authenticating: header
        )
        guard let combined = box.combined else {
            throw CloudSyncError.invalidEncryptedPayload
        }
        return header + combined
    }

    public static func open(
        _ payload: Data,
        key: Data
    ) throws -> AsterCloudSnapshot {
        guard key.count == 32 else {
            throw CloudSyncError.invalidEncryptionKey
        }
        guard payload.starts(with: header) else {
            throw CloudSyncError.invalidEncryptedPayload
        }
        let combined = payload.dropFirst(header.count)
        guard !combined.isEmpty else {
            throw CloudSyncError.invalidEncryptedPayload
        }
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            let plaintext = try AES.GCM.open(
                box,
                using: SymmetricKey(data: key),
                authenticating: header
            )
            return try JSONDecoder().decode(
                AsterCloudSnapshot.self,
                from: plaintext
            )
        } catch {
            throw CloudSyncError.decryptionFailed
        }
    }
}

public enum CloudSyncDecision: Equatable, Sendable {
    case uploadLocal
    case downloadRemote
    case noChange
}

public enum CloudSyncPolicy {
    public static func decide(
        localModifiedAt: Date,
        remoteUpdatedAt: Date?
    ) -> CloudSyncDecision {
        guard let remoteUpdatedAt else {
            return .uploadLocal
        }
        if localModifiedAt > remoteUpdatedAt {
            return .uploadLocal
        }
        if localModifiedAt < remoteUpdatedAt {
            return .downloadRemote
        }
        return .noChange
    }

    public static func mayUpload(isMockAccount: Bool) -> Bool {
        !isMockAccount
    }

    public static func normalizedUploadDate(
        localModifiedAt: Date,
        now: Date = Date()
    ) -> Date {
        localModifiedAt == .distantPast ? now : localModifiedAt
    }
}
