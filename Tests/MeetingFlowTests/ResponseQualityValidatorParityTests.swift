import XCTest
@testable import MeetingFlow

/// Parity gate for the ResponseQualityValidator rewire (Rust core vs native).
///
/// Over a representative corpus of response strings the Rust-backed delegating
/// outputs (penalty math, adjustedConfidence, requiresReplacement, isLikelyCutOff,
/// streamCheckpoint health, checkSessionCoherence) MUST EQUAL the native
/// (`*Native`) outputs. These heuristics are deterministic, so the comparison is
/// exact. Native outputs are captured via the kept `*Native` helpers; the public
/// `validate`/`isLikelyCutOff`/`streamCheckpoint`/`checkSessionCoherence` entry
/// points exercise the delegating path.
///
/// Note: language-mismatch detection stays native (NLLanguageRecognizer) and is
/// fed into Rust as a language code, so the corpus uses `expectedLanguage == nil`
/// to keep the comparison fully deterministic (the detection branch is identical
/// in both paths by construction).
final class ResponseQualityValidatorParityTests: XCTestCase {

    private func policy(band: AdaptiveResponseBand, minWords: Int, maxWords: Int) -> AdaptiveResponsePolicy {
        AdaptiveResponsePolicy(
            utteranceIntent: .question,
            band: band,
            minSentences: 1,
            maxSentences: 6,
            minWords: minWords,
            maxWords: maxWords,
            maxOutputTokens: 256,
            prefersBullets: false,
            allowsMultipleParagraphs: true,
            shouldLeadWithDirectAnswer: true,
            speakabilityHint: ""
        )
    }

    /// Representative response corpus exercising every penalty branch.
    private static let responses: [String] = [
        "I led a major database migration that reduced query latency by half and improved overall reliability significantly for the whole platform team.",
        "uh",
        "Certainly! I led the migration project successfully and reduced overall latency considerably for the platform.",
        "I worked at [Company Name] before and managed the [Project] rollout end to end.",
        "I worked extensively on distributed systems and reliability engineering across many large scale production environments globally indeed truly really very",
        "I improved system reliability and reduced latency and",
        "I finished the migration successfully. Then we started another",
        "Use `code here unclosed and never closed it off properly at all here",
        "ERROR: rate limited, no answer was produced for this request at all.",
        "I led a database migration last year quite successfully. My team improved overall system reliability by a wide margin.",
        "What are your greatest strengths? Well, I focus on building reliable systems.",
        "Yes I agree.",
        "two words",
        "this is a fairly short answer here",
        "In practice, I make the trade-offs explicit early, validate with measurable outcomes, and align the team on execution details for the team.",
        "I led a major database migration project successfully. I led a major database migration project successfully.",
        "We improved throughput and then we kept improving throughput and kept on going further and",
        "A complete and well formed answer that ends properly with punctuation and sufficient substance here.",
    ]

    private static let questions: [String] = [
        "tell me about a project you led",
        "describe a complex system you designed recently",
        "what are your greatest strengths",
        "",
    ]

