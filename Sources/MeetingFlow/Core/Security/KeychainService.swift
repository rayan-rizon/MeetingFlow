import Foundation
import Security

// MARK: - KeychainService

/// A type-safe wrapper around macOS Keychain Services.
/// All sensitive credentials (API keys, tokens) are stored here — never in UserDefaults,
/// plists, environment variables, or bundled resource files.
public enum KeychainService {

    // MARK: - Off-main persistence

    /// Serial queue for writes issued from the main actor.
    ///
    /// `SecItemAdd` / `SecItemDelete` are synchronous Mach IPC to `securityd`.
    /// Called straight from a `didSet` on `@MainActor`, as the auth tokens were,
    /// each one blocks the UI for however long `securityd` takes to answer —
    /// usually sub-millisecond, but unbounded when it is busy or the keychain is
    /// locked. Serial, so a store and the delete that supersedes it cannot land
    /// out of order and resurrect a signed-out token.
    private static let writeQueue = DispatchQueue(
        label: "com.meetingflow.keychain.write",
        qos: .utility
    )

    /// Store a secret without blocking the caller.
    ///
    /// Fire-and-forget by design: the caller is a property observer with nowhere
    /// to surface a failure, and the failure is already logged by `storeData`.
    public static func storeAsync(key: String, value: String) {
        writeQueue.async {
            try? store(key: key, value: value)
        }
    }

    /// Delete a secret, draining any queued stores for it first.
    ///
    /// Deliberately synchronous where `storeAsync` is not. Deleting is the
    /// sign-out path, and it has to be *durable*: queued asynchronously, a
    /// delete is lost if the process exits before the queue drains, and the app
    /// restores the supposedly signed-out session on next launch. Going through
    /// `writeQueue.sync` also orders it after any store still in flight, so a
    /// late-landing refresh cannot resurrect the token it just removed.
    ///
    /// The cost is a main-thread block, but only on sign-out — once, at a moment
    /// the UI is already changing — not on every token refresh.
    public static func deleteSyncing(key: String) {
        writeQueue.sync {
            delete(key: key)
        }
    }


    // MARK: - Keys

    public enum Keys {
        // Auth tokens (stored by SupabaseService)
        public static let supabaseAccessToken  = "supabase_access_token"
        public static let supabaseRefreshToken = "supabase_refresh_token"


        public static let googleSTTCreds = "google_stt_credentials"
        public static let proxyPassword  = "proxy_password"
        public static let dbEncryptionKey = "db_encryption_key"
    }

    // MARK: - Store

    /// Store a string secret in the Keychain.
    /// - Parameters:
    ///   - value: The secret string to store.
    ///   - key: The account key identifying this secret.
    /// - Throws: `AppError.keychainAccessFailed` if the operation fails.
    public static func store(key: String, value: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw AppError.keychainAccessFailed(status: errSecParam)
        }
        try storeData(key: key, data: data)
    }

    /// Store raw Data in the Keychain.
    public static func storeData(key: String, data: Data) throws {
        // Delete existing item first (update pattern)
        delete(key: key)

        let query: [CFString: Any] = [
            kSecClass:            kSecClassGenericPassword,
            kSecAttrService:      AppConfig.keychainService,
            kSecAttrAccount:      key,
            kSecValueData:        data,
            // Device-bound: not in iCloud backup, not migratable
            kSecAttrAccessible:   kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            AppLogger.security.error("Keychain store failed for key=\(key, privacy: .public) status=\(status, privacy: .public)")
            throw AppError.keychainAccessFailed(status: status)
        }

        AppLogger.security.info("Keychain: stored key=\(key, privacy: .public)")
    }

    // MARK: - Retrieve

    /// Retrieve a stored secret as a String.
    /// - Parameter key: The account key.
    /// - Returns: The stored secret.
    /// - Throws: `AppError.keychainAccessFailed` if not found or access denied.
    public static func retrieve(key: String) throws -> String {
        let data = try retrieveData(key: key)
        guard let value = String(data: data, encoding: .utf8) else {
            throw AppError.keychainAccessFailed(status: errSecDecode)
        }
        return value
    }

    /// Retrieve raw Data from the Keychain.
    public static func retrieveData(key: String) throws -> Data {
        let query: [CFString: Any] = [
            kSecClass:            kSecClassGenericPassword,
            kSecAttrService:      AppConfig.keychainService,
            kSecAttrAccount:      key,
            kSecReturnData:       true,
            kSecMatchLimit:       kSecMatchLimitOne,
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess, let data = result as? Data else {
            if status == errSecItemNotFound {
                throw AppError.keychainAccessFailed(status: errSecItemNotFound)
            }
            AppLogger.security.error("Keychain retrieve failed key=\(key, privacy: .public) status=\(status, privacy: .public)")
            throw AppError.keychainAccessFailed(status: status)
        }

        return data
    }

    // MARK: - Check Existence

    /// Returns `true` if a secret with the given key exists in the Keychain.
    public static func exists(key: String) -> Bool {
        (try? retrieveData(key: key)) != nil
    }

    // MARK: - Delete

    /// Delete a specific secret from the Keychain.
    @discardableResult
    public static func delete(key: String) -> Bool {
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: AppConfig.keychainService,
            kSecAttrAccount: key,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    // MARK: - Wipe All

    /// Delete ALL Meeting Flow secrets from the Keychain.
    /// Called during "Wipe All Data" or factory reset.
    public static func deleteAll() {
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: AppConfig.keychainService,
        ]
        let status = SecItemDelete(query as CFDictionary)
        AppLogger.security.info("Keychain wipe: status=\(status, privacy: .public)")
    }

    // MARK: - Generate & Store DB Encryption Key

    /// Generate a cryptographically random 256-bit key if not yet stored,
    /// and persist it in the Keychain. Returns the key for use with SQLite encryption.
    public static func obtainOrCreateDatabaseKey() throws -> Data {
        let keyName = Keys.dbEncryptionKey
        if let existing = try? retrieveData(key: keyName), existing.count == 32 {
            return existing
        }

        // Generate 256-bit random key
        var keyBytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, 32, &keyBytes)
        guard status == errSecSuccess else {
            throw AppError.keychainAccessFailed(status: status)
        }

        let keyData = Data(keyBytes)
        try storeData(key: keyName, data: keyData)
        AppLogger.security.info("Keychain: generated new DB encryption key")
        return keyData
    }
}
