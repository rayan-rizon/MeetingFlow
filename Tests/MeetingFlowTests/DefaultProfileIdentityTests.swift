import XCTest
@testable import MeetingFlow

/// The server counts saved profiles by the ID each request carries, so the
/// default profile must keep one ID for an account across launches.
final class DefaultProfileIdentityTests: XCTestCase {
    func testDefaultProfileIDIsStablePerScope() {
        let first = ProfileManager.defaultProfileID(scopeID: "user_abc")
        XCTAssertEqual(first, ProfileManager.defaultProfileID(scopeID: "user_abc"))
        XCTAssertNotEqual(first, ProfileManager.defaultProfileID(scopeID: "user_xyz"))
        XCTAssertEqual(ProfileManager.defaultProfile(scopeID: "user_abc").id, first)
    }

    func testDefaultProfileIDPassesTheProxyIdentifierCheck() {
        for scope in ["signed_out", "user_abc", "0b1c2d3e-aaaa-4bbb-8ccc-123456789abc"] {
            let id = ProfileManager.defaultProfileID(scopeID: scope).uuidString.lowercased()
            XCTAssertTrue(LiveTurnDecisionClient.isCompatibleProfileIdentifier(id), id)
            XCTAssertNotNil(id.range(
                of: #"^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"#,
                options: .regularExpression
            ), id)
        }
    }
}

final class LowCreditWarningTests: XCTestCase {
    func testWarnsOnlyWhenLiveTranscriptionCannotReserveCredit() {
        XCTAssertNil(MeetingWarmupService.lowCreditWarning(used: 20, limit: 200))
        XCTAssertNil(MeetingWarmupService.lowCreditWarning(used: 0, limit: 0))
        XCTAssertNil(MeetingWarmupService.lowCreditWarning(used: 199, limit: 200, packCredits: 50))
        let warning = MeetingWarmupService.lowCreditWarning(used: 190.86, limit: 200)
        XCTAssertEqual(
            warning,
            "Only 9.1 credits left — not enough to keep live transcription running. Upgrade to continue."
        )
    }
}

final class WarmupFailureVisibilityTests: XCTestCase {
    func testOnlyAccountProblemsAreShownToTheUser() {
        XCTAssertTrue(MeetingWarmupService.isActionable(AppError.invalidAPIKey))
        XCTAssertTrue(MeetingWarmupService.isActionable(AppError.planUpgradeRequired(message: nil)))
        XCTAssertTrue(MeetingWarmupService.isActionable(AppError.emailVerificationRequired(message: nil)))
        // A slow or dropped warm-up must not flag a healthy meeting as broken.
        XCTAssertFalse(MeetingWarmupService.isActionable(URLError(.timedOut)))
        XCTAssertFalse(MeetingWarmupService.isActionable(AppError.timeout(after: 12)))
        XCTAssertFalse(MeetingWarmupService.isActionable(AppError.modelOverloaded))
        XCTAssertFalse(MeetingWarmupService.isActionable(AppError.rateLimitExceeded(retryAfter: 5)))
    }
}
