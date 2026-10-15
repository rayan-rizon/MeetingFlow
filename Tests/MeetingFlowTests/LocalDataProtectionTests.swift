import CryptoKit
import Foundation
import Testing
@testable import MeetingFlow

/// These tests pass their own key rather than the device key: reading or
/// creating that one goes through the Keychain, which blocks on an access
/// prompt in a headless CI runner and hung the whole suite.
@Suite("Local data protection")
struct LocalDataProtectionTests {
    private let key = SymmetricKey(size: .bits256)

    @Test("Sensitive content is encrypted and round-trips")
    func encryptedRoundTrip() throws {
        let marker = Data("private transcript and resume marker".utf8)
        let sealed = try LocalDataProtection.seal(marker, context: "test:account-a:record-1", key: key)

        #expect(sealed.range(of: marker) == nil)
        let opened = try LocalDataProtection.open(sealed, context: "test:account-a:record-1", key: key)
        #expect(opened.data == marker)
        #expect(!opened.wasPlaintext)
    }

    @Test("Ciphertext cannot be moved to another account context")
    func contextBinding() throws {
        let sealed = try LocalDataProtection.seal(
            Data("sensitive".utf8),
            context: "test:account-a:record-1",
            key: key
        )

        #expect(throws: (any Error).self) {
            _ = try LocalDataProtection.open(sealed, context: "test:account-b:record-1", key: key)
        }
    }

    @Test("Ciphertext cannot be opened with another device's key")
    func keyBinding() throws {
        let sealed = try LocalDataProtection.seal(Data("sensitive".utf8), context: "test:device", key: key)

        #expect(throws: (any Error).self) {
            _ = try LocalDataProtection.open(sealed, context: "test:device", key: SymmetricKey(size: .bits256))
        }
    }

    @Test("Tampered ciphertext is rejected")
    func tamperRejection() throws {
        var sealed = try LocalDataProtection.seal(Data("sensitive".utf8), context: "test:tamper", key: key)
        sealed[sealed.index(before: sealed.endIndex)] ^= 0x01

        #expect(throws: (any Error).self) {
            _ = try LocalDataProtection.open(sealed, context: "test:tamper", key: key)
        }
    }

    @Test("Plaintext is identified for one-time migration")
    func legacyPlaintext() throws {
        let legacy = Data("{\"legacy\":true}".utf8)
        let opened = try LocalDataProtection.open(legacy, context: "test:legacy", key: key)

        #expect(opened.data == legacy)
        #expect(opened.wasPlaintext)
    }
}
