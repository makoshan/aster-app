import Foundation
import Security

enum SecureLocalDataError: LocalizedError {
    case keychain(OSStatus)
    case invalidValue

    var errorDescription: String? {
        switch self {
        case .keychain:
            "暂时读不到本机加密存储，请关闭并重新打开 App 再试；如果反复出现，可在「我的」页重新登录或联系我们。"
        case .invalidValue:
            "本机加密存储中的数据已损坏，请在「我的」页重新连接数据源。"
        }
    }

    /// 供诊断日志使用；用户可见文案不再携带 OSStatus 数字。
    var debugStatus: OSStatus? {
        if case let .keychain(status) = self {
            return status
        }
        return nil
    }
}

/// The iOS 26 simulator used for local QA can report `errSecMissingEntitlement`
/// / `errSecNotAvailable` for the system Keychain. Keep a tiny, simulator-only
/// escape hatch so a QA build can exercise the rest of the flow. This is
/// deliberately compiled out of every Release and real-device build: the
/// fallback is UserDefaults, not a production secret store.
enum SimulatorKeychainFallback {
    private static let prefix = "aster.debug.simulator-keychain."

    static func handles(_ status: OSStatus) -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        return status == errSecMissingEntitlement || status == errSecNotAvailable
        #else
        return false
        #endif
    }

    static func readData(service: String, account: String) -> Data? {
        #if DEBUG && targetEnvironment(simulator)
        return UserDefaults.standard.data(forKey: key(service: service, account: account))
        #else
        return nil
        #endif
    }

    static func saveData(_ data: Data, service: String, account: String) {
        #if DEBUG && targetEnvironment(simulator)
        UserDefaults.standard.set(
            data,
            forKey: key(service: service, account: account)
        )
        #endif
    }

    static func deleteData(service: String, account: String) {
        #if DEBUG && targetEnvironment(simulator)
        UserDefaults.standard.removeObject(
            forKey: key(service: service, account: account)
        )
        #endif
    }

    private static func key(service: String, account: String) -> String {
        prefix + service + "." + account
    }
}

struct DeviceOnlyKeychainStore {
    let service: String

    func readData(account: String) throws -> Data? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(
            [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: account,
                kSecAttrSynchronizable: false,
                kSecReturnData: true,
                kSecMatchLimit: kSecMatchLimitOne,
            ] as CFDictionary,
            &result
        )
        if status == errSecItemNotFound {
            return SimulatorKeychainFallback.readData(
                service: service,
                account: account
            )
        }
        if SimulatorKeychainFallback.handles(status) {
            return SimulatorKeychainFallback.readData(
                service: service,
                account: account
            )
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw SecureLocalDataError.keychain(status)
        }
        return data
    }

    func saveData(_ data: Data, account: String) throws {
        let query = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: false,
        ] as CFDictionary
        let updateStatus = SecItemUpdate(
            query,
            [kSecValueData: data] as CFDictionary
        )
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            if SimulatorKeychainFallback.handles(updateStatus) {
                SimulatorKeychainFallback.saveData(
                    data,
                    service: service,
                    account: account
                )
                return
            }
            throw SecureLocalDataError.keychain(updateStatus)
        }
        let status = SecItemAdd(
            [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: account,
                kSecAttrSynchronizable: false,
                kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                kSecValueData: data,
            ] as CFDictionary,
            nil
        )
        guard status == errSecSuccess else {
            if SimulatorKeychainFallback.handles(status) {
                SimulatorKeychainFallback.saveData(
                    data,
                    service: service,
                    account: account
                )
                return
            }
            throw SecureLocalDataError.keychain(status)
        }
    }

    func readString(account: String) throws -> String? {
        guard let data = try readData(account: account) else {
            return nil
        }
        guard let value = String(data: data, encoding: .utf8) else {
            throw SecureLocalDataError.invalidValue
        }
        return value
    }

    func saveString(_ value: String, account: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw SecureLocalDataError.invalidValue
        }
        try saveData(data, account: account)
    }

    func delete(account: String) throws {
        let status = SecItemDelete(
            [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: account,
                kSecAttrSynchronizable: false,
            ] as CFDictionary
        )
        if status == errSecSuccess || status == errSecItemNotFound {
            SimulatorKeychainFallback.deleteData(
                service: service,
                account: account
            )
            return
        }
        if SimulatorKeychainFallback.handles(status) {
            SimulatorKeychainFallback.deleteData(
                service: service,
                account: account
            )
            return
        }
        throw SecureLocalDataError.keychain(status)
    }
}

struct SynchronizableKeychainStore {
    let service: String

