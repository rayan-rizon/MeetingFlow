import XCTest
@testable import MeetingFlow

/// What a signed-out person reads when the auth service says no.
///
/// The service's own wording is not a stable enum, so it is matched by phrases,
/// and the first rule that matches wins. Both halves matter: which phrases each
/// rule listens for, and the order the rules are tried in. The old tests spot-checked
/// five of nine rules and never the order.
final class AuthErrorMessagesTests: XCTestCase {

    /// The one place that asks for a message, so the tests say what is expected
    /// and not how it is computed.
    private func message(_ raw: String) -> String {
        AuthErrorMessages.message(for: raw)
    }

    private enum Kind: String {
        case credentials, restricted, unconfirmed, alreadyExists, weakPassword
        case rateLimited, captcha, unreachable, badEmail, generic
    }

    /// Which message came back, by the words that make it that message.
    private func kind(_ raw: String, file: StaticString = #filePath, line: UInt = #line) -> Kind? {
        let text = message(raw).lowercased()
        let markers: [(Kind, String)] = [
            (.credentials, "don't match"), (.restricted, "restricted"), (.unconfirmed, "confirm your email"),
            (.alreadyExists, "already exists"), (.weakPassword, "longer password"), (.rateLimited, "too many attempts"),
            (.captcha, "security check"), (.unreachable, "couldn't reach the server"), (.badEmail, "doesn't look valid"),
            (.generic, "something went wrong"),
        ]
        let found = markers.filter { text.contains($0.1) }.map(\.0)
        XCTAssertEqual(found.count, 1, "'\(raw)' gave \(message(raw).debugDescription)", file: file, line: line)
        return found.first
    }

    private func assertKind(_ expected: Kind, for raws: [String], file: StaticString = #filePath, line: UInt = #line) {
        for raw in raws {
            XCTAssertEqual(kind(raw, file: file, line: line), expected, "'\(raw)'", file: file, line: line)
        }
    }

    // MARK: Each rule

    func testAWrongEmailOrPassword() {
        assertKind(.credentials, for: ["Invalid login credentials", "invalid_grant", #"{"error":"invalid_grant"}"#])
    }

    func testARestrictedAccount() {
        assertKind(.restricted, for: ["user_banned", "User_Banned: this account is banned"])
    }

    func testAnUnconfirmedEmail() {
        assertKind(.unconfirmed, for: ["Email not confirmed", "email_not_confirmed"])
    }

    func testAnAccountThatAlreadyExists() {
        assertKind(.alreadyExists, for: ["User already registered", "A user with this email has already been registered", "user_already_exists"])
    }

    func testAWeakPassword() {
        assertKind(.weakPassword, for: ["Password should be at least 6 characters", "weak_password"])
    }

    func testTooManyAttempts() {
        assertKind(.rateLimited, for: [
            "For security purposes, you can only request this after 47 seconds", "email rate limit exceeded",
            "Too many requests", "over_email_send_rate_limit",
        ])
    }

    func testACaptchaThatDidNotPass() {
        assertKind(.captcha, for: ["captcha verification process failed", "CAPTCHA"])
    }

    func testAServerThatCannotBeReached() {
        assertKind(.unreachable, for: [
            "Network error", "The request timed out.", "The Internet connection appears to be offline.", "connection reset by peer",
        ])
    }

    func testAnEmailAddressThatIsNotValid() {
        assertKind(.badEmail, for: [#"Email address "abc" is invalid"#, "email address is invalid"])
    }

    // MARK: The wording does not have to match in case

    func testMatchingIgnoresCase() {
        assertKind(.credentials, for: ["INVALID LOGIN CREDENTIALS", "Invalid_Grant"])
        assertKind(.rateLimited, for: ["TOO MANY REQUESTS"])
    }

    // MARK: Nothing recognised

    func testAnythingElseGetsTheNeutralMessage() {
        assertKind(.generic, for: ["", "   ", "pgrst_internal_500", "something unexpected happened"])
    }

    /// The invalid-email rule needs both of its phrases.
    func testOnlyAWholeInvalidEmailPhraseCounts() {
        assertKind(.generic, for: ["email address", "invalid", "the address is invalid", "your email is wrong"])
    }

    func testTheNeutralMessageNeverEchoesWhatTheServerSaid() {
        let raw = #"{"hint":null,"details":"stack trace here","code":"PGRST_500"}"#
        let text = message(raw)
        XCTAssertFalse(text.contains("stack trace"))
        XCTAssertFalse(text.contains("PGRST"))
        XCTAssertFalse(text.contains("{"))
    }

    // MARK: Order: the first rule that matches wins

    func testWhenSeveralRulesMatchTheEarlierOneWins() {
        let cases: [(winner: Kind, raw: String)] = [
            // A wrong password is the answer even when the text also mentions the network.
            (.credentials, "invalid login credentials (network)"),
            (.credentials, "invalid_grant connection lost"),
            (.credentials, "user_banned: invalid login credentials"),
            (.restricted, "user_banned: email not confirmed"),
            (.unconfirmed, "email not confirmed, already registered"),
            (.alreadyExists, "already registered; password should be 8 characters"),
            (.weakPassword, "password should be longer, too many requests"),
            (.rateLimited, "rate limit hit, captcha required"),
            (.captcha, "captcha failed due to a network problem"),
            // The network rule sits before the invalid-email rule.
            (.unreachable, "email address is invalid, connection reset"),
        ]
        for (winner, raw) in cases {
            assertKind(winner, for: [raw])
        }
    }

    // MARK: Every kind of SupabaseError

    func testEachKindOfSupabaseErrorHasItsOwnUserFacingMessage() {
        XCTAssertEqual(SupabaseError.notAuthenticated.userFacingMessage, "Please sign in to continue.")
        XCTAssertTrue(SupabaseError.noRefreshToken.userFacingMessage.lowercased().contains("session expired"))
        XCTAssertTrue(SupabaseError.invalidURL.userFacingMessage.lowercased().contains("sign-in service"))
        XCTAssertTrue(SupabaseError.networkError("boom").userFacingMessage.lowercased().contains("internet connection"))
        XCTAssertFalse(SupabaseError.networkError("boom").userFacingMessage.contains("boom"))
        XCTAssertTrue(SupabaseError.authFailed("Invalid login credentials").userFacingMessage.contains("don't match"))
        XCTAssertTrue(SupabaseError.apiError(statusCode: 429, message: "Too many requests").userFacingMessage.contains("Too many attempts"))
    }
}