    func testValidateParityWithNative() {
        let bands: [(AdaptiveResponseBand, Int, Int)] = [
            (.micro, 4, 12),
            (.short, 8, 30),
            (.standard, 20, 60),
            (.expanded, 60, 120),
        ]
        for response in Self.responses {
            for question in Self.questions {
                for (band, minW, maxW) in bands {
                    let p = policy(band: band, minWords: minW, maxWords: maxW)
                    let rust = ResponseQualityValidator.validate(
                        response, question: question, policy: p,
                        expectedLanguage: nil, baseConfidence: 0.85
                    )
                    let native = ResponseQualityValidator.validateNative(
                        response, question: question, policy: p,
                        expectedLanguage: nil, baseConfidence: 0.85
                    )
                    let ctx = "band=\(band) q=\(question.prefix(20)) r=\(response.prefix(20))"
                    XCTAssertEqual(rust.lengthAdherencePenalty, native.lengthAdherencePenalty, accuracy: 1e-6, "lengthPenalty \(ctx)")
                    XCTAssertEqual(rust.fillerPenalty, native.fillerPenalty, accuracy: 1e-6, "fillerPenalty \(ctx)")
                    XCTAssertEqual(rust.placeholderPenalty, native.placeholderPenalty, accuracy: 1e-6, "placeholderPenalty \(ctx)")
                    XCTAssertEqual(rust.questionEchoPenalty, native.questionEchoPenalty, accuracy: 1e-6, "echoPenalty \(ctx)")
                    XCTAssertEqual(rust.substancePenalty, native.substancePenalty, accuracy: 1e-6, "substancePenalty \(ctx)")
                    XCTAssertEqual(rust.languageMismatchPenalty, native.languageMismatchPenalty, accuracy: 1e-6, "langPenalty \(ctx)")
                    XCTAssertEqual(rust.truncationPenalty, native.truncationPenalty, accuracy: 1e-6, "truncationPenalty \(ctx)")
                    XCTAssertEqual(rust.totalPenalty, native.totalPenalty, accuracy: 1e-6, "totalPenalty \(ctx)")
                    XCTAssertEqual(rust.adjustedConfidence, native.adjustedConfidence, accuracy: 1e-6, "adjustedConfidence \(ctx)")
                    XCTAssertEqual(rust.requiresReplacement, native.requiresReplacement, "requiresReplacement \(ctx)")
                }
            }
        }
    }

    func testIsLikelyCutOffParityWithNative() {
        let signals = [4, 6, 8]
        let policies: [AdaptiveResponsePolicy?] = [
            nil,
            policy(band: .micro, minWords: 4, maxWords: 12),
            policy(band: .standard, minWords: 20, maxWords: 60),
        ]
        for response in Self.responses {
            for signal in signals {
                for p in policies {
                    for roleplay in [false, true] {
                        let rust = ResponseQualityValidator.isLikelyCutOff(
                            response, minimumWordsForSignal: signal, policy: p, isRolePlay: roleplay)
                        let native = ResponseQualityValidator.isLikelyCutOffNative(
                            response, minimumWordsForSignal: signal, policy: p, isRolePlay: roleplay)
                        XCTAssertEqual(rust, native,
                            "isLikelyCutOff divergence signal=\(signal) hasPolicy=\(p != nil) rp=\(roleplay) r=\(response.prefix(24))")
                    }
                }
            }
        }
    }

    func testStreamCheckpointParityWithNative() {
        // Build longer partials to exercise the 100/150-char windows. No expected
        // language → the native NL detection branch is skipped identically in both.
        let partials: [String] = Self.responses.map { String(repeating: $0 + " ", count: 4) } + [
            String(repeating: "abcde ", count: 40),
            "The quick brown fox jumps over a lazy dog while pondering many varied unrelated philosophical musings about life today everywhere somehow indeed truly here now.",
            "short",
        ]
        for partial in partials {
            for question in Self.questions {
                let rust = ResponseQualityValidator.streamCheckpoint(
                    partial, question: question, expectedLanguage: nil)
                let native = ResponseQualityValidator.streamCheckpointNative(
                    partial, question: question, expectedLanguage: nil)
                XCTAssertEqual(rust, native,
                    "streamCheckpoint divergence q=\(question.prefix(20)) len=\(partial.count)")
            }
        }
    }

    func testCheckSessionCoherenceParityWithNative() {
        let histories: [[String]] = [
            [],
            ["distributed systems reliability latency throughput scaling performance migration database optimization"],
            ["marketing strategy customer engagement campaigns branding awareness conversion funnel analytics revenue"],
            Self.responses,
        ]
        for response in Self.responses {
            for history in histories {
                let rust = ResponseQualityValidator.checkSessionCoherence(
                    newResponse: response, previousResponses: history)
                let native = ResponseQualityValidator.checkSessionCoherenceNative(
                    newResponse: response, previousResponses: history)
                XCTAssertEqual(rust, native, accuracy: 1e-6,
                    "checkSessionCoherence divergence histCount=\(history.count) r=\(response.prefix(24))")
            }
        }
    }
}
