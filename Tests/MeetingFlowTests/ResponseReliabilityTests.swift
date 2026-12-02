import XCTest
@testable import MeetingFlow
import MeetingFlowCore

final class AIProxyClientParserTests: XCTestCase {

    func testParseSSEChunkJoinsAllContentParts() async {
        let json = """
        {
          "candidates": [
            {
              "content": {
                "parts": [
                  { "text": "I tend to be more on the observant side, " },
                  { "text": "preferring to listen first." }
                ]
              }
            }
          ],
          "usageMetadata": {
            "promptTokenCount": 42,
            "candidatesTokenCount": 21,
            "totalTokenCount": 63
          }
        }
        """

        let parsed = await AIProxyClient.shared.parseSSEChunk(json)

        XCTAssertEqual(parsed?.text, "I tend to be more on the observant side, preferring to listen first.")
        XCTAssertEqual(parsed?.usage?.totalTokenCount, 63)
    }

    func testParseNonStreamingResponseJoinsAllContentParts() async throws {
        let data = Data("""
        {
          "candidates": [
            {
              "content": {
                "parts": [
                  { "text": "Clear communication matters because " },
                  { "text": "it helps teams stay aligned." }
                ]
              }
            }
          ],
          "usage_metadata": {
            "prompt_token_count": 31,
            "candidates_token_count": 17,
            "total_token_count": 48
          }
        }
        """.utf8)

        let parsed = try await AIProxyClient.shared.parseNonStreamingResponse(data)

        XCTAssertEqual(parsed.text, "Clear communication matters because it helps teams stay aligned.")
        XCTAssertEqual(parsed.usage?.promptTokenCount, 31)
    }

    func testParseSSEChunkPreservesProviderWordBoundaryVerbatim() async {
        let json = """
        {
          "candidates": [
            {
              "content": {
                "parts": [
                  { "text": "The" },
                  { "text": "most important thing is reliability." }
                ]
              }
            }
          ]
        }
        """

        let parsed = await AIProxyClient.shared.parseSSEChunk(json)
        // Streaming parts are deltas, so inserting a guessed separator here
        // would also corrupt legitimate sub-word splits such as `th` + `e`.
        XCTAssertEqual(parsed?.text, "Themost important thing is reliability.")
    }

    func testParseNonStreamingResponsePreservesPunctuationAndContractions() async throws {
        let data = Data("""
        {
          "candidates": [
            {
              "content": {
                "parts": [
                  { "text": "(" },
                  { "text": "Client-friendly" },
                  { "text": ")" },
                  { "text": " " },
                  { "text": "I'm" },
                  { "text": " ready." }
                ]
              }
            }
          ]
        }
        """.utf8)

        let parsed = try await AIProxyClient.shared.parseNonStreamingResponse(data)
        XCTAssertEqual(parsed.text, "(Client-friendly) I'm ready.")
    }

    func testParseSSEChunkPreservesProviderBulletBoundaryVerbatim() async {
        let json = """
        {
          "candidates": [
            {
              "content": {
                "parts": [
                  { "text": "-" },
                  { "text": "First point" }
                ]
              }
            }
          ]
        }
        """

        let parsed = await AIProxyClient.shared.parseSSEChunk(json)
        // The provider owns whitespace between streamed deltas. Boundary
        // repair is reserved for completed, non-streaming response parts.
        XCTAssertEqual(parsed?.text, "-First point")
    }
}

final class ResponseAlternativeParserTests: XCTestCase {
    func testParsesDashSeparatedAlternatives() {
        let response = """
        First answer with enough substance.
        ---
        Second answer with enough substance.
        """

        XCTAssertEqual(
            ResponseAlternativeParser(response: response).parse(),
            [
                "First answer with enough substance.",
                "Second answer with enough substance.",
            ]
        )
    }

    func testParsesLegacyAlternativeLabels() {
        let response = """
        A1: First answer with enough substance.
        Still first.
        A2: Second answer with enough substance.
        """

        XCTAssertEqual(
            ResponseAlternativeParser(response: response).parse(),
            [
                "First answer with enough substance.\nStill first.",
                "Second answer with enough substance.",
            ]
        )
    }

    func testFallsBackToWholeResponseWhenNoAlternativeMarkersExist() {
        let response = "One complete answer without separators."

        XCTAssertEqual(ResponseAlternativeParser(response: response).parse(), [response])
    }

