import Foundation

/// What a signed-out person should read when the auth service says no.
///
/// GoTrue's own strings are terse and occasionally alarming ("Invalid login
/// credentials"), and an API error can reach the sign-in form as raw JSON, so the
/// ones people actually hit are translated into something that says what to do next.
///
/// The service's wording is not a stable, documented enum, so it is matched by
/// phrases, and the first rule that matches wins: the order below is part of the
/// behaviour. Anything unrecognised gets a neutral message and is never shown as
/// it came, since it may be JSON or an internal identifier.
enum AuthErrorMessages {
    /// A message and the wording that earns it.
    private struct Rule {
        /// The text matches when, for any one list, every phrase in that list is in it.
        let wording: [[String]]
        let message: String

        func matches(_ text: String) -> Bool {
            wording.contains { phrases in phrases.allSatisfy { text.contains($0) } }
        }
    }

    private static let rules: [Rule] = [
        Rule(
            wording: [["invalid login credentials"], ["invalid_grant"]],
            message: "That email and password don't match an account. Check both and try again."
        ),
        Rule(
            wording: [["user_banned"]],
            message: "This account is restricted. Contact support to review your access."
        ),
        Rule(
            wording: [["email not confirmed"], ["email_not_confirmed"]],
            message: "Confirm your email address first — check your inbox for the link we sent."
        ),
        Rule(
            wording: [["already registered"], ["already been registered"], ["user_already_exists"]],
            message: "An account with this email already exists. Try signing in instead."
        ),
        Rule(
            wording: [["password should be"], ["weak_password"]],
            message: "Choose a longer password — at least 8 characters."
        ),
        Rule(
            wording: [["for security purposes"], ["rate limit"], ["too many requests"], ["over_email_send_rate_limit"]],
            message: "Too many attempts. Wait a minute, then try again."
        ),
        Rule(
            wording: [["captcha"]],
            message: "The security check didn't pass. Reload the window and try again."
        ),
        Rule(
            wording: [["network"], ["timed out"], ["offline"], ["connection"]],
            message: "Couldn't reach the server. Check your internet connection and try again."
        ),
        Rule(
            wording: [["email address", "invalid"]],
            message: "That email address doesn't look valid. Check it and try again."
        ),
    ]

    private static let unrecognised = "Something went wrong signing you in. Try again, or request a password reset link."

    static func message(for raw: String) -> String {
        let text = raw.lowercased()
        return rules.first { $0.matches(text) }?.message ?? unrecognised
    }
}
