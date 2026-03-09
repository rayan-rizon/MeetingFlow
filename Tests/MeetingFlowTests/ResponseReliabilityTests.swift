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
