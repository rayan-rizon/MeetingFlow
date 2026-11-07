import XCTest
@testable import MeetingFlow

/// The same accepted-caption cases run against the Windows lane and overlay predicate.
final class OverlayCaptionParityTests: XCTestCase {
    private struct CaptionCase: Decodable {
        let name: String
        let listening: Bool
        let liveText: String
        let committedText: String
        let justCommitted: Bool
        let visible: Bool
    }

    func testAcceptedCaptionHandoffMatchesSharedDesktopCases() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("shared/test-fixtures/overlay-caption-parity.json")
        let cases = try JSONDecoder().decode([CaptionCase].self, from: Data(contentsOf: file))
        XCTAssertFalse(cases.isEmpty)
        for test in cases {
            XCTAssertEqual(CandidateLiveTranscriptPresentation.shouldShowBubble(
                isListening: test.listening,
                suppressionActive: false,
                liveText: test.liveText,
                latestCommittedText: test.committedText,
                justCommitted: test.justCommitted
            ), test.visible, test.name)
        }
    }
}