    func testValidationDropsShortAndNearDuplicateAlternatives() {
        let alternatives = [
            "Too short",
            "A detailed alternative answer with enough substance for display.",
            "A detailed alternative answer with enough substance for display!",
            "A second distinct answer with enough substance for display.",
        ]

        XCTAssertEqual(
            ResponseAlternativeParser(response: alternatives.joined(separator: "\n---\n")).validated(),
            [
                "A detailed alternative answer with enough substance for display.",
                "A second distinct answer with enough substance for display.",
            ]
        )
    }

    /// Alternatives cost a credit and are only ever generated when the user taps
    /// "Generate alternates". Handing back a reworded copy of the answer they
    /// already have spends that credit for nothing, so the primary is seeded
    /// into the parse and falls under the same >90% overlap rule the core
    /// already applies between alternatives.
    func testAVariantThatMerelyRewordsThePrimaryIsNotSoldAsAnAlternative() {
        let primary = "I led the migration to a queue-backed pipeline and cut p99 latency by half."
        // Differs only in trailing punctuation — the exact-equality check this
        // replaced let this through.
        let echo = primary + "!"
        let distinct = "I focused on the rollout plan first, then measured the latency win afterwards."

        let seeded = "\(primary)\n---\n\(echo)\n---\n\(distinct)"
        let parts = ResponseAlternativeParser(response: seeded)
            .validated()
            .filter { $0 != primary }

        XCTAssertEqual(parts, [distinct], "an echo of the primary must not be offered as a variant")
    }

    func testSeedingThePrimaryStillKeepsGenuinelyDifferentAlternatives() {
        let primary = "I stabilised the service by adding backpressure at the ingest boundary."
        let first = "I started from the incident timeline and worked backwards to the root cause."
        let second = "My instinct was to shed load early rather than let the queue grow unbounded."

        let seeded = "\(primary)\n---\n\(first)\n---\n\(second)"
        let parts = ResponseAlternativeParser(response: seeded)
            .validated()
            .filter { $0 != primary }

        XCTAssertEqual(parts, [first, second])
    }

    /// The seeding trick relies on the primary surviving validation so it can be
    /// filtered back out by identity. Below the length floor it is dropped, and
    /// the caller must not seed — otherwise a real alternative is silently lost.
    func testAPrimaryBelowTheLengthFloorWouldBeDroppedByValidation() {
        let shortPrimary = "Yes, exactly."
        XCTAssertLessThan(shortPrimary.count, ResponseAlternativeParser.defaultMinimumLength)

        let alternative = "A fully formed alternative answer with enough substance to display."
        let parts = ResponseAlternativeParser(response: "\(shortPrimary)\n---\n\(alternative)").validated()

        XCTAssertEqual(parts, [alternative])
        XCTAssertFalse(parts.contains(shortPrimary))
    }
}

@MainActor
final class ResponseManagerReliabilityTests: XCTestCase {

    private let manager = ResponseManager.shared

    func testOnlyTransientModelOverloadUsesTheNonStreamingRecoveryPath() {
        XCTAssertTrue(
            ResponseTransientRecoveryPolicy.shouldAttemptNonStreamingFallback(for: .modelOverloaded)
        )
        XCTAssertFalse(
            ResponseTransientRecoveryPolicy.shouldAttemptNonStreamingFallback(
                for: .rateLimitExceeded(retryAfter: 60)
            )
        )
        XCTAssertFalse(
            ResponseTransientRecoveryPolicy.shouldAttemptNonStreamingFallback(for: .invalidAPIKey)
        )
        XCTAssertEqual(ResponseTransientRecoveryPolicy.nonStreamingRecoveryAttempts, 2)
    }

    override func tearDown() async throws {
        manager.replaceStateForTesting(currentResponse: nil, responseHistory: [])
        try await super.tearDown()
    }

    func testRestoredResponseHistoryHasBoundedDisplayWindow() {
        let restored = (0..<205).map { index in
            AIResponse(
                text: "Answer \(index)",
                questionText: "Question \(index)",
                model: .gpt6Luna
            )
        }

        manager.restoreResponses(restored)

        XCTAssertEqual(manager.responseHistory.count, 200)
        XCTAssertEqual(manager.responseHistory.first?.text, "Answer 5")
        XCTAssertEqual(manager.currentResponse?.text, "Answer 204")
    }

