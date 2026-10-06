import XCTest
@testable import MeetingFlow

final class ProfileMutationContextTests: XCTestCase {
    func testPickerAndParserContextRejectAccountProfileAndRoundTripChanges() {
        let original = ProfileMutationContext(generation: UUID(), profileID: UUID(), userID: "account-a")
        XCTAssertEqual(original, original)
        XCTAssertNotEqual(original, ProfileMutationContext(generation: original.generation, profileID: original.profileID, userID: "account-b"))
        XCTAssertNotEqual(original, ProfileMutationContext(generation: original.generation, profileID: UUID(), userID: original.userID))
        XCTAssertNotEqual(original, ProfileMutationContext(generation: UUID(), profileID: original.profileID, userID: original.userID))
        XCTAssertNotEqual(original, ProfileMutationContext(generation: original.generation, profileID: original.profileID, userID: nil))
    }
}
