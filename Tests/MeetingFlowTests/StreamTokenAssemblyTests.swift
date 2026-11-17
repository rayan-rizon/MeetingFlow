import XCTest
@testable import MeetingFlow

/// Pins how streamed model output is reassembled.
///
/// This bug shipped three times in three different places — the Rust SSE
/// joiner, the Swift `parts[]` joiner, and the Swift cross-chunk accumulator —
/// because each one independently tried to decide, from the text alone, whether
/// a space belonged at a token boundary. It never can: `th` followed by `e` is
/// identical whether the tokenizer split a word or a space was genuinely
/// dropped. These tests assert the rule that actually holds — streamed deltas
/// are concatenated verbatim — against the real corrupted output users saw.
@MainActor
final class StreamTokenAssemblyTests: XCTestCase {

    // MARK: - The exact answer users saw shredded

    /// Deltas as a model actually emits them: sub-word pieces, with leading
    /// spaces carried on the delta that starts a new word.
    private let deltas = [
        "I", "'", "ve", " spent", " th", "e", " last", " 12",
        " years", " in", " product", " managemen", "t", ",",
        " mostly", " in", " tech", ",", " b", "uilding",
        " everything", " from", " B2B", " Saa", "S", " pla", "tforms",
        " to", " consume", "r", " mobile", " apps", ".",
    ]

    private let expected = "I've spent the last 12 years in product management, mostly in tech, building everything from B2B SaaS platforms to consumer mobile apps."

    private func assemble(_ deltas: [String]) -> String {
        deltas.reduce(into: "") { accumulated, delta in
            ResponseStreamConsumer.appendTokenForTesting(delta, to: &accumulated)
        }
    }

    func testStreamedDeltasReassembleIntoTheOriginalSentence() {
        XCTAssertEqual(assemble(deltas), expected)
    }

    func testNoSpaceIsInsertedInsideASplitWord() {
        // The reported symptoms, one per boundary.
        let cases: [(String, [String])] = [
            ("the", ["th", "e"]),
            ("management", ["managemen", "t"]),
            ("building", ["b", "uilding"]),
            ("SaaS", ["Saa", "S"]),
            ("platforms", ["pla", "tforms"]),
            ("consumer", ["consume", "r"]),
            ("biggest", ["bigge", "st"]),
        ]
        for (word, pieces) in cases {
            XCTAssertEqual(assemble(pieces), word, "\(pieces) must rejoin as \(word)")
        }
    }

    func testAnApostropheDoesNotGainASpaceAfterIt() {
        // "I' ve" — the punctuation-boundary rule was a separate wrong branch
        // from the letter-letter one, so it needs its own guard.
        XCTAssertEqual(assemble(["I", "'", "ve"]), "I've")
        XCTAssertEqual(assemble(["don", "'", "t"]), "don't")
        XCTAssertEqual(assemble(["it", "’", "s"]), "it’s")
    }

    func testProviderSuppliedSpacingIsPreservedExactly() {
        // Deltas carry their own leading spaces; assembly must not add or
        // remove any.
        XCTAssertEqual(assemble(["Hello", " world", "!"]), "Hello world!")
        XCTAssertEqual(assemble(["A", ".", " B", ".", " C", "."]), "A. B. C.")
        XCTAssertEqual(assemble(["line", "\n", "next"]), "line\nnext")
    }

    func testTwoDeltasThatGenuinelyMeetWithoutASpaceAreLeftAlone() {
        // Deliberately asserting the "wrong-looking" result. If a provider ever
        // does drop a space, the fix belongs at the provider boundary, not in a
        // guess here — guessing is what shredded every other word.
        XCTAssertEqual(assemble(["The", "most"]), "Themost")
    }

    func testEmptyDeltasAreHarmless() {
        XCTAssertEqual(assemble(["", "Hi", "", " there", ""]), "Hi there")
        XCTAssertEqual(assemble([]), "")
    }

    // MARK: - Proof the fixture reproduces the real defect

    /// The removed algorithm, kept verbatim as a fixture check.
    ///
    /// Without this, `testStreamedDeltasReassembleIntoTheOriginalSentence`
    /// proves nothing: a delta list that never splits a word would pass under
    /// both the old code and the new. Running the old rule over the same deltas
    /// must reproduce the corruption that was actually reported, which is what
    /// establishes that the fixture is faithful and the fix is the reason the
    /// other tests pass.
    private func assembleWithRemovedAlgorithm(_ deltas: [String]) -> String {
        deltas.reduce(into: "") { accumulated, delta in
            guard !delta.isEmpty else { return }
            if let previous = accumulated.last, let next = delta.first,
               !previous.isWhitespace, !next.isWhitespace {
                let letterBoundary = (previous.isLetter || previous.isNumber)
                    && (next.isLetter || next.isNumber)
                let punctuationBoundary: Bool = {
                    guard let scalar = previous.unicodeScalars.first else { return false }
                    let isPunctuation = CharacterSet.punctuationCharacters.contains(scalar)
                    let isClosingBrace = [")", "]", "}", "\""].contains(previous)
                    return isPunctuation && !isClosingBrace && (next.isLetter || next.isNumber)
                }()
                if letterBoundary || punctuationBoundary { accumulated.append(" ") }
            }
            accumulated.append(delta)
        }
    }

    func testTheseDeltasReallyDidReproduceTheReportedCorruption() {
        let corrupted = assembleWithRemovedAlgorithm(deltas)

        // The exact string from the bug report, character for character.
        XCTAssertEqual(
            corrupted,
            "I' ve spent th e last 12 years in product managemen t, mostly in tech, b uilding everything from B2B Saa S pla tforms to consume r mobile apps."
        )
        // And the fix turns that same input into the correct sentence.
        XCTAssertNotEqual(corrupted, expected)
        XCTAssertEqual(assemble(deltas), expected)
    }

    // MARK: - The within-chunk joiner, split by provenance

    func testStreamedPartsAreJoinedVerbatim() {
        XCTAssertEqual(
            AIProxyClient.joinTextParts(["bigge", "st"], mode: .verbatim),
            "biggest"
        )
        XCTAssertEqual(
            AIProxyClient.joinTextParts(["I", "'", "ve"], mode: .verbatim),
            "I've"
        )
    }

    func testCompletedResponsePartsStillGetBoundaryRepair() {
        // The other entry point keeps repairing, because there its fragments
        // are whole blocks rather than sub-word deltas.
        XCTAssertEqual(
            AIProxyClient.joinTextParts(["The", "most important thing"], mode: .repairWordBoundaries),
            "The most important thing"
        )
    }

    func testImplementationPreviewPreservesIdentifiersAndOperators() async throws {
        let turn = ConversationTurn(
            speaker: .interviewer, text: "Write a Python class for caching.", confidence: 0.95,
            questionCategory: .technical, utteranceIntent: .question
        )
        let answer = "```python\nclass Cache:\n    def __init__(self):\n        self.size = 2 ** 3\n```"
        var rendered = ""
        _ = try await ResponseStreamConsumer(
            responseId: UUID(), turn: turn, policy: .resolve(for: turn, profile: UserProfile()),
            model: .gpt6Luna, isGenerating: { true }, currentStreamingText: { rendered },
            setStreamingText: { rendered = $0 }
        ).consume(AsyncThrowingStream { continuation in
            continuation.yield(.token(answer))
            continuation.yield(.completed(cleanly: true, usage: nil, ttftMs: nil))
            continuation.finish()
        })
        XCTAssertEqual(rendered, answer)
    }
}
