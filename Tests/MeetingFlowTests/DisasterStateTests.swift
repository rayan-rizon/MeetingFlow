import XCTest
@testable import MeetingFlow

/// Failure states from the 2026-10-27 error audit: what a user is told when
/// the network or our own servers fail, as opposed to their plan or input.
@MainActor
final class DisasterStateTests: XCTestCase {

    override func tearDown() async throws {
        SubscriptionService.shared.debugSetAccountUnreachable(false)
        ResponseManager.shared.debugSetOnline(true)
        ResponseManager.shared.dismissError()
        try await super.tearDown()
    }

    // MARK: Outage vs. out of credits

    func testServerFailureWithoutUsageIsUnreachableNotOutOfCredits() {
        let outage = SupabaseError.apiError(statusCode: 503, message: "upstream")
        XCTAssertTrue(SubscriptionService.refreshFailureIsUnreachable(outage, hasUsage: false, cacheAge: nil))
        XCTAssertTrue(SubscriptionService.refreshFailureIsUnreachable(URLError(.notConnectedToInternet), hasUsage: false, cacheAge: nil))
        // Supabase's org-quota restriction is our outage, not the user's
        // plan, and must not sign them out either.
        let quota = SupabaseError.apiError(statusCode: 402, message: "quota")
        XCTAssertTrue(SubscriptionService.refreshFailureIsUnreachable(quota, hasUsage: false, cacheAge: nil))
        XCTAssertFalse(SupabaseService.isDefinitiveAuthRejection(quota))
    }

    func testFreshCacheIsTrustedAndStaleCacheIsUnreachable() {
        let outage = SupabaseError.networkError("offline")
        XCTAssertFalse(SubscriptionService.refreshFailureIsUnreachable(outage, hasUsage: true, cacheAge: 3600))
        XCTAssertTrue(SubscriptionService.refreshFailureIsUnreachable(outage, hasUsage: true, cacheAge: 30 * 3600))
        // Usage loaded earlier in this run, no disk cache involved.
        XCTAssertFalse(SubscriptionService.refreshFailureIsUnreachable(outage, hasUsage: true, cacheAge: nil))
    }

    func testRejectedSessionIsASignInProblemNotAnOutage() {
        XCTAssertFalse(SubscriptionService.refreshFailureIsUnreachable(SupabaseError.noRefreshToken, hasUsage: false, cacheAge: nil))
        XCTAssertFalse(SubscriptionService.refreshFailureIsUnreachable(
            SupabaseError.apiError(statusCode: 401, message: "jwt"), hasUsage: false, cacheAge: nil))
    }

    func testUnreachableAccountNeverUpsells() {
        let subscription = SubscriptionService.shared
        subscription.debugSetAccountUnreachable(true)
        XCTAssertEqual(subscription.outOfCreditsMessage, SubscriptionService.accountUnreachableMessage)
        XCTAssertFalse(subscription.isOutOfCredits)
        XCTAssertFalse(subscription.outOfCreditsMessage.contains("Boost"))
        XCTAssertFalse(subscription.outOfCreditsMessage.contains("out of credits"))
        subscription.debugSetAccountUnreachable(false)
        XCTAssertNotEqual(subscription.outOfCreditsMessage, SubscriptionService.accountUnreachableMessage)
    }

    func testMeetingTopUpIsNotOfferedDuringAnOutage() {
        func offers(unreachable: Bool, remaining: Double?, outOfCredits: Bool = false) -> Bool {
            SubscriptionService.offersMeetingTopUp(
                isListening: true, isFreePlan: false, hasFreeTierRefusal: false,
                isAccountUnreachable: unreachable, hasCreditPacks: true,
                remaining: remaining, isOutOfCredits: outOfCredits, creditLimit: 1000)
        }
        // A low cached balance offers a pack while the account answers...
        XCTAssertTrue(offers(unreachable: false, remaining: 40))
        XCTAssertTrue(offers(unreachable: false, remaining: 0, outOfCredits: true))
        XCTAssertFalse(offers(unreachable: false, remaining: 500))
        // ...but never while it can't be reached: that balance is unknown.
        XCTAssertFalse(offers(unreachable: true, remaining: 40))
        XCTAssertFalse(offers(unreachable: true, remaining: 0, outOfCredits: true))
    }

    // MARK: Offline reasons and recovery

    func testBlockedActionsNameTheRealReason() {
        let manager = ResponseManager.shared
        manager.debugSetOnline(false)
        XCTAssertEqual(manager.debugUserActionBlockReason(), "You're offline. Reconnect, then try again.")
        XCTAssertEqual(manager.imageQuestionBlockReason(), "You're offline. Reconnect, then try again.")

        manager.debugSetOnline(true)
        SubscriptionService.shared.debugSetAccountUnreachable(true)
        XCTAssertEqual(manager.imageQuestionBlockReason(), SubscriptionService.accountUnreachableMessage)
    }

    func testOnlyARecentConnectivityFailureIsRetriedOnReconnect() {
        let now = Date()
        XCTAssertTrue(ResponseManager.shouldAutoRetry(failedAt: now.addingTimeInterval(-5), now: now))
        XCTAssertFalse(ResponseManager.shouldAutoRetry(failedAt: now.addingTimeInterval(-90), now: now))
        XCTAssertFalse(ResponseManager.shouldAutoRetry(failedAt: nil, now: now))
    }

    func testOfflineWarningsDoNotBlameTheModel() {
        for warning in [STTService.offlineWarning, STTService.offlineLocalWarning] {
            XCTAssertFalse(warning.localizedCaseInsensitiveContains("model"))
            XCTAssertTrue(warning.contains("offline"))
        }
    }

    func testServerDownIsNotBlamedOnTheUsersNetwork() {
        let message = ErrorPresentation.message(for: URLError(.cannotConnectToHost))
        XCTAssertFalse(message.contains("Check your connection"))
        XCTAssertTrue(message.contains("servers"))
    }
}
