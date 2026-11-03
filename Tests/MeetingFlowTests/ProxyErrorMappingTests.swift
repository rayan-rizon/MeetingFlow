import XCTest
@testable import MeetingFlow

/// The proxy answers 403 for five separately actionable conditions and 429 for
/// two. Mapping on the status code alone collapsed each group into one message,
/// and in both cases the message it picked told the user to do the wrong thing:
/// a user who had not clicked the link in their signup email was told to sign
/// out and back in, and a user who simply asked three questions in twenty
/// seconds was told their monthly credits were exhausted.
final class ProxyErrorMappingTests: XCTestCase {

    private func map(
        _ status: Int,
        _ json: String?,
        retryAfterHeader: String? = nil
    ) -> AppError {
        AIProxyClient.proxyError(
            status: status,
            body: json?.data(using: .utf8),
            retryAfterHeader: retryAfterHeader
        )
    }

    // MARK: - 403 disambiguation

    func testUnconfirmedEmailIsNotReportedAsASessionProblem() {
        let error = map(403, #"{"error":"Confirm your email address to start using AI features.","verification_required":true}"#)

        guard case .emailVerificationRequired = error else {
            return XCTFail("expected emailVerificationRequired, got \(error)")
        }
        // The old mapping produced invalidAPIKey, whose message is "sign out and
        // back in" — advice that cannot resolve an unconfirmed email and sends
        // the user through a loop that will never help.
        XCTAssertEqual(
            error.userFacingMessage,
            "Confirm your email address to start using AI features."
        )
        XCTAssertFalse(error.userFacingMessage.lowercased().contains("sign out"))
    }

    func testSuspendedAccountShowsTheServerMessageNotASessionProblem() {
        let error = map(403, #"{"error":"This account is suspended. Contact support if you think this is a mistake.","code":"account_suspended"}"#)

        XCTAssertEqual(
            error.userFacingMessage,
            "This account is suspended. Contact support if you think this is a mistake."
        )
        XCTAssertFalse(error.userFacingMessage.lowercased().contains("sign out"))
    }

    func testPlanGatesAreReportedAsUpgradesNotSessionProblems() {
        let gates = [
            #"{"error":"Screen capture and multimodal analysis are available on Starter and above.","upgrade_required":true}"#,
            #"{"error":"Model not allowed for current plan","upgrade_required":true}"#,
            #"{"error":"AI meeting insights are available on Pro and Premium.","upgrade_required":true}"#,
            #"{"error":"Saved profile limit reached for your current plan.","upgrade_required":true}"#,
        ]

        for json in gates {
            let error = map(403, json)
            guard case .planUpgradeRequired = error else {
                return XCTFail("expected planUpgradeRequired for \(json), got \(error)")
            }
            XCTAssertFalse(
                error.userFacingMessage.lowercased().contains("sign out"),
                "a plan gate must never tell the user to re-authenticate"
            )
        }
    }

    func testBareForbiddenIsStillTreatedAsACredentialProblem() {
        // A 403 with no marker really is an auth failure, and re-authenticating
        // is the right advice there.
        guard case .invalidAPIKey = map(403, #"{"error":"Unsupported vision model"}"#) else {
            return XCTFail("expected invalidAPIKey for an unmarked 403")
        }
        guard case .invalidAPIKey = map(401, nil) else {
            return XCTFail("expected invalidAPIKey for 401")
        }
    }

    // MARK: - 429 disambiguation

    func testTransientPacingIsNotSoldAsAnUpgrade() {
        let error = map(
            429,
            #"{"error":"You're sending requests faster than this plan allows. Live answers resume shortly.","scope":"burst","retry_after":3}"#
        )

        guard case .rateLimitExceeded(let retryAfter, let message) = error else {
            return XCTFail("expected rateLimitExceeded, got \(error)")
        }
        // The server recovers this in about a second; a flat 60s stand-down and
        // an "upgrade your plan" upsell were both wrong.
        XCTAssertEqual(retryAfter, 3)
        XCTAssertEqual(message, "You're sending requests faster than this plan allows. Live answers resume shortly.")
        XCTAssertFalse(error.userFacingMessage.lowercased().contains("upgrade"))
    }

    func testSpentAllowanceIsReportedAsAnUpgrade() {
        let error = map(429, #"{"error":"Usage limit exceeded","upgrade_required":true}"#)
        guard case .planUpgradeRequired = error else {
            return XCTFail("expected planUpgradeRequired, got \(error)")
        }
    }

    func testSpentCreditsOfferTheWayOutInsteadOfTheServerProse() {
        let error = map(429, #"{"error":"Usage limit exceeded","code":"credits_exhausted","upgrade_required":true}"#)
        guard case .planUpgradeRequired(let message) = error else {
            return XCTFail("expected planUpgradeRequired, got \(error)")
        }
        let text = message ?? ""
        XCTAssertFalse(text.contains("Usage limit exceeded"))
        XCTAssertTrue(text.contains("Boost pack"))
        XCTAssertTrue(text.contains("upgrade"))
    }

    func testOutOfCreditsMessageNamesTheRefillDate() {
        let resetsAt = ISO8601DateFormatter().date(from: "2026-10-16T12:00:00Z")!
        let message = SubscriptionService.outOfCreditsMessage(resetsAt: resetsAt)
        XCTAssertTrue(message.contains("refill on"))
        XCTAssertTrue(message.contains("2026"))
    }

    func testOutOfCreditsMessageOffersFreeAPlanNotABoostPack() {
        let message = SubscriptionService.outOfCreditsMessage(resetsAt: nil, canBuyPacks: false)
        XCTAssertFalse(message.contains("Boost"))
        XCTAssertTrue(message.contains("Choose a plan"))
        XCTAssertTrue(SubscriptionService.outOfCreditsMessage(resetsAt: nil).contains("Boost pack"))
    }

    func testRetryAfterHeaderIsHonouredWhenTheBodyOmitsIt() {
        guard case .rateLimitExceeded(let retryAfter, _) = map(429, #"{"error":"slow down"}"#, retryAfterHeader: "7") else {
            return XCTFail("expected rateLimitExceeded")
        }
        XCTAssertEqual(retryAfter, 7)
    }

    // MARK: - Degradation

    func testMalformedAndEmptyBodiesDegradeToStatusOnlyMapping() {
        // A proxy that returns HTML, an empty body, or truncated JSON must not
        // crash or produce a misleading specific message — it falls back to the
        // status-code reading, which is what the client had before.
        for body in [nil, "", "<html>502 Bad Gateway</html>", #"{"error":"#] {
            guard case .invalidAPIKey = map(403, body) else {
                return XCTFail("unmarked/unparseable 403 should degrade to invalidAPIKey")
            }
            guard case .rateLimitExceeded(let retryAfter, _) = map(429, body) else {
                return XCTFail("unparseable 429 should degrade to rateLimitExceeded")
            }
            XCTAssertEqual(retryAfter, 60, "falls back to the flat stand-down when nothing better is known")
        }
    }

    func testServerMessageIsPreferredOverTheGenericFallback() {
        let error = map(403, #"{"error":"","verification_required":true}"#)
        // An empty string is not a usable message; the built-in copy is.
        XCTAssertFalse(error.userFacingMessage.isEmpty)
        XCTAssertTrue(error.userFacingMessage.lowercased().contains("confirm your email"))
    }

    // MARK: - Fallback routing

    func testActionableErrorsShowACardRatherThanSilentlyDegrading() {
        // These need the user to do something. Swapping in a canned offline
        // template would hide that entirely.
        XCTAssertFalse(AppError.emailVerificationRequired(message: nil).requiresOfflineFallback)
        XCTAssertFalse(AppError.planUpgradeRequired(message: nil).requiresOfflineFallback)
    }

    func testProviderOutOfCreditReadsAsOurProblemNotTheUsers() {
        let error = map(402, #"{"error":"PROVIDER_OUT_OF_CREDIT"}"#)
        let message = error.userFacingMessage
        XCTAssertFalse(message.contains("HTTP"), "raw status codes must not reach users: \(message)")
        XCTAssertFalse(message.contains("402"))
    }
}

/// `userFacingMessage` is the only string a user should ever read. Its switch is
/// deliberately exhaustive with no `default:`, so adding an `AppError` case now
/// fails to compile until someone writes copy for it. This guards the content.
final class UserFacingMessageTests: XCTestCase {

    private var everyCase: [AppError] {
        [
            .rateLimitExceeded(retryAfter: 30, message: nil),
            .invalidAPIKey,
            .modelOverloaded,
            .contextWindowExceeded,
            .safetyFiltered(reason: "HARM_CATEGORY_DANGEROUS_CONTENT"),
            .apiResponseMalformed,
            .emailVerificationRequired(message: nil),
            .planUpgradeRequired(message: nil),
            .networkUnavailable,
            .timeout(after: 20),
            .requestFailed(statusCode: 418, body: "teapot"),
            .audioInputUnavailable,
            .audioPermissionDenied,
            .transcriptionFailed(reason: "upstream 503"),
            .modelNotFound(name: "base.en"),
            .keychainAccessFailed(status: -25300),
            .databaseError(underlying: NSError(domain: "SQLite", code: 11)),
            .cacheCorrupted,
            .hotkeyRegistrationFailed,
            .overlayCreationFailed,
        ]
    }

    func testNoUserFacingMessageLeaksDeveloperDetail() {
        // Each of these appeared in a message a user could actually be shown.
        let forbidden = [
            "make whisper-model",   // a Makefile target
            "OSStatus",             // a raw Carbon status code
            "HTTP ",                // a raw status line
            "HARM_CATEGORY",        // a raw provider enum
            "SQLite",               // a leaked underlying error domain
            "nil", "Optional(", "Error Domain",
        ]

        for error in everyCase {
            let message = error.userFacingMessage
            XCTAssertFalse(message.isEmpty, "\(error) has no user-facing message")
            for token in forbidden {
                XCTAssertFalse(
                    message.contains(token),
                    "\(error) leaks developer detail '\(token)': \(message)"
                )
            }
        }
    }

    func testEveryMessageReadsAsASentence() {
        for error in everyCase {
            let message = error.userFacingMessage
            XCTAssertGreaterThan(message.count, 15, "\(error) message is too terse to act on: \(message)")
            // Brand names that are correctly lowercase at the start of a sentence.
            let properNouns = ["macOS", "iCloud", "iOS"]
            let startsSentence = message.first?.isUppercase == true
                || properNouns.contains { message.hasPrefix($0) }
            XCTAssertTrue(
                startsSentence,
                "\(error) message should start capitalised: \(message)"
            )
        }
    }
}
