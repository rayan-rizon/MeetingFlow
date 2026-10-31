import XCTest
@testable import MeetingFlow

/// Coming back from Stripe checkout: which link means what, and how the app waits for the
/// webhook to land. The account is a scripted stand-in and waiting costs nothing, so the polling
/// rules (when to stop, what to announce) are plain assertions.
@MainActor
final class CheckoutReturnTests: XCTestCase {
    // MARK: - Reading the link

    func testASuccessLinkIsASubscriptionUnlessItIsMarkedAsACreditPack() {
        XCTAssertEqual(CheckoutReturn.outcome(of: URL(string: "meetingflow://subscription/success")!), .subscriptionStarted)
        XCTAssertEqual(CheckoutReturn.outcome(of: URL(string: "meetingflow://subscription/success?purchase=pack")!), .creditPackBought)
        XCTAssertEqual(CheckoutReturn.outcome(of: URL(string: "meetingflow://subscription/success?purchase=other")!), .subscriptionStarted)
    }

    func testACancelLinkIsACancellationAndAnythingElseIsIgnored() {
        XCTAssertEqual(CheckoutReturn.outcome(of: URL(string: "meetingflow://subscription/cancel")!), .cancelled)
        XCTAssertEqual(CheckoutReturn.outcome(of: URL(string: "meetingflow://subscription/whatever")!), .ignored)
        XCTAssertEqual(CheckoutReturn.outcome(of: URL(string: "meetingflow://subscription")!), .ignored)
    }

    // MARK: - Waiting for the webhook

    private final class Account: CheckoutAccount {
        var planId: String
        var packCreditsAvailable: Double
        var syncResult: Bool
        /// What the account looks like after the Nth refresh.
        var afterRefresh: (Int, Account) -> Void = { _, _ in }
        private(set) var refreshes = 0
        private(set) var syncs = 0
        var planName: String { planId.capitalized }

        init(plan: String = "free", packs: Double = 0, syncResult: Bool = true) {
            planId = plan; packCreditsAvailable = packs; self.syncResult = syncResult
        }
        func syncSubscription() async -> Bool { syncs += 1; return syncResult }
        func refresh() async { refreshes += 1; afterRefresh(refreshes, self) }
    }

    private var waited: [Int] = []

    private func completion(_ account: Account) -> CheckoutCompletion {
        waited = []
        return CheckoutCompletion(account: account, wait: { [unowned self] seconds in self.waited.append(seconds) })
    }

    func testASyncedSubscriptionIsAnnouncedWithoutPolling() async {
        let account = Account(plan: "pro", syncResult: true)
        let upgrade = await completion(account).completeSubscription()

        XCTAssertEqual(account.refreshes, 0)
        XCTAssertEqual(upgrade.previousPlan, "pro")
        XCTAssertEqual(waited, [2], "a short pause for the webhook, then one sync")
    }

    func testASubscriptionTheSyncMissedIsPolledForUntilThePlanChanges() async {
        let account = Account(plan: "free", syncResult: false)
        account.afterRefresh = { count, account in if count == 2 { account.planId = "pro" } }

        let upgrade = await completion(account).completeSubscription()

        XCTAssertEqual(account.refreshes, 2, "polling stops as soon as the new plan shows")
        XCTAssertEqual(upgrade.previousPlan, "free")
        XCTAssertEqual(upgrade.planName, "Pro")
        XCTAssertEqual(waited, [2, 2, 3])
    }

    func testAnAccountThatReadsAsFreeMidSyncIsNotMistakenForAnUpgrade() async {
        // While the account is being reloaded it can read as "free" for a moment. That is not
        // the new plan, so polling carries on until the real one shows.
        let account = Account(plan: "pro", syncResult: false)
        account.afterRefresh = { count, account in
            account.planId = count == 1 ? "free" : (count == 3 ? "unlimited" : "pro")
        }

        let upgrade = await completion(account).completeSubscription()

        XCTAssertEqual(account.refreshes, 3)
        XCTAssertEqual(upgrade.previousPlan, "pro")
        XCTAssertEqual(upgrade.planName, "Unlimited")
    }

    func testPollingForASubscriptionIsBounded() async {
        let account = Account(plan: "free", syncResult: false)
        _ = await completion(account).completeSubscription()

        XCTAssertEqual(account.refreshes, 4, "the webhook that never lands does not hold the app forever")
        XCTAssertEqual(waited, [2, 2, 3, 4, 5])
    }

    func testACreditPackIsAnnouncedWithWhatItAdded() async {
        let account = Account(plan: "pro", packs: 100)
        account.afterRefresh = { count, account in if count == 2 { account.packCreditsAvailable = 350 } }

        let credits = await completion(account).completeCreditPack()

        XCTAssertEqual(credits, 250)
        XCTAssertEqual(account.refreshes, 2, "it stops polling the moment the grant shows")
    }

    func testACreditPackThatNeverLandsAnnouncesNothingAddedAfterABoundedWait() async {
        let account = Account(plan: "pro", packs: 100)
        let credits = await completion(account).completeCreditPack()

        XCTAssertEqual(credits, 0)
        XCTAssertEqual(account.refreshes, 5)
        XCTAssertEqual(waited, [1, 2, 3, 4, 5])
    }
}
