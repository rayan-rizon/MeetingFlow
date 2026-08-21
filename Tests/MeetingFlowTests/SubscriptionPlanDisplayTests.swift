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
}
