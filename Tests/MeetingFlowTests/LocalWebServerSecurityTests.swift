import XCTest
import CryptoKit
@testable import MeetingFlow

final class LocalWebServerSecurityTests: XCTestCase {
    func testConnectionAdmissionBudgetsPendingAndActiveSockets() {
        XCTAssertTrue(LocalWebServer.canAcceptPendingConnection(0))
        XCTAssertFalse(LocalWebServer.canAcceptPendingConnection(LocalWebServer.maxPendingConnections))
        XCTAssertTrue(LocalWebServer.canAcceptWebSocketConnection(0))
        XCTAssertFalse(LocalWebServer.canAcceptWebSocketConnection(LocalWebServer.maxWebSocketConnections))
        XCTAssertFalse(LocalWebServer.canAcceptWebSocketConnection(
            LocalWebServer.maxWebSocketConnections - 1,
            reservedCount: 1
        ))
        XCTAssertEqual(LocalWebServer.handshakeTimeoutNanoseconds, 5_000_000_000)
    }

    func testConnectionURLKeepsPairingKeyInFragmentNotQuery() throws {
        let url = try XCTUnwrap(LocalWebServer.buildScopedURL(
            host: "192.168.1.20",
            port: 49152,
            pairingKey: "abc123_-"
        ))

        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertNil(components.query)
        XCTAssertEqual(components.fragment, "key=abc123_-")
        XCTAssertEqual(url.absoluteString, "http://192.168.1.20:49152/#key=abc123_-")
    }

    func testOnlyDocumentedCompanionRoutesAreAccepted() {
        XCTAssertTrue(LocalWebServer.isCompanionPageRequest("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n"))
        XCTAssertFalse(LocalWebServer.isCompanionPageRequest("GET /favicon.ico HTTP/1.1\r\n\r\n"))
        XCTAssertFalse(LocalWebServer.isCompanionPageRequest("GET /internal HTTP/1.1\r\n\r\n"))
        XCTAssertTrue(LocalWebServer.isCompanionWebSocketRequest("GET /ws HTTP/1.1\r\nUpgrade: websocket\r\n\r\n"))
        XCTAssertFalse(LocalWebServer.isCompanionWebSocketRequest("GET / HTTP/1.1\r\nUpgrade: websocket\r\n\r\n"))
        XCTAssertFalse(LocalWebServer.isCompanionWebSocketRequest("GET /other HTTP/1.1\r\nUpgrade: websocket\r\n\r\n"))
    }

    func testOnlyNumericOrLocalHostsAreServed() {
        func request(host: String?, origin: String? = nil) -> String {
            var lines = ["GET /ws HTTP/1.1"]
            if let host { lines.append("Host: \(host)") }
            if let origin { lines.append("Origin: \(origin)") }
            return lines.joined(separator: "\r\n") + "\r\n\r\n"
        }
        for good in ["192.168.1.20:49152", "10.0.0.5", "localhost:8080", "LOCALHOST", "[fe80::1%25en0]:49152".replacingOccurrences(of: "%25", with: "%"), "[::1]:3000"] {
            XCTAssertTrue(LocalWebServer.hasLocalHost(request(host: good)), good)
        }
        for bad in ["evil.example.com", "evil.example.com:49152", "192.168.1.20.evil.com", "0x7f000001", "", "192.168.1.20:", "192.168.1.20:abc", "[not-an-ip]"] {
            XCTAssertFalse(LocalWebServer.hasLocalHost(request(host: bad)), bad)
        }
        XCTAssertFalse(LocalWebServer.hasLocalHost(request(host: nil)), "a request without Host is refused")
    }

    func testBrowserWebSocketsMustBeSameOrigin() {
        func request(host: String, origin: String?) -> String {
            "GET /ws HTTP/1.1\r\nHost: \(host)\r\n" + (origin.map { "Origin: \($0)\r\n" } ?? "") + "\r\n"
        }
        XCTAssertTrue(LocalWebServer.isSameOriginIfPresent(request(host: "192.168.1.20:49152", origin: "http://192.168.1.20:49152")))
        XCTAssertTrue(LocalWebServer.isSameOriginIfPresent(request(host: "192.168.1.20:49152", origin: nil)), "native clients send no Origin")
        XCTAssertFalse(LocalWebServer.isSameOriginIfPresent(request(host: "192.168.1.20:49152", origin: "https://evil.example")))
        XCTAssertFalse(LocalWebServer.isSameOriginIfPresent(request(host: "192.168.1.20:49152", origin: "http://192.168.1.20:1")))
        XCTAssertFalse(LocalWebServer.isSameOriginIfPresent(request(host: "192.168.1.20:49152", origin: "null")))
    }

    func testCompanionPageForbidsFramingAndExternalLoads() {
        let policy = LocalWebServer.companionContentSecurityPolicy
        XCTAssertTrue(policy.contains("frame-ancestors 'none'"))
        XCTAssertTrue(policy.contains("default-src 'none'"))
        XCTAssertFalse(policy.contains("http://") || policy.contains("https://"), "no remote origin is allowed")
    }

    func testPairingProofRequiresMatchingKeyAndChallenge() {
        let keyData = Data((0..<32).map { UInt8($0) })
        let challenge = "challenge-value"
        let key = SymmetricKey(data: keyData)
        let code = HMAC<SHA256>.authenticationCode(
            for: Data(challenge.utf8),
            using: key
        )
        let proof = "mf.v1.\(LocalWebServer.base64URLEncode(Data(code)))"

        XCTAssertTrue(LocalWebServer.verifyPairingProof(
            proof,
            challenge: challenge,
            pairingKeyData: keyData
        ))
        XCTAssertFalse(LocalWebServer.verifyPairingProof(
            proof,
            challenge: "other-challenge",
            pairingKeyData: keyData
        ))
        XCTAssertFalse(LocalWebServer.verifyPairingProof(
            "mf.v1.invalid",
            challenge: challenge,
            pairingKeyData: keyData
        ))
    }

    func testFrameKeystreamRoundTripAndTag() {
        let keyData = Data((0..<32).map { UInt8(255 - $0) })
        let nonce = Data((0..<16).map { UInt8($0) })
        let plaintext = Data(#"{"type":"token","text":"hello"}"#.utf8)

        let ciphertext = LocalWebServer.xorWithHMACKeystream(
            plaintext,
            keyData: keyData,
            nonce: nonce
        )
        XCTAssertNotEqual(ciphertext, plaintext)

        let decrypted = LocalWebServer.xorWithHMACKeystream(
            ciphertext,
            keyData: keyData,
            nonce: nonce
        )
        XCTAssertEqual(decrypted, plaintext)

        var tagInput = Data("mf-v1-frame".utf8)
        tagInput.append(nonce)
        tagInput.append(ciphertext)
        XCTAssertEqual(LocalWebServer.hmacSHA256(tagInput, keyData: keyData).count, 32)
    }
}
