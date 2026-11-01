import XCTest
@testable import MeetingFlow

/// Social sign-in must be bound to the attempt that started it: only a one-use
/// code redeemed with that attempt's PKCE verifier may create a session.
/// Mirrors windows/MeetingFlow.Tests/OAuthRegressionTests.cs. The callback side is in `OAuthCallbackTests`.
final class OAuthPKCETests: XCTestCase {

    func testChallengeIsTheRFC7636S256OfTheVerifier() {
        // RFC 7636 appendix B test vector.
        XCTAssertEqual(
            SupabaseService.oauthChallenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        )
    }

    func testVerifiersAreFreshAndURLSafe() {
        let first = SupabaseService.makeOAuthVerifier()
        let second = SupabaseService.makeOAuthVerifier()
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.count, 43)
        XCTAssertNil(first.rangeOfCharacter(from: CharacterSet(charactersIn: "+/=")))
    }

    func testAuthorizeURLCarriesTheChallengeAndTheAllowListedRedirect() throws {
        let url = try XCTUnwrap(SupabaseService.googleAuthorizeURL(codeChallenge: "challenge-value"))
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["provider"], "google")
        XCTAssertEqual(items["redirect_to"], "meetingflow://auth/callback")
        XCTAssertEqual(items["code_challenge"], "challenge-value")
        XCTAssertEqual(items["code_challenge_method"], "s256")
    }

    func testAppleUsesTheSamePKCEBoundaryAndExactCallbackAsGoogle() throws {
        for provider in SupabaseService.OAuthProvider.allCases {
            let verifier = SupabaseService.makeOAuthVerifier()
            let challenge = SupabaseService.oauthChallenge(for: verifier)
            let url = try XCTUnwrap(SupabaseService.oauthAuthorizeURL(provider: provider, codeChallenge: challenge))
            let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
            XCTAssertEqual(query["provider"], provider.rawValue)
            XCTAssertEqual(query["redirect_to"], "meetingflow://auth/callback")
            XCTAssertEqual(query["code_challenge"], challenge)
            XCTAssertEqual(query["code_challenge_method"], "s256")
            XCTAssertFalse(url.absoluteString.contains(verifier))
            XCTAssertNil(query["state"])
            XCTAssertNil(SupabaseService.oauthAuthorizeURL(provider: provider, codeChallenge: ""))
        }
    }
}
