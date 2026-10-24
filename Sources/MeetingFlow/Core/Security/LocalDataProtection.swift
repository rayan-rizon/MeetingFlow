import CryptoKit
import Foundation
import Security

/// Authenticated encryption for account-scoped files that contain meeting or
/// profile content. The key is device-bound in Keychain; the context binds a
/// ciphertext to its account and record so copying it elsewhere cannot make it
/// decrypt as a different user's data.
enum LocalDataProtection {
    private static let magic = Data("MFENC1".utf8)
    static let keyName = "local_data_encryption_key_v1"
    private static let keyLock = NSLock()

    struct Opened {
        let data: Data
        let wasPlaintext: Bool
    }

    /// `key` is for tests only: the app always uses the device key, and the
    /// Keychain can block on an access prompt in a headless test runner.
    static func seal(_ plaintext: Data, context: String, key: SymmetricKey? = nil) throws -> Data {
        let key = try key ?? encryptionKey()
        let box = try AES.GCM.seal(
            plaintext,
            using: key,
            authenticating: Data(context.utf8)
        )
        guard let combined = box.combined else {
            throw CocoaError(.fileWriteUnknown)
        }
        return magic + combined
    }

    static func open(_ payload: Data, context: String, key: SymmetricKey? = nil) throws -> Opened {
        guard payload.starts(with: magic) else {
            return Opened(data: payload, wasPlaintext: true)
        }

        let combined = payload.dropFirst(magic.count)
        let box = try AES.GCM.SealedBox(combined: combined)
        let plaintext = try AES.GCM.open(
            box,
            using: key ?? encryptionKey(),
            authenticating: Data(context.utf8)
        )
        return Opened(data: plaintext, wasPlaintext: false)
    }

    static func write(_ plaintext: Data, to url: URL, context: String) throws {
        let protected = try seal(plaintext, context: context)
        try protected.write(to: url, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: url.path
        )
    }

    /// The key once it has been read. Guarded by `keyLock`.
    ///
    /// Every seal and open used to ask the Keychain again. `SecItemCopyMatching`
    /// is a synchronous round trip to `securityd` that can take seconds when the
    /// keychain is locked or busy, and profile and history loading do it on the
    /// main thread during launch — once per file. Reported as "App Hanging" in
    /// `SecItemCopyMatching` from `applicationDidFinishLaunching`. The key does
    /// not change while the app runs, so one read serves them all.
    nonisolated(unsafe) private static var cachedKey: SymmetricKey?

    /// Reads the key on a background thread so launch finds it already cached
    /// instead of waiting on the Keychain from the main thread.
    static func prewarmKey() {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? encryptionKey()
        }
    }

    /// Forget the cached key. Called whenever the Keychain item is deleted: a
    /// stale cached key would keep encrypting new files with a key that no
    /// longer exists anywhere, and the next launch would mint a different one
    /// and orphan them all.
    static func invalidateCachedKey() {
        keyLock.lock()
        cachedKey = nil
        keyLock.unlock()
    }

    private static func encryptionKey() throws -> SymmetricKey {
        keyLock.lock()
        defer { keyLock.unlock() }

        if let cachedKey { return cachedKey }
        let key = try loadOrCreateKey()
        cachedKey = key
        return key
    }

    private static func loadOrCreateKey() throws -> SymmetricKey {
        do {
            let existing = try KeychainService.retrieveData(key: keyName)
            guard existing.count == 32 else {
                throw AppError.keychainAccessFailed(status: errSecDecode)
            }
            return SymmetricKey(data: existing)
        } catch AppError.keychainAccessFailed(let status) where status == errSecItemNotFound {
            // First use: create the key below. Access failures and malformed
            // existing entries must never rotate the key and orphan ciphertext.
        } catch {
            throw error
        }

        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw AppError.keychainAccessFailed(status: status)
        }
        let data = Data(bytes)
        try KeychainService.storeData(key: keyName, data: data)
        return SymmetricKey(data: data)
    }
}
