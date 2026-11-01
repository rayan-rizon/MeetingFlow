import AuthenticationServices
import XCTest
@testable import MeetingFlow

/// What the system's sign-in sheet reports back, as the sign-in flow reads it:
/// a callback address to check, or a reason it did not get one.
final class OAuthSessionOutcomeTests: XCTestCase {

    private let callback = URL(string: "meetingflow://auth/callback?code=abc")!

    private func failure(_ result: Result<URL, Error>, file: StaticString = #filePath, line: UInt = #line) -> Error? {
        guard case .failure(let error) = result else {
            XCTFail("expected a failure, got \(result)", file: file, line: line)
            return nil
        }
        return error
    }

    private func reason(_ result: Result<URL, Error>, file: StaticString = #filePath, line: UInt = #line) -> String? {
        guard case SupabaseError.authFailed(let reason)? = failure(result, file: file, line: line) else {
            XCTFail("expected an auth failure", file: file, line: line)
            return nil
        }
        return reason
    }

    func testACallbackAddressIsPassedOn() throws {
        let result = OAuthSessionOutcome.result(callbackURL: callback, error: nil)

        XCTAssertEqual(try result.get(), callback)
    }

    func testClosingTheSheetIsACancelledSignInNotAnError() {
        let closed = NSError(
            domain: ASWebAuthenticationSessionErrorDomain,
            code: ASWebAuthenticationSessionError.canceledLogin.rawValue
        )

        XCTAssertEqual(reason(OAuthSessionOutcome.result(callbackURL: nil, error: closed)), "Sign-in cancelled")
    }

    func testAnyOtherSystemErrorIsPassedOnAsItWas() throws {
        let other = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)

        let error = try XCTUnwrap(failure(OAuthSessionOutcome.result(callbackURL: nil, error: other)))

        XCTAssertEqual((error as NSError).domain, NSURLErrorDomain)
        XCTAssertEqual((error as NSError).code, NSURLErrorNotConnectedToInternet)
    }

    func testAnErrorWinsOverAnAddressThatCameWithIt() {
        let closed = NSError(
            domain: ASWebAuthenticationSessionErrorDomain,
            code: ASWebAuthenticationSessionError.canceledLogin.rawValue
        )

        XCTAssertEqual(reason(OAuthSessionOutcome.result(callbackURL: callback, error: closed)), "Sign-in cancelled")
    }

    func testNeitherAnAddressNorAnErrorIsAFailureToo() {
        XCTAssertEqual(reason(OAuthSessionOutcome.result(callbackURL: nil, error: nil)), "No callback URL")
    }
}
