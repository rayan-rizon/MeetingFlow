import Foundation
import Testing
@testable import MeetingFlow

@Suite("Local data protection")
struct LocalDataProtectionTests {
    @Test("Sensitive content is encrypted and round-trips")
    func encryptedRoundTrip() throws {
        let marker = Data("private transcript and resume marker".utf8)
        let sealed = try LocalDataProtection.seal(marker, context: "test:account-a:record-1")

        #expect(sealed.range(of: marker) == nil)
        let opened = try LocalDataProtection.open(sealed, context: "test:account-a:record-1")
        #expect(opened.data == marker)
        #expect(!opened.wasPlaintext)
    }

    @Test("Ciphertext cannot be moved to another account context")
    func contextBinding() throws {
        let sealed = try LocalDataProtection.seal(
            Data("sensitive".utf8),
            context: "test:account-a:record-1"
        )

        #expect(throws: (any Error).self) {
            _ = try LocalDataProtection.open(sealed, context: "test:account-b:record-1")
        }
    }

    @Test("Tampered ciphertext is rejected")
    func tamperRejection() throws {
        var sealed = try LocalDataProtection.seal(Data("sensitive".utf8), context: "test:tamper")
        sealed[sealed.index(before: sealed.endIndex)] ^= 0x01

        #expect(throws: (any Error).self) {
            _ = try LocalDataProtection.open(sealed, context: "test:tamper")
        }
    }

    @Test("Plaintext is identified for one-time migration")
    func legacyPlaintext() throws {
        let legacy = Data("{\"legacy\":true}".utf8)
        let opened = try LocalDataProtection.open(legacy, context: "test:legacy")

        #expect(opened.data == legacy)
        #expect(opened.wasPlaintext)
    }
}
