import XCTest
@testable import MeetingFlow

final class OnboardingFlowTests: XCTestCase {
    func testAuthenticatedSessionAdvancesOnlyFromAuthStep() {
        XCTAssertTrue(OnboardingFlowPolicy.shouldAdvancePastAuth(
            from: .auth,
            isAuthenticated: true
        ))
        XCTAssertFalse(OnboardingFlowPolicy.shouldAdvancePastAuth(
            from: .permissions,
            isAuthenticated: true
        ))
        XCTAssertFalse(OnboardingFlowPolicy.shouldAdvancePastAuth(
            from: .personalize,
            isAuthenticated: true
        ))
    }

    func testUnauthenticatedAuthStepRemainsVisible() {
        XCTAssertFalse(OnboardingFlowPolicy.shouldAdvancePastAuth(
            from: .auth,
            isAuthenticated: false
        ))
    }
}
