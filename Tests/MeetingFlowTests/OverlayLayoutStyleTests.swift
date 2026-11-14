import XCTest
import SwiftUI
@testable import MeetingFlow

final class OverlayLayoutStyleTests: XCTestCase {
    func testUnknownOrEmptyValueFallsBackToClassic() {
        XCTAssertEqual(OverlayLayoutStyle.resolve(""), .classic)
        XCTAssertEqual(OverlayLayoutStyle.resolve("sideways"), .classic)
        XCTAssertEqual(OverlayLayoutStyle.resolve("refined"), .refined)
    }

    func testRefinedBoxesOnlyTheLeadLine() throws {
        let text = "I plan backwards from the deadline. Then I agree scope with everyone involved early."
        let plain = try XCTUnwrap(FormattedResponseText.attributedAnswer(text, highlightsKeyLines: true))
        XCTAssertFalse(plain.runs.contains { $0.backgroundColor != nil })

        let refined = try XCTUnwrap(FormattedResponseText.attributedAnswer(text, highlightsKeyLines: true, underlinesLead: true))
        let underlined = refined.runs.filter { $0.backgroundColor != nil }
        XCTAssertEqual(underlined.count, 1)
        let marked = underlined.map { String(refined[$0.range].characters) }.joined()
        XCTAssertEqual(marked, "I plan backwards from the deadline.")
    }
}
