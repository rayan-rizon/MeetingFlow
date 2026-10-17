import XCTest
import SwiftUI
@testable import MeetingFlow

final class AnswerLeadLineTests: XCTestCase {
    private func leadIntent(_ text: String, lead: String) throws -> InlinePresentationIntent? {
        let attributed = try XCTUnwrap(FormattedResponseText.attributedAnswer(text))
        let plain = String(attributed.characters)
        let range = try XCTUnwrap(plain.range(of: lead))
        let lower = try XCTUnwrap(AttributedString.Index(range.lowerBound, within: attributed))
        let upper = try XCTUnwrap(AttributedString.Index(range.upperBound, within: attributed))
        return attributed[lower..<upper].runs.first?.inlinePresentationIntent
    }

    func testFinishedShortOpeningLineIsBold() throws {
        let intent = try leadIntent("Start with impact.\n\n• Confirm users.", lead: "Start with impact.")
        XCTAssertEqual(intent, .stronglyEmphasized)
    }

    func testLineStillStreamingStaysRegular() throws {
        XCTAssertNil(try leadIntent("Start with impact and", lead: "Start with impact and"))
    }

    func testLongOpeningParagraphStaysRegular() throws {
        let long = String(repeating: "word ", count: 40)
        XCTAssertNil(try leadIntent(long + "\nMore.", lead: "word word"))
    }

    func testBulletOpeningStaysRegular() throws {
        XCTAssertNil(try leadIntent("- First point\n- Second", lead: "First point"))
    }

    func testModelStyledLineIsLeftAlone() throws {
        let intent = try leadIntent("Use **rollback** first.\nThen verify.", lead: "Use ")
        XCTAssertNil(intent)
    }
}
