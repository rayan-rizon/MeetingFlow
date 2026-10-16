import XCTest
@testable import MeetingFlow

final class SubscriptionPlanDisplayTests: XCTestCase {
    func testUnlimitedLegacyIDUsesPremiumLabel() {
        XCTAssertEqual(
            SubscriptionService.displayName(forPlanID: "unlimited", storedName: "Premium"),
            "Premium"
        )
    }

    func testKnownPlanLabelsDoNotDependOnProCapabilityFlag() {
        XCTAssertEqual(SubscriptionService.displayName(forPlanID: "pro"), "Pro")
        XCTAssertEqual(SubscriptionService.displayName(forPlanID: "unlimited"), "Premium")
        XCTAssertNotEqual(
            SubscriptionService.displayName(forPlanID: "unlimited"),
            "Pro"
        )
    }

    func testUnknownPlanRetainsServerDisplayName() {
        XCTAssertEqual(
            SubscriptionService.displayName(forPlanID: "team", storedName: "Team"),
            "Team"
        )
    }
    func testPublishedAnnualAmountOverridesMonthlyFormula() throws {
        let data = Data("""
        {"id":"pro","name":"Pro","price_usd_cents":1799,"price_usd_annual_cents":18001,
         "price_bdt_cents":0,"credit_limit":2500,"usage_limit_minutes":250,
         "allowed_models":[],"max_languages":10,"max_history_sessions":10}
        """.utf8)
        let plan = try JSONDecoder().decode(PlanRow.self, from: data)
        XCTAssertEqual(plan.annualPriceUsdCents, 18001)
        let restored = try JSONDecoder().decode(PlanRow.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(restored.annualPriceUsdCents, 18001)
    }

}