    func testIncompleteStreamIsNotAcceptedAsFinal() {
        XCTAssertFalse(ResponseStreamingPreviewPolicy.shouldAcceptCompletedStream(
            ResponseCompletedStream(fullText: "Partial answer", finishedCleanly: false)
        ))
        XCTAssertTrue(ResponseStreamingPreviewPolicy.shouldAcceptCompletedStream(
            ResponseCompletedStream(fullText: "Complete answer", finishedCleanly: true)
        ))
    }

    /// A drafted answer marks assumed words with «…» and models write the full stop
    /// inside the mark. A closing mark is a closing quote, not a missing sentence end.
    func testAClosingMarkIsTransparentToSentenceEndChecks() {
        let marked = "While analyzing the spring launch, «I focused too much on the overall email results and did not break them down enough to see which parts of the campaign differed. I went back and separated the results into clearer comparisons.»"
        XCTAssertTrue(ResponseStreamingPreviewPolicy.hasTerminalEnding(ResponsePreviewText(rawValue: marked)))
        XCTAssertTrue(ResponseStreamingPreviewPolicy.shouldAcceptCompletedStream(
            ResponseCompletedStream(fullText: marked, finishedCleanly: false)))
        XCTAssertEqual(MeetingFlowCore.truncateToLastCompleteSentence(text: marked), marked)
        XCTAssertFalse(MeetingFlowCore.qualityIsLikelyCutOff(responseText: marked, minimumWordsForSignal: 6,
            isBrief: false, isRolePlay: false, hasPolicy: false))
        // The cut never lands inside a mark.
        XCTAssertEqual(MeetingFlowCore.truncateToLastCompleteSentence(text: "I started simple. «I then split the results. That taught"), "I started simple.")
        XCTAssertEqual(AIProxyClient.joinTextParts(["I compared them.»", "Later I shared it"], mode: .repairWordBoundaries), "I compared them.» Later I shared it")
    }

    /// Bengali, Hindi, Chinese, Japanese and Arabic answers end in their own full
    /// stop. Reading only `. ! ?` held a finished Micro answer back as unfinished.
    func testEverySentenceTerminatorEndsAPreview() {
        for ending in ["আমি এটা করেছি।", "मैंने यह किया है॥", "我已经完成了。", "完了しました！", "هل فعلت ذلك؟", "یہ کیا ہے۔"] {
            XCTAssertTrue(ResponseStreamingPreviewPolicy.hasTerminalEnding(ResponsePreviewText(rawValue: ending)), ending)
        }
        XCTAssertFalse(ResponseStreamingPreviewPolicy.hasTerminalEnding(ResponsePreviewText(rawValue: "আমি এটা করেছি")))
    }

    func testShortVisibleFlashPreviewArmsTimeoutRecovery() {
        XCTAssertTrue(
            ResponseManager.shouldArmStreamTimeout(
                textLength: 7,
                hasRenderedPreview: true,
                model: .gpt6Luna
            )
        )
        XCTAssertFalse(
            ResponseManager.shouldArmStreamTimeout(
                textLength: 7,
                hasRenderedPreview: false,
                model: .gpt6Luna
            )
        )
    }

    func testStreamingPreviewNormalizationRemovesTransientListMarkers() {
        XCTAssertEqual(
            ResponseStreamingPreviewPolicy.normalizedStreamingPreviewText(
                ResponsePreviewText(rawValue: "- I'm ready to help.")
            ),
            "I'm ready to help."
        )
        XCTAssertEqual(
            ResponseStreamingPreviewPolicy.normalizedStreamingPreviewText(
                ResponsePreviewText(rawValue: "-That's a great tip.")
            ),
            "That's a great tip."
        )
        XCTAssertEqual(
            ResponseStreamingPreviewPolicy.normalizedStreamingPreviewText(
                ResponsePreviewText(rawValue: "1. Start with the user problem.")
            ),
            "Start with the user problem."
        )
    }

