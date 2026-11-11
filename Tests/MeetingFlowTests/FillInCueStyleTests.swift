import XCTest
import AppKit
import SwiftUI
@testable import MeetingFlow

/// The «your name» cue: the brackets are the mark that says "say your own
/// answer here", so they must be the strongest thing in the cue, not the dimmest.
final class FillInCueStyleTests: XCTestCase {
    private func runs(_ text: String) -> [(String, AttributedString.Runs.Run)] {
        let attributed = FormattedResponseText.attributedAnswer(text)!
        return attributed.runs.map { (String(attributed[$0.range].characters), $0) }
    }

    /// The colour as drawn in dark appearance (what the overlay uses), as RGBA.
    private func darkRGBA(_ color: Color?) -> [CGFloat]? {
        guard let color else { return nil }
        var out: [CGFloat]?
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
            guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
            out = [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
        }
        return out
    }

    func testBracketsAreFullStrengthBrandOrangeAndSemibold() {
        let all = runs("I'm «your name», nice to meet you.")
        let brackets = all.filter { $0.0 == "«" || $0.0 == "»" }
        XCTAssertEqual(brackets.count, 2)
        for (_, run) in brackets {
            let rgba = darkRGBA(run.foregroundColor)
            XCTAssertEqual(rgba?[3] ?? 0, 1, accuracy: 0.001, "no opacity dimming")
            XCTAssertEqual(rgba?[0] ?? 0, 0xFF / 255.0, accuracy: 0.01)
            XCTAssertEqual(rgba?[1] ?? 0, 0x9D / 255.0, accuracy: 0.01)
            XCTAssertTrue(run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        }
    }

    /// A wash of 0.08 measured 1.09:1 against the overlay: invisible. The cue
    /// has to be seen at a glance while the speaker is already talking.
    func testTheWashBehindACueIsVisibleAndTheWordsStayFullStrength() {
        let words = runs("I'm «your name», nice to meet you.").first { $0.0.contains("your name") }
        let wash = darkRGBA(words?.1.backgroundColor)
        XCTAssertGreaterThanOrEqual(wash?[3] ?? 0, 0.25, "wash strong enough to see")
        XCTAssertLessThanOrEqual(wash?[3] ?? 1, 0.40, "but still behind the words, not a button")
        // The system's own primary label (0.85 alpha in dark), not dimmed further.
        XCTAssertGreaterThanOrEqual(darkRGBA(words?.1.foregroundColor)?[3] ?? 0, 0.84)
    }

    func testTheWordsInsideTheCueAreNotOrange() {
        let words = runs("I'm «your name», nice to meet you.").first { $0.0.contains("your name") }
        XCTAssertNotNil(words)
        let rgba = darkRGBA(words?.1.foregroundColor)
        XCTAssertLessThan((rgba?[0] ?? 0) - (rgba?[2] ?? 0), 0.05, "body-coloured, not orange")
        XCTAssertNil(words?.1.inlinePresentationIntent, "words keep body weight")
    }
}
