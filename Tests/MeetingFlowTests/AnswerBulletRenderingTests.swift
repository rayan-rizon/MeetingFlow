import XCTest
@testable import MeetingFlow

/// Bulleted answers must keep one bullet per line on screen.
final class AnswerBulletRenderingTests: XCTestCase {
    private func rendered(_ text: String) -> String {
        FormattedResponseText.attributedAnswer(text).map { String($0.characters) } ?? ""
    }

    func testMarkdownListKeepsLineBreaksAndMarkers() {
        XCTAssertEqual(
            rendered("Your people skills help.\n- Being a role model matters.\n- Add one example."),
            "Your people skills help.\n• Being a role model matters.\n• Add one example."
        )
    }

    func testInlineBulletsMoveOntoTheirOwnLines() {
        XCTAssertEqual(
            rendered("Your people skills help customers. • Being a role model matters. • Add one concrete example."),
            "Your people skills help customers.\n• Being a role model matters.\n• Add one concrete example."
        )
    }

    func testBoldStillRendersAndHyphensInProseSurvive() {
        XCTAssertEqual(rendered("A **well-known** trade-off.\n* One\n•Two"), "A well-known trade-off.\n• One\n• Two")
    }

    func testHyphenBulletsRunOnAfterASentenceMoveOntoTheirOwnLines() {
        XCTAssertEqual(
            rendered("I'd use a token bucket per client. - Each request consumes a token. - Refill at a set rate."),
            "I'd use a token bucket per client.\n• Each request consumes a token.\n• Refill at a set rate."
        )
    }
}