    func testStreamingPreviewSuppressesGenericAcknowledgementBeforeFinalResponse() {
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "Sure that throughout the interview you have good posture, you smile and you demonstrate really good manners.",
            confidence: 0.95,
            questionCategory: .unknown,
            utteranceIntent: .statement
        )
        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: UserProfile(length: .concise))

        XCTAssertFalse(
            ResponseStreamingPreviewPolicy.shouldDisplayStreamingPreview(ResponseStreamingPreviewRequest(
                text: ResponsePreviewText(rawValue: "Got it."),
                question: turn.text,
                expectedLanguage: "en",
                policy: policy
            ))
        )
        XCTAssertFalse(
            ResponseStreamingPreviewPolicy.shouldDisplayStreamingPreview(ResponseStreamingPreviewRequest(
                text: ResponsePreviewText(rawValue: "Absolutely, I'll keep that in mind."),
                question: turn.text,
                expectedLanguage: "en",
                policy: policy
            ))
        )
        XCTAssertTrue(
            ResponseStreamingPreviewPolicy.shouldDisplayStreamingPreview(ResponseStreamingPreviewRequest(
                text: ResponsePreviewText(rawValue: "Absolutely, I'll keep that in mind throughout the interview."),
                question: turn.text,
                expectedLanguage: "en",
                policy: policy
            ))
        )
    }

    func testMicroStreamingPreviewWaitsForCompletedSentence() {
        let policy = AdaptiveResponsePolicy(
            utteranceIntent: .acknowledgement,
            band: .micro,
            minSentences: 1,
            maxSentences: 2,
            minWords: 4,
            maxWords: 24,
            maxOutputTokens: 96,
            prefersBullets: false,
            allowsMultipleParagraphs: false,
            shouldLeadWithDirectAnswer: true,
            speakabilityHint: ""
        )

        XCTAssertFalse(
            ResponseStreamingPreviewPolicy.shouldDisplayStreamingPreview(ResponseStreamingPreviewRequest(
                text: ResponsePreviewText(rawValue: "Absolutely"),
                question: "Thanks for the reminder.",
                expectedLanguage: "en",
                policy: policy
            ))
        )
        XCTAssertTrue(
            ResponseStreamingPreviewPolicy.shouldDisplayStreamingPreview(ResponseStreamingPreviewRequest(
                text: ResponsePreviewText(rawValue: "Absolutely."),
                question: "Thanks for the reminder.",
                expectedLanguage: "en",
                policy: policy
            ))
        )
    }

    func testRegenerateFallbackPolicyNeverInventsAnswersAfterTransportFailures() {
        XCTAssertFalse(ResponseManager.shouldUseTemplateFallback(for: .requestFailed(statusCode: 0, body: "socket closed"), isOnline: true))
        XCTAssertFalse(ResponseManager.shouldUseTemplateFallback(for: .timeout(after: 12), isOnline: true))
        XCTAssertFalse(ResponseManager.shouldUseTemplateFallback(for: .invalidAPIKey, isOnline: true))
    }

    func testClientCallFinalGuardRemovesUnpromptedJargon() {
        let question = "How would you explain moving one large app into a more reliable setup?"
        let raw = "Absolutely — I led the migration to a microservices architecture using Kafka to reduce latency and improve throughput."
        let cleaned = ResponseTextProcessor.ensureClientCallPlainLanguage(ClientCallPlainLanguageRequest(
            text: raw,
            question: question
        ))

        XCTAssertFalse(ResponseQualityValidator.hasUnpromptedClientCallJargon(responseText: cleaned, question: question))
        XCTAssertFalse(cleaned.localizedCaseInsensitiveContains("microservices"))
        XCTAssertFalse(cleaned.localizedCaseInsensitiveContains("Kafka"))
        XCTAssertFalse(cleaned.localizedCaseInsensitiveContains("latency"))
        XCTAssertFalse(cleaned.localizedCaseInsensitiveContains("throughput"))
    }

    func testClientCallFinalGuardKeepsPromptedJargon() {
        let question = "Can you explain how microservices affect latency?"
        let raw = "Absolutely — microservices can improve latency when each service has a clear purpose."
        let cleaned = ResponseTextProcessor.ensureClientCallPlainLanguage(ClientCallPlainLanguageRequest(
            text: raw,
            question: question
        ))

        XCTAssertTrue(cleaned.localizedCaseInsensitiveContains("microservices"))
        XCTAssertTrue(cleaned.localizedCaseInsensitiveContains("latency"))
    }

    func testFinalDeliveryWithholdsRawErrorText() {
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "What metrics did you use to measure success?",
            confidence: 0.95,
            questionCategory: .unknown,
            utteranceIntent: .question
        )
        let profile = UserProfile(meetingType: .interview, length: .concise)
        let cleaned = ResponseTextProcessor.finalizeText(context: .init(
            generatedText: "ERROR: request failed",
            turn: turn,
            profile: profile,
            priorResponse: nil
        ))

        XCTAssertTrue(cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func testFinalDeliveryWithholdsBracketedGenerationFailureForRolePlay() {
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "Pretend I'm a customer who's unhappy with the product. How would you handle this conversation?",
            confidence: 0.95,
            questionCategory: .roleplay,
            utteranceIntent: .question
        )
        let profile = UserProfile(role: "UX/UI Designer", meetingType: .interview, length: .detailed)
        let cleaned = ResponseTextProcessor.finalizeText(context: .init(
            generatedText: "[GENERATION_FAILED]: No response from Gemini API within 90s",
            turn: turn,
            profile: profile,
            priorResponse: nil
        ))

        XCTAssertTrue(cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func testAlternativesChangeDisplayedResponse() {
        let turn = ConversationTurn(speaker: .interviewer, text: "Tell me about your communication style.", confidence: 0.95)
        let primary = AIResponse(text: "Primary answer", questionText: turn.text, model: .gpt6Luna, questionCategory: .behavioral)
        let altOne = AIResponse(text: "Alternative one", questionText: turn.text, model: .gpt6Luna, questionCategory: .behavioral)
        let altTwo = AIResponse(text: "Alternative two", questionText: turn.text, model: .gpt6Luna, questionCategory: .behavioral)

        manager.replaceStateForTesting(
            currentResponse: primary,
            responseHistory: [primary],
            alternatives: [altOne, altTwo],
            latestInterviewerTurn: turn
        )

        manager.cycleToNextAlternative()
        XCTAssertEqual(manager.displayedResponse?.text, altOne.text)

        manager.cycleToNextAlternative()
        XCTAssertEqual(manager.displayedResponse?.text, altTwo.text)

        manager.cycleToNextAlternative()
        XCTAssertEqual(manager.displayedResponse?.text, primary.text)
    }

    func testFailedCurrentRequestDoesNotReuseHistoricalAnswerAsActive() {
        let previous = AIResponse(
            text: "The previous answer.",
            questionText: "Earlier question",
            model: .gpt6Luna
        )

        manager.replaceStateForTesting(
            currentResponse: nil,
            responseHistory: [previous],
            lastErrorMessage: "No answer was generated. Try again."
        )

        XCTAssertNil(manager.displayedResponse)
        XCTAssertEqual(manager.responseHistory.last?.text, previous.text)
    }

    func testAlternativeFailureStateStillAllowsRetry() {
        let turn = ConversationTurn(speaker: .interviewer, text: "Tell me about your communication style.", confidence: 0.95)
        let primary = AIResponse(text: "Primary answer", questionText: turn.text, model: .gpt6Luna, questionCategory: .behavioral)

        manager.replaceStateForTesting(
            currentResponse: primary,
            responseHistory: [primary],
            alternativeErrorMessage: "Couldn't load variants right now.",
            latestInterviewerTurn: turn
        )

        XCTAssertEqual(manager.alternativeErrorMessage, "Couldn't load variants right now.")
        XCTAssertTrue(manager.canLoadAlternativesOnDemand)
    }

    func testObservedProviderWordMergersTriggerIntegrityRecovery() {
        XCTAssertTrue(ResponseQualityValidator.hasTextIntegrityIssues("the same notesennett, layered by role"))
        XCTAssertTrue(ResponseQualityValidator.hasTextIntegrityIssues("the strengths of both approacheshare"))
    }

      func testScopedCacheKeyChangesWhenProfileShapeChanges() {
        let turn = ConversationTurn(
          speaker: .interviewer,
          text: "Tell me about yourself.",
          confidence: 0.95,
          questionCategory: .smallTalk
        )
        let conciseProfile = UserProfile(length: .concise)
        let detailedProfile = UserProfile(length: .detailed)
        let concisePolicy = AdaptiveResponsePolicy.resolve(for: turn, profile: conciseProfile)
        let detailedPolicy = AdaptiveResponsePolicy.resolve(for: turn, profile: detailedProfile)

        let conciseKey = ResponseCache.scopedKey(
          for: turn.text,
          profile: conciseProfile,
          category: turn.questionCategory,
          policy: concisePolicy
        )
        let detailedKey = ResponseCache.scopedKey(
          for: turn.text,
          profile: detailedProfile,
          category: turn.questionCategory,
          policy: detailedPolicy
        )

        XCTAssertNotEqual(conciseKey, detailedKey)
      }
}