    func readData(account: String) throws -> Data? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(
            [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: account,
                kSecAttrSynchronizable: kSecAttrSynchronizableAny,
                kSecReturnData: true,
                kSecMatchLimit: kSecMatchLimitOne,
            ] as CFDictionary,
            &result
        )
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw SecureLocalDataError.keychain(status)
        }
        return data
    }

    func saveData(_ data: Data, account: String) throws {
        let query = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: true,
        ] as CFDictionary
        let updateStatus = SecItemUpdate(
            query,
            [kSecValueData: data] as CFDictionary
        )
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw SecureLocalDataError.keychain(updateStatus)
        }
        let status = SecItemAdd(
            [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: account,
                kSecAttrSynchronizable: true,
                kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
                kSecValueData: data,
            ] as CFDictionary,
            nil
        )
        if status == errSecDuplicateItem {
            guard let existing = try readData(account: account), existing == data else {
                throw SecureLocalDataError.keychain(status)
            }
            return
        }
        guard status == errSecSuccess else {
            throw SecureLocalDataError.keychain(status)
        }
    }

    func delete(account: String) throws {
        let status = SecItemDelete(
            [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: account,
                kSecAttrSynchronizable: kSecAttrSynchronizableAny,
            ] as CFDictionary
        )
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecureLocalDataError.keychain(status)
        }
    }
}

/// 钥匙串条目在 App 被删除后仍留在设备上——iOS 从不替我们清。没有这一步，
/// 重装的人会在从没重新授权的情况下直接看到一屏「真实数据」，正好是引导页
/// 承诺不会发生的事（走查 P0-1：全新安装未授权即显示 24 项 Fitbit 数据）。
///
/// UserDefaults 跟着容器一起被删，所以它的缺席就是「这是一次全新安装」的信号。
enum FreshInstallKeychainCleanup {
    private static let installMarkerKey = "install-marker-v1"

    /// 只清本机作用域的两个 service。iCloud 加密密钥是刻意跨设备同步的，
    /// 删掉会让云端那份加密副本再也解不开——那是数据丢失，不是隐私修复。
    private static let deviceOnlyServices = [
        "org.example.aster.private-data",
        "org.example.aster.google-health",
    ]

    /// 必须在 `AppStore` 构造之前调用：Store 一初始化就会去读这些条目。
    static func purgeIfFreshInstall(defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: installMarkerKey) == nil else {
            return
        }
        for service in deviceOnlyServices {
            SecItemDelete(
                [
                    kSecClass: kSecClassGenericPassword,
                    kSecAttrService: service,
                ] as CFDictionary
            )
        }
        defaults.removeObject(forKey: "pulse.hasSeenFirstRunIntro")
        defaults.set(true, forKey: installMarkerKey)
    }
}

enum SecureLocalData {
    static let keychain = DeviceOnlyKeychainStore(
        service: "org.example.aster.private-data"
    )
    static let stateKeyAccount = "state-encryption-key-v1"
    static let wrappedStateKeyAccount = "state-encryption-key-se-wrapped-v1"
    static let aiKeyAccount = "ai-provider-api-key"
    static let cloudKeychain = SynchronizableKeychainStore(
        service: "org.example.aster.icloud-encryption"
    )
    static let cloudStateKeyAccount = "cloud-state-encryption-key-v1"
    private static let emergencyMemoryKey = randomKey()

    /// The data cipher stays AES-256-GCM. On hardware that has a Secure
    /// Enclave, the 32-byte data key is additionally wrapped by an enclave
    /// P-256 key so no plaintext copy of it rests in the Keychain. Devices
    /// without an enclave (and any wrap failure) keep the raw-key path.
    static func stateEncryptionKey() -> Data {
        do {
            if let wrapped = try keychain.readData(
                account: wrappedStateKeyAccount
            ),
                let enclaveKey = secureEnclaveKey(createIfNeeded: false),
                let key = unwrap(wrapped, with: enclaveKey),
                key.count == 32
            {
                return key
            }
            if let existing = try keychain.readData(account: stateKeyAccount),
               existing.count == 32 {
                // Migrate opportunistically; the raw key is only removed
                // after a verified wrap-unwrap round trip (see below).
                migrateUnderSecureEnclave(existing)
                return existing
            }
            let key = randomKey()
            if !wrapAndStoreVerified(key) {
                try keychain.saveData(key, account: stateKeyAccount)
            }
            return key
        } catch {
            // Never fall back to plaintext. This in-memory key intentionally
            // sacrifices persistence if the device Keychain is unavailable.
            return emergencyMemoryKey
        }
    }

