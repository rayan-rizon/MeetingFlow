import XCTest
import SwiftUI
@testable import MeetingFlow

final class FillInCueRenderingTests: XCTestCase {
    func testCueIsHighlightedAndTheRestOfTheSentenceIsNot() throws {
        let attributed = try XCTUnwrap(FormattedResponseText.attributedAnswer("I studied at «your university» in the city."))
        let plain = String(attributed.characters)
        let cue = try XCTUnwrap(plain.range(of: "«your university»"))
        let lower = try XCTUnwrap(AttributedString.Index(cue.lowerBound, within: attributed))
        let upper = try XCTUnwrap(AttributedString.Index(cue.upperBound, within: attributed))
        XCTAssertNotNil(attributed[lower..<upper].backgroundColor)

        let rest = try XCTUnwrap(plain.range(of: "I studied at"))
        let restLower = try XCTUnwrap(AttributedString.Index(rest.lowerBound, within: attributed))
        let restUpper = try XCTUnwrap(AttributedString.Index(rest.upperBound, within: attributed))
        XCTAssertNil(attributed[restLower..<restUpper].backgroundColor)
    }

    func testTextWithoutCuesIsUnchanged() throws {
        let attributed = try XCTUnwrap(FormattedResponseText.attributedAnswer("A normal answer."))
        XCTAssertEqual(String(attributed.characters), "A normal answer.")
    }
}
