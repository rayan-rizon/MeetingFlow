import XCTest
@testable import MeetingFlow

/// Parity gate for the TemplateLibrary matcher rewire (Rust core vs native).
/// Tie-robust: Swift's `max(by:)` over Dictionary.values is order-nondeterministic,
/// so on equal-score ties Rust and native may pick different (equally-valid)
/// templates. We therefore assert both are nil, or both have the SAME keyword
/// match score against the question — which catches real divergence while
/// tolerating arbitrary tie-breaks.
final class TemplateLibraryParityTests: XCTestCase {

    private func score(_ question: String, _ t: TemplateLibrary.Template) -> Int {
        let words = Set(question.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { $0.count > 3 })
        let keywords = Set(t.keywords.map { $0.lowercased() })
        return words.filter { keywords.contains($0) }.count
    }

    func testFindBestMatchParityWithNative() {
        let lib = TemplateLibrary.shared
        let corpus = [
            "Tell me about a time you led a team through a difficult project",
            "What is your greatest weakness and how do you manage it",
            "Why do you want to work at this company",
            "Describe a conflict you had with a coworker and how you resolved it",
            "How do you handle stress and pressure during deadlines",
            "Walk me through how you designed a scalable system",
            "What are your salary expectations for this role",
            "zzzz qqqq vvvv nonsense gibberish tokens here",
            "Tell me about yourself and your background",
            "How would you handle a disagreement with your manager",
        ]
        for q in corpus {
            let rust = lib.findBestMatch(for: q)
            let native = lib.findBestMatchNative(for: q)
            switch (rust, native) {
            case (nil, nil):
                continue
            case let (r?, n?):
                XCTAssertEqual(score(q, r), score(q, n),
                               "match-score divergence for: \(q) (rust=\(r.id) native=\(n.id))")
            default:
                XCTFail("nil-mismatch for: \(q) — rust=\(String(describing: rust?.id)) native=\(String(describing: native?.id))")
            }
        }
    }
}
