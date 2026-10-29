import XCTest
@testable import MeetingFlow

/// After an AI request the app re-reads only the balance; anything beyond
/// spending must fall back to the full account refresh.
final class UsageRefreshScopeTests: XCTestCase {
    private func status(_ overrides: [String: Any] = [:]) throws -> CreditStatusRow {
        var fields: [String: Any] = [
            "plan_id": "pro", "subscription_status": "active", "in_payment_grace": false,
            "period_start": "2026-10-01T00:00:00+00:00", "resets_at": "2026-11-01T00:00:00+00:00",
            "credit_limit": 2500, "credits_used": 100.0, "allowance_remaining": 2400.0,
            "pack_credits": 250.0, "overdraft_credits": 0.0, "overdraft_limit": 50.0,
            "total_available": 2650.0, "is_exhausted": false,
        ]
        fields.merge(overrides) { $1 }
        let data = try JSONSerialization.data(withJSONObject: fields)
        return try JSONDecoder().decode(CreditStatusRow.self, from: data)
    }

    func testSpendingAloneKeepsTheLightRefresh() throws {
        let before = try status()
        let after = try status([
            "credits_used": 101.5, "allowance_remaining": 2398.5, "pack_credits": 249.0,
            "overdraft_credits": 0.5, "total_available": 2647.5,
        ])
        XCTAssertTrue(SubscriptionService.usageRefreshSuffices(previous: before, current: after))
        XCTAssertTrue(SubscriptionService.usageRefreshSuffices(previous: before, current: before))
    }

    func testRunningOutKeepsTheLightRefresh() throws {
        let after = try status(["credits_used": 2500.0, "allowance_remaining": 0.0,
                                "pack_credits": 0.0, "total_available": 0.0, "is_exhausted": true])
        XCTAssertTrue(SubscriptionService.usageRefreshSuffices(previous: try status(), current: after))
    }

    func testAccountChangesNeedTheFullRefresh() throws {
        let before = try status()
        let changes: [[String: Any]] = [
            ["plan_id": "premium"],
            ["subscription_status": "past_due"],
            ["in_payment_grace": true],
            ["grace_ends_at": "2026-11-07T00:00:00+00:00"],
            ["period_start": "2026-11-01T00:00:00+00:00"],
            ["resets_at": "2026-12-01T00:00:00+00:00"],
            ["credit_limit": 5000],
            ["overdraft_limit": 100.0],
            // A purchase or an auto top-up.
            ["pack_credits": 500.0],
        ]
        for change in changes {
            XCTAssertFalse(
                SubscriptionService.usageRefreshSuffices(previous: before, current: try status(change)),
                "\(change) must trigger the full refresh"
            )
        }
    }
}
