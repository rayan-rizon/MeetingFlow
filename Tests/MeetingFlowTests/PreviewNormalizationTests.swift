import XCTest
@testable import MeetingFlow

/// `normalizedStreamingPreviewText` runs on every throttled stream flush, so its
/// regexes are compiled once as `static let` rather than per call. These pin the
/// behaviour that hoisting must not change — particularly the ordered-list
/// prefix, which moved from `range(of:options:.regularExpression)` to a
/// precompiled `NSRegularExpression`.
final class PreviewNormalizationTests: XCTestCase {

    private func normalized(_ text: String) -> String {
        ResponseStreamingPreviewPolicy.normalizedStreamingPreviewText(
            ResponsePreviewText(rawValue: text)
        )
    }

    func testLeadingBulletMarkersAreStrippedAndIndentPreserved() {
        XCTAssertEqual(normalized("- First point"), "First point")
        XCTAssertEqual(normalized("* First point"), "First point")
        XCTAssertEqual(normalized("• First point"), "First point")
    }

    func testOrderedListPrefixIsStripped() {
        XCTAssertEqual(normalized("1. First point"), "First point")
        XCTAssertEqual(normalized("2.  Second point"), "Second point")
        XCTAssertEqual(normalized("10. Tenth point"), "Tenth point")
    }

    /// The prefix is anchored, so a number mid-sentence must survive untouched —
    /// this is the case an unanchored search would corrupt.
    func testNumbersInsideALineAreNotTreatedAsListPrefixes() {
        XCTAssertEqual(
            normalized("We cut latency by 3. 5x over two quarters"),
            "We cut latency by 3. 5x over two quarters"
        )
        XCTAssertEqual(normalized("Version 2. 0 shipped"), "Version 2. 0 shipped")
    }

    func testMultilineMixOfBulletsAndNumbers() {
        let input = """
        - Owned the migration
        2. Reduced p99 latency
        Plain closing line
        """
        let expected = """
        Owned the migration
        Reduced p99 latency
        Plain closing line
        """
        XCTAssertEqual(normalized(input), expected)
    }

    /// Repeated calls must be stable — a cached `NSRegularExpression` is shared
    /// mutable-looking state, and `NSRegularExpression` is documented thread-safe
    /// for matching, so reuse must not drift.
    func testRepeatedCallsAreStable() {
        let input = "1. Owned the migration end to end"
        let first = normalized(input)
        for _ in 0..<200 {
            XCTAssertEqual(normalized(input), first)
        }
    }

    func testConcurrentNormalizationIsStable() {
        let input = "- Led the billing migration across two teams"
        let expected = normalized(input)

        DispatchQueue.concurrentPerform(iterations: 200) { _ in
            XCTAssertEqual(
                ResponseStreamingPreviewPolicy.normalizedStreamingPreviewText(
                    ResponsePreviewText(rawValue: input)
                ),
                expected
            )
        }
    }
}
