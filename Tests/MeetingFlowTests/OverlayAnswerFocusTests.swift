import XCTest
import SwiftUI
import MeetingFlowCore
@testable import MeetingFlow

/// The answer-first overlay: the bold opening line reads larger than the body.
final class OverlayAnswerFocusTests: XCTestCase {
    private func fonts(_ text: String, size: CGFloat = 16) throws -> (lead: Font?, body: Font?) {
        let parsed = try XCTUnwrap(FormattedResponseText.attributedAnswer(text))
        let styled = FormattedResponseText.withEmphasisFonts(parsed, size: size, weight: .regular)
        let plain = String(styled.characters)
        let lineBreak = try XCTUnwrap(plain.firstIndex(of: "\n"))
        let leadEnd = try XCTUnwrap(AttributedString.Index(lineBreak, within: styled))
        let bodyStart = try XCTUnwrap(AttributedString.Index(plain.index(after: lineBreak), within: styled))
        return (styled[styled.startIndex..<leadEnd].runs.first?.font,
                styled[bodyStart..<styled.endIndex].runs.first?.font)
    }

    func testBoldOpeningLineIsLargerThanTheBody() throws {
        let result = try fonts("I'd start with a token bucket per user.\n• Refill at a fixed rate.")
        XCTAssertEqual(result.lead, Font.system(size: 16 + FormattedResponseText.leadLineBoost, weight: .semibold))
        XCTAssertNil(result.body, "the body keeps the Text's own font")
    }

    func testPlainParagraphKeepsBodySize() throws {
        // No line break after the opening: nothing is bold, nothing grows.
        let parsed = try XCTUnwrap(FormattedResponseText.attributedAnswer("I led the billing release. We shipped on time."))
        let styled = FormattedResponseText.withEmphasisFonts(parsed, size: 16, weight: .regular)
        XCTAssertTrue(styled.runs.allSatisfy { $0.font == nil })
    }

    func testOpeningLineWithFillInCueStaysBodySize() throws {
        let result = try fonts("I'm proudest of «your project».\nIt mattered because it shipped.")
        XCTAssertNotEqual(result.lead, Font.system(size: 16 + FormattedResponseText.leadLineBoost, weight: .semibold))
    }
}
