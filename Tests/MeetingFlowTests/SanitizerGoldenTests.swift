import XCTest
@testable import MeetingFlow

/// Byte-exact golden harness for `ResponseOutputSanitizer.sanitize`. This output
/// is the literal text shown to the user, so the Rust port must reproduce the
/// live Swift sanitizer EXACTLY. Golden captured from the native implementation
/// before the Rust rewire; the rewire must keep it byte-for-byte.
///
/// Regenerate after an INTENTIONAL sanitizer change:
///   MEETINGFLOW_REGEN_GOLDEN=1 swift test --filter SanitizerGoldenTests
final class SanitizerGoldenTests: XCTestCase {

    /// Corpus exercising every transform: error text, CoT/delimiter blocks,
    /// XML reasoning tags, HTML comments, meta-commentary lines, placeholder
    /// tokens, blank-line collapse, camelCase + common mergers, split proper
    /// nouns, percentage repair, bullet repair, and empty→fallback.
    static let corpus: [String] = [
        "I led the migration to a new database and reduced latency by 30%.",
        "ERROR: rate limited\nHere is the actual answer.",
        "[GENERATION_FAILED]: No response from Gemini API within 90s",
        "<thinking>let me reason</thinking>The real answer follows.",
        "Before<!-- hidden\nmulti-line -->After here we go.",
        "Self-correction: rephrase this\nActually, the answer is here.\nFinal line.",
        "Use [mention a specific metric] and [Insert Company Name] in your reply.",
        "First paragraph.\n\n\n\nSecond paragraph after big gap.",
        "We shipped thekey feature and it isgoingwell directlydrive results.",
        "I used postgre sql and mongo db with graph ql on git hub.",
        "We improved by 4 5% and then 3 0% more overall.",
        "-First bullet without space\n-Second bullet",
        "Revised approach: do X\nWait, reconsider Y\nHmm, actually Z is the answer.",
        "<reasoning>internal</reasoning>\n<!-- note -->\nClean output line.",
        "   \n\n   ",
        "A normal sentence with no artifacts at all, fully clean.",
    ]

    func testIdentifiersAndBrandNamesAreNotSplit() {
        let text = "Use useEffect, not useLayoutEffect, for JavaScript data on a WebSocket with DynamoDB."
        XCTAssertEqual(ResponseOutputSanitizer.sanitize(text), text)
        XCTAssertEqual(ResponseOutputSanitizer.sanitize("It was myExperience with `isLoading`."), "It was my Experience with `isLoading`.")
        XCTAssertFalse(ResponseQualityValidator.hasTextIntegrityIssues(text))
    }

    func testSanitizerOutputMatchesGolden() throws {
        var snapshot = ""
        for (i, input) in Self.corpus.enumerated() {
            let out = ResponseOutputSanitizer.sanitize(input)
            snapshot += "==================== CASE \(i) ====================\n"
            snapshot += "--- INPUT ---\n\(input)\n--- OUTPUT ---\n\(out)\n\n"
        }

        let goldenURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Golden/SanitizerOutputs.golden.txt")

        if ProcessInfo.processInfo.environment["MEETINGFLOW_REGEN_GOLDEN"] == "1" {
            try FileManager.default.createDirectory(
                at: goldenURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try snapshot.write(to: goldenURL, atomically: true, encoding: .utf8)
            print("WROTE SANITIZER GOLDEN: \(goldenURL.path) (\(snapshot.count) chars)")
            return
        }

        guard let golden = try? String(contentsOf: goldenURL, encoding: .utf8) else {
            XCTFail("Golden missing at \(goldenURL.path). Generate with MEETINGFLOW_REGEN_GOLDEN=1.")
            return
        }
        if golden != snapshot {
            let g = Array(golden), s = Array(snapshot)
            var i = 0
            while i < min(g.count, s.count) && g[i] == s[i] { i += 1 }
            let from = max(0, i - 80)
            XCTFail("""
            Sanitizer output diverged from golden at char \(i) (golden \(g.count), actual \(s.count)).
            --- GOLDEN ---
            \(String(g[from..<min(g.count, i + 80)]))
            --- ACTUAL ---
            \(String(s[from..<min(s.count, i + 80)]))
            """)
        }
    }
}
