import XCTest
@testable import MeetingFlow

final class GeminiAPIClientParserTests: XCTestCase {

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

        let parsed = await GeminiAPIClient.shared.parseSSEChunk(json)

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

        let parsed = try await GeminiAPIClient.shared.parseNonStreamingResponse(data)

        XCTAssertEqual(parsed.text, "Clear communication matters because it helps teams stay aligned.")
        XCTAssertEqual(parsed.usage?.promptTokenCount, 31)
    }

    func testParseSSEChunkInsertsBoundarySpaceWhenFragmentsFuseWords() async {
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

        let parsed = await GeminiAPIClient.shared.parseSSEChunk(json)
        XCTAssertEqual(parsed?.text, "The most important thing is reliability.")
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

        let parsed = try await GeminiAPIClient.shared.parseNonStreamingResponse(data)
        XCTAssertEqual(parsed.text, "(Client-friendly) I'm ready.")
    }

    func testParseSSEChunkAddsSpaceAfterStandaloneBulletMarker() async {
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

        let parsed = await GeminiAPIClient.shared.parseSSEChunk(json)
        XCTAssertEqual(parsed?.text, "- First point")
    }
}

@MainActor
final class ResponseManagerReliabilityTests: XCTestCase {

    private let manager = ResponseManager.shared

    override func tearDown() {
        manager.replaceStateForTesting(currentResponse: nil, responseHistory: [])
        super.tearDown()
    }

    func testIncompleteStreamIsNotAcceptedAsFinal() {
        XCTAssertFalse(ResponseManager.shouldAcceptCompletedStream(fullText: "Partial answer", finishedCleanly: false))
        XCTAssertTrue(ResponseManager.shouldAcceptCompletedStream(fullText: "Complete answer", finishedCleanly: true))
    }

    func testShortVisibleFlashPreviewArmsTimeoutRecovery() {
        XCTAssertTrue(
            ResponseManager.shouldArmStreamTimeout(
                textLength: 7,
                hasRenderedPreview: true,
                model: .gemini25Flash
            )
        )
        XCTAssertFalse(
            ResponseManager.shouldArmStreamTimeout(
                textLength: 7,
                hasRenderedPreview: false,
                model: .gemini25Flash
            )
        )
    }

    func testStreamingPreviewNormalizationRemovesTransientListMarkers() {
        XCTAssertEqual(
            ResponseManager.normalizedStreamingPreviewText("- I'm ready to help."),
            "I'm ready to help."
        )
        XCTAssertEqual(
            ResponseManager.normalizedStreamingPreviewText("-That's a great tip."),
            "That's a great tip."
        )
        XCTAssertEqual(
            ResponseManager.normalizedStreamingPreviewText("1. Start with the user problem."),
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
            ResponseManager.shouldDisplayStreamingPreview(
                "Got it.",
                question: turn.text,
                expectedLanguage: "en",
                policy: policy
            )
        )
        XCTAssertFalse(
            ResponseManager.shouldDisplayStreamingPreview(
                "Absolutely, I'll keep that in mind.",
                question: turn.text,
                expectedLanguage: "en",
                policy: policy
            )
        )
        XCTAssertTrue(
            ResponseManager.shouldDisplayStreamingPreview(
                "Absolutely, I'll keep that in mind throughout the interview.",
                question: turn.text,
                expectedLanguage: "en",
                policy: policy
            )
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
            ResponseManager.shouldDisplayStreamingPreview(
                "Absolutely",
                question: "Thanks for the reminder.",
                expectedLanguage: "en",
                policy: policy
            )
        )
        XCTAssertTrue(
            ResponseManager.shouldDisplayStreamingPreview(
                "Absolutely.",
                question: "Thanks for the reminder.",
                expectedLanguage: "en",
                policy: policy
            )
        )
    }

    func testRegenerateFallbackPolicyUsesTemplateForTransportFailures() {
        XCTAssertTrue(ResponseManager.shouldUseTemplateFallback(for: .requestFailed(statusCode: 0, body: "socket closed"), isOnline: true))
        XCTAssertTrue(ResponseManager.shouldUseTemplateFallback(for: .timeout(after: 12), isOnline: true))
        XCTAssertFalse(ResponseManager.shouldUseTemplateFallback(for: .invalidAPIKey, isOnline: true))
    }

    func testAlternativesChangeDisplayedResponse() {
        let turn = ConversationTurn(speaker: .interviewer, text: "Tell me about your communication style.", confidence: 0.95)
        let primary = AIResponse(text: "Primary answer", questionText: turn.text, model: .gemini25Flash, questionCategory: .behavioral)
        let altOne = AIResponse(text: "Alternative one", questionText: turn.text, model: .gemini25FlashLite, questionCategory: .behavioral)
        let altTwo = AIResponse(text: "Alternative two", questionText: turn.text, model: .gemini25FlashLite, questionCategory: .behavioral)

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

    func testAlternativeFailureStateStillAllowsRetry() {
        let turn = ConversationTurn(speaker: .interviewer, text: "Tell me about your communication style.", confidence: 0.95)
        let primary = AIResponse(text: "Primary answer", questionText: turn.text, model: .gemini25Flash, questionCategory: .behavioral)

        manager.replaceStateForTesting(
            currentResponse: primary,
            responseHistory: [primary],
            alternativeErrorMessage: "Couldn't load variants right now.",
            latestInterviewerTurn: turn
        )

        XCTAssertEqual(manager.alternativeErrorMessage, "Couldn't load variants right now.")
        XCTAssertTrue(manager.canLoadAlternativesOnDemand)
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
