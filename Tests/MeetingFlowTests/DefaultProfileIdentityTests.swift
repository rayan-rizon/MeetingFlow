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
