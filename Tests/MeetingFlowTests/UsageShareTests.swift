import XCTest
@testable import MeetingFlow

/// The usage bar, status-bar bar and 80/90/100% alerts must count Boost packs,
/// the same pool as the web dashboard and Windows (`SubscriptionService.UsageShare`).
final class UsageShareTests: XCTestCase {
    func testWithoutPacksItIsAllowanceUsed() {
        XCTAssertEqual(SubscriptionService.usageShare(used: 4906.6, limit: 5000, packCredits: 0), 0.98132, accuracy: 0.0001)
    }

    func testPackCreditsKeepA98PercentAllowanceFromLookingExhausted() {
        // 93 allowance + 10,000 pack left of a 15,000 pool.
        XCTAssertEqual(SubscriptionService.usageShare(used: 4906.6, limit: 5000, packCredits: 10_000), 0.3271, accuracy: 0.001)
    }

    func testOverspentAllowanceStillCountsWhatThePackHasLeft() {
        XCTAssertEqual(SubscriptionService.usageShare(used: 5200, limit: 5000, packCredits: 800), 1 - 800.0 / 5800, accuracy: 0.0001)
    }

    func testSpentPackReachesOne() {
        XCTAssertEqual(SubscriptionService.usageShare(used: 5000, limit: 5000, packCredits: 0), 1)
    }

    func testUnlimitedIsZero() {
        XCTAssertEqual(SubscriptionService.usageShare(used: 10, limit: -1, packCredits: 500), 0)
    }
}
