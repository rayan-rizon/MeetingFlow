import XCTest
@testable import MeetingFlow

final class CreditRunwayTests: XCTestCase {
    func testAFullSmallPlanStartsTheMonthNormal() {
        XCTAssertEqual(CreditRunway.level(remainingCredits: 120, creditLimit: 120), .normal)
    }

    func testFreeTurnsLowThenCriticalAsMeetingTimeRunsOut() {
        XCTAssertEqual(CreditRunway.level(remainingCredits: 55, creditLimit: 120), .low)      // ~12 min, 46%
        XCTAssertEqual(CreditRunway.level(remainingCredits: 25, creditLimit: 120), .critical) // ~6 min, 21%
    }

    func testALargePlanStaysNormalWhileHoursRemain() {
        // 70% used on Premium is still ~6 h of meetings.
        XCTAssertEqual(CreditRunway.level(remainingCredits: 1650, creditLimit: 5500), .normal)
        XCTAssertEqual(CreditRunway.level(remainingCredits: 1000, creditLimit: 5500), .low)
        XCTAssertEqual(CreditRunway.level(remainingCredits: 200, creditLimit: 5500), .critical)
    }

    func testUnlimitedIsNeverAWarning() {
        XCTAssertEqual(CreditRunway.level(remainingCredits: 0, creditLimit: -1), .normal)
    }
}
