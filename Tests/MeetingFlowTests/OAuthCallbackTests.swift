import XCTest
@testable import MeetingFlow

/// What comes back from a social sign-in, and what is refused.
///
/// Only a one-use code, redeemed with the verifier of the attempt that started
/// it, may create a session. Anything that carries tokens directly, comes from
/// somewhere else, or is ambiguous is refused.
/// Mirrors windows/MeetingFlow.Tests/OAuthRegressionTests.cs.
final class OAuthCallbackTests: XCTestCase {

    private func code(_ raw: String) throws -> String {
        try OAuthCallback.authorizationCode(from: XCTUnwrap(URL(string: raw)))
    }

    /// The reason a callback was refused, as the person would eventually read it.
    private func refusal(_ raw: String, file: StaticString = #filePath, line: UInt = #line) -> String? {
        do {
            _ = try code(raw)
            XCTFail("'\(raw)' should have been refused", file: file, line: line)
            return nil
        } catch SupabaseError.authFailed(let reason) {
            return reason
        } catch {
            XCTFail("'\(raw)' threw \(error), not an auth failure", file: file, line: line)
            return nil
        }
    }

    // MARK: The good path

    func testCodeIsReadFromTheCallback() throws {
        XCTAssertEqual(try code("meetingflow://auth/callback?code=abc123"), "abc123")
    }

    func testTheCodeMayArriveInTheFragmentInsteadOfTheQuery() throws {
        XCTAssertEqual(try code("meetingflow://auth/callback#code=abc123"), "abc123")
    }

    func testParametersFromTheQueryAndTheFragmentAreReadTogether() throws {
        XCTAssertEqual(try code("meetingflow://auth/callback?code=abc&extra=1#other=2"), "abc")
    }

    // MARK: Not our callback

    func testCallbacksForAnotherPathHostOrSchemeAreRefused() {
        for raw in [
            "meetingflow://subscription/success?code=abc",
            "meetingflow://auth/elsewhere?code=abc",
            "meetingflow://other/callback?code=abc",
            "https://evil.example/auth/callback?code=abc",
        ] {
            XCTAssertEqual(refusal(raw), "Unexpected sign-in callback", raw)
        }
    }

    // MARK: Tokens instead of a code

    func testTokenCallbacksFromTheOldImplicitFlowAreRefused() {
        XCTAssertEqual(refusal("meetingflow://auth/callback#access_token=a&refresh_token=b"),
                       "Sign-in callback carried tokens instead of a code")
    }

    func testEitherTokenAloneIsEnoughToRefuseIt() {
        XCTAssertEqual(refusal("meetingflow://auth/callback#access_token=a"), "Sign-in callback carried tokens instead of a code")
        XCTAssertEqual(refusal("meetingflow://auth/callback#refresh_token=b"), "Sign-in callback carried tokens instead of a code")
    }

    /// A code that arrives beside a token is not trusted: the callback may have been tampered with.
    func testACodeBesideEitherTokenIsRefused() {
        for token in ["access_token=a", "refresh_token=b"] {
            XCTAssertEqual(refusal("meetingflow://auth/callback?code=abc#\(token)"),
                           "Sign-in callback carried tokens instead of a code", token)
        }
    }

    // MARK: Ambiguous

    func testAParameterGivenTwiceIsRefusedWhereverItAppears() {
        XCTAssertEqual(refusal("meetingflow://auth/callback?code=one#code=two"), "Ambiguous sign-in callback")
        XCTAssertEqual(refusal("meetingflow://auth/callback?code=one&code=two"), "Ambiguous sign-in callback")
    }

    // MARK: The provider said no

    func testTheProvidersOwnExplanationIsSurfaced() {
        XCTAssertEqual(refusal("meetingflow://auth/callback?error=access_denied&error_description=User%20cancelled"),
                       "User cancelled")
    }

    func testWithoutAnExplanationTheErrorCodeIsSurfaced() {
        XCTAssertEqual(refusal("meetingflow://auth/callback?error=access_denied"), "access_denied")
        XCTAssertEqual(refusal("meetingflow://auth/callback?error=access_denied&error_description="), "access_denied")
    }

    func testAProviderErrorWinsOverTokensInTheSameCallback() {
        XCTAssertEqual(refusal("meetingflow://auth/callback?error=server_error&error_description=Boom#access_token=a"), "Boom")
    }

    // MARK: No code

    func testACallbackWithNoCodeIsRefused() {
        XCTAssertEqual(refusal("meetingflow://auth/callback"), "Sign-in callback is missing an authorization code")
        XCTAssertEqual(refusal("meetingflow://auth/callback?other=1"), "Sign-in callback is missing an authorization code")
    }

    func testAnEmptyCodeIsNoCode() {
        XCTAssertEqual(refusal("meetingflow://auth/callback?code="), "Sign-in callback is missing an authorization code")
        XCTAssertEqual(refusal("meetingflow://auth/callback?code"), "Sign-in callback is missing an authorization code")
    }
}
