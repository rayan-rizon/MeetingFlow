import CryptoKit
import Foundation
import Testing
@testable import MeetingFlow

@Suite("Response cache persistence security")
struct ResponseCachePersistenceSecurityTests {
    @Test("disk lookup key is deterministic and does not disclose the question")
    func opaqueLookupKey() {
        let keyData = Data(repeating: 0x2a, count: 32)
        let raw = "what is your biggest weakness?_mf_scope_interview_mf_scope_default_mf_scope_profile"
        let first = ResponseCache.persistedLookupKey(raw, keyData: keyData)
        let second = ResponseCache.persistedLookupKey(raw, keyData: keyData)

        #expect(first == second)
        #expect(first.hasPrefix("hmac256:"))
        #expect(!first.contains("weakness"))
        #expect(first.count == "hmac256:".count + 64)
    }
}