    static func deleteAllSecrets() throws {
        var deletionError: Error?
        for account in [stateKeyAccount, wrappedStateKeyAccount, aiKeyAccount] {
            do {
                try keychain.delete(account: account)
            } catch {
                deletionError = deletionError ?? error
            }
        }
        deleteSecureEnclaveKey()
        if let deletionError {
            throw deletionError
        }
    }

    static func deleteAIKey() throws {
        try keychain.delete(account: aiKeyAccount)
    }

    static func existingCloudStateEncryptionKey() throws -> Data? {
        let key = try cloudKeychain.readData(account: cloudStateKeyAccount)
        guard let key else { return nil }
        guard key.count == 32 else {
            throw SecureLocalDataError.invalidValue
        }
        return key
    }

    static func cloudStateEncryptionKeyCreatingIfNeeded() throws -> Data {
        if let existing = try existingCloudStateEncryptionKey() {
            return existing
        }
        let key = randomKey()
        try cloudKeychain.saveData(key, account: cloudStateKeyAccount)
        return key
    }

    static func deleteCloudStateEncryptionKey() throws {
        try cloudKeychain.delete(account: cloudStateKeyAccount)
    }

    private static func randomKey() -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "Secure random generator unavailable")
        return Data(bytes)
    }

    // MARK: - Secure Enclave key wrapping

    private static let secureEnclaveKeyTag = Data(
        "org.example.aster.se-keywrap-v1".utf8
    )
    private static let wrapAlgorithm =
        SecKeyAlgorithm.eciesEncryptionCofactorVariableIVX963SHA256AESGCM

    /// Wrap, persist, then prove the enclave can give the key back before
    /// reporting success. A wrapped blob that cannot be unwrapped would make
    /// every encrypted record on this device unreadable.
    private static func wrapAndStoreVerified(_ key: Data) -> Bool {
        guard
            let enclaveKey = secureEnclaveKey(createIfNeeded: true),
            let wrapped = wrap(key, with: enclaveKey)
        else {
            return false
        }
        do {
            try keychain.saveData(wrapped, account: wrappedStateKeyAccount)
        } catch {
            return false
        }
        guard
            let readBack = try? keychain.readData(
                account: wrappedStateKeyAccount
            ),
            let roundTrip = unwrap(readBack, with: enclaveKey),
            roundTrip == key
        else {
            try? keychain.delete(account: wrappedStateKeyAccount)
            return false
        }
        return true
    }

    private static func migrateUnderSecureEnclave(_ rawKey: Data) {
        guard wrapAndStoreVerified(rawKey) else {
            return
        }
        try? keychain.delete(account: stateKeyAccount)
    }

    private static func secureEnclaveKey(createIfNeeded: Bool) -> SecKey? {
        var result: CFTypeRef?
        let lookup: [CFString: Any] = [
            kSecClass: kSecClassKey,
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrApplicationTag: secureEnclaveKeyTag,
            kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
            kSecReturnRef: true,
        ]
        if SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
           let existing = result {
            return (existing as! SecKey)
        }
        guard createIfNeeded else {
            return nil
        }
        guard
            let accessControl = SecAccessControlCreateWithFlags(
                nil,
                kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                .privateKeyUsage,
                nil
            )
        else {
            return nil
        }
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits: 256,
            kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs: [
                kSecAttrIsPermanent: true,
                kSecAttrApplicationTag: secureEnclaveKeyTag,
                kSecAttrAccessControl: accessControl,
            ] as [CFString: Any],
        ]
        return SecKeyCreateRandomKey(attributes as CFDictionary, nil)
    }

    private static func deleteSecureEnclaveKey() {
        _ = SecItemDelete(
            [
                kSecClass: kSecClassKey,
                kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
                kSecAttrApplicationTag: secureEnclaveKeyTag,
                kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
            ] as CFDictionary
        )
    }

    private static func wrap(_ key: Data, with enclaveKey: SecKey) -> Data? {
        guard
            let publicKey = SecKeyCopyPublicKey(enclaveKey),
            SecKeyIsAlgorithmSupported(publicKey, .encrypt, wrapAlgorithm)
        else {
            return nil
        }
        return SecKeyCreateEncryptedData(
            publicKey,
            wrapAlgorithm,
            key as CFData,
            nil
        ) as Data?
    }

    private static func unwrap(_ wrapped: Data, with enclaveKey: SecKey) -> Data? {
        guard SecKeyIsAlgorithmSupported(enclaveKey, .decrypt, wrapAlgorithm)
        else {
            return nil
        }
        return SecKeyCreateDecryptedData(
            enclaveKey,
            wrapAlgorithm,
            wrapped as CFData,
            nil
        ) as Data?
    }
}
