import Foundation
import XCTest
@testable import MeetingFlow

final class LiveTurnDecisionTests: XCTestCase {
    func testScenarioClosingAcknowledgementWithAnEarlierRequestNeedsSemanticRouting() {
        var context = LiveTurnDecisionContext.empty
        context.hasPendingRequest = true
        let result = LiveTurnRoutingPolicy.localDecision(text: "That is everything.", phase: .final,
            analysis: TurnIntentAnalysis(category: .unknown, intent: .acknowledgement), context: context)
        XCTAssertNil(result, "A local acknowledgement rule cannot close an earlier unanswered request")
    }

    func testProfileIdentifiersUseProxyCompatibleUUIDVersions() {
        XCTAssertTrue(LiveTurnDecisionClient.isCompatibleProfileIdentifier("550e8400-e29b-41d4-a716-446655440000"))
        XCTAssertFalse(LiveTurnDecisionClient.isCompatibleProfileIdentifier("10000000-0000-0000-0000-000000000002"))
    }

    /// The cloud router timed out and the local fallback ignored a Chinese
    /// question, because only the ASCII "?" counted.
    func testLocalFallbackAnswersFullWidthAndArabicQuestionMarks() {
        for text in ["你能谈谈一个让你感到自豪的项目吗？", "هل يمكنك أن تخبرني عن مشروع تفخر به؟"] {
            let analysis = QuestionClassifier.shared.analyze(text)
            XCTAssertEqual(analysis.intent, .question, text)
            XCTAssertEqual(LiveTurnRoutingPolicy.fallback(phase: .final, analysis: analysis).route, .answer, text)
        }
    }

    /// Router unreachable: requests without "?" in other languages were ignored.
    func testLocalFallbackAnswersNonEnglishRequestsWithoutAQuestionMark() {
        let requests = [
            "Расскажите, пожалуйста, о проекте, которым вы гордитесь.",
            "誇りに思っているプロジェクトについて教えてください。",
            "Cuéntame sobre un proyecto del que estés orgulloso.",
            "请介绍一下你最自豪的项目。",
            "কেন আপনি এই চাকরিটা চান।",
            "Kerro projektista, josta olet ylpeä.",
            "자랑스러운 프로젝트에 대해 말씀해 주세요.",
        ]
        for text in requests {
            let analysis = QuestionClassifier.shared.analyze(text)
            XCTAssertEqual(LiveTurnRoutingPolicy.fallback(phase: .final, analysis: analysis, text: text).route, .answer, text)
        }
        for statement in ["We mostly work async here.", "من الواضح أن الفريق يعمل بجد.", "Nosotros trabajamos de forma remota."] {
            let analysis = QuestionClassifier.shared.analyze(statement)
            XCTAssertEqual(LiveTurnRoutingPolicy.fallback(phase: .final, analysis: analysis, text: statement).route, .ignore, statement)
        }
    }

    func testRealClassifierFeedsExpectedLiveRoutes() {
        let question = QuestionClassifier.shared.analyze("How would you design a resilient cache?")
        XCTAssertEqual(question.intent, .question)
        XCTAssertEqual(
            LiveTurnRoutingPolicy.localDecision(
                text: "How would you design a resilient cache?",
                phase: .final,
                analysis: question
            )?.route,
            .answer
        )

        let acknowledgement = QuestionClassifier.shared.analyze("Thanks, that makes sense.")
        XCTAssertEqual(acknowledgement.intent, .acknowledgement)
        XCTAssertEqual(
            LiveTurnRoutingPolicy.localDecision(
                text: "Thanks, that makes sense.",
                phase: .final,
                analysis: acknowledgement
            )?.route,
            .ignore
        )

        let partial = QuestionClassifier.shared.analyze("Can you explain how the cache invalidation strategy")
        XCTAssertEqual(partial.intent, .question)
        XCTAssertNil(LiveTurnRoutingPolicy.localDecision(
            text: "Can you explain how the cache invalidation strategy",
            phase: .partial,
            analysis: partial
        ))
    }

    func testObviousFinalQuestionUsesLocalAnswerPath() {
        let result = LiveTurnRoutingPolicy.localDecision(
            text: "How would you design a resilient cache?",
            phase: .final,
            analysis: TurnIntentAnalysis(category: .systemDesign, intent: .question)
        )
        XCTAssertEqual(result?.route, .answer)
        XCTAssertEqual(result?.model, "local")
    }

    func testAcknowledgementStaysSilentAndShortStatementsGoToJev() {
        XCTAssertEqual(
            LiveTurnRoutingPolicy.localDecision(
                text: "Sounds good",
                phase: .final,
                analysis: TurnIntentAnalysis(category: .smallTalk, intent: .acknowledgement)
            )?.route,
            .ignore
        )
        // Short statements can expect a reply ("Not convinced."), so length no
        // longer settles them locally — Jev decides, and narration comes back
        // "ignore" from it (measured on held-out meeting speech).
        XCTAssertNil(
            LiveTurnRoutingPolicy.localDecision(
                text: "The release went well today.",
                phase: .final,
                analysis: TurnIntentAnalysis(category: .unknown, intent: .statement)
            )
        )
    }

    func testMidSpeechQuestionRequiresSemanticDecision() {
        let result = LiveTurnRoutingPolicy.localDecision(
            text: "Can you explain how the cache invalidation strategy",
            phase: .partial,
            analysis: TurnIntentAnalysis(category: .technical, intent: .question)
        )
        XCTAssertNil(result)
    }

    func testCompletedPunctuatedPartialCanSpeculateImmediately() {
        let result = LiveTurnRoutingPolicy.localDecision(
            text: "Can you explain how the cache works?",
            phase: .partial,
            analysis: TurnIntentAnalysis(category: .technical, intent: .question)
        )
        XCTAssertEqual(result?.route, .answer)
    }

    func testLongDeclarativeFinalIsSentToJevForIndirectRequestDetection() {
        let result = LiveTurnRoutingPolicy.localDecision(
            text: "I was hoping you could walk us through the tradeoffs here.",
            phase: .final,
            analysis: TurnIntentAnalysis(category: .unknown, intent: .statement)
        )
        XCTAssertNil(result)
    }

    func testLowConfidencePartialWaitsInsteadOfInventingAnswer() {
        let remote = LiveTurnDecision(
            route: .answer,
            confidence: 0.61,
            category: .technical,
            categoryConfidence: 0.8,
            model: LiveTurnDecision.jevModel
        )
        let accepted = LiveTurnRoutingPolicy.accepted(
            remote,
            phase: .partial,
            originalAnalysis: TurnIntentAnalysis(category: .unknown, intent: .unknown)
        )
        XCTAssertEqual(accepted.route, .wait)
    }

    func testFinishedTurnTrustsJevsTopChoiceToReply() {
        let statement = TurnIntentAnalysis(category: .unknown, intent: .statement)
        let lukewarm = LiveTurnDecision(route: .answer, confidence: 0.35, category: .unknown,
                                        categoryConfidence: nil, model: LiveTurnDecision.jevModel)
        XCTAssertEqual(LiveTurnRoutingPolicy.accepted(lukewarm, phase: .final, originalAnalysis: statement).route, .answer)
        // A near-guess still falls back, and "ignore" keeps the strict bar.
        let guess = LiveTurnDecision(route: .answer, confidence: 0.2, category: .unknown,
                                     categoryConfidence: nil, model: LiveTurnDecision.jevModel)
        XCTAssertEqual(LiveTurnRoutingPolicy.accepted(guess, phase: .final, originalAnalysis: statement).route, .ignore)
        // Short statements are Jev's call, not a local ignore.
        XCTAssertNil(LiveTurnRoutingPolicy.localDecision(text: "Convince me.", phase: .final, analysis: statement))
        XCTAssertEqual(LiveTurnRoutingPolicy.localDecision(text: "Interesting.", phase: .final, analysis: statement)?.route, .ignore)
    }

    func testJevCanPromoteIndirectRequestToAnswerAndCategory() {
        let original = ConversationTurn(
            speaker: .interviewer,
            text: "I was hoping you could walk us through the tradeoffs here.",
            confidence: 0.9,
            questionCategory: .unknown,
            utteranceIntent: .statement,
            transcriptSource: .systemAudio
        )
        let decision = LiveTurnDecision(
            route: .answer,
            confidence: 0.91,
            category: .technical,
            categoryConfidence: 0.87,
            model: LiveTurnDecision.jevModel
        )
        let routed = LiveTurnRoutingPolicy.routedTurn(original, decision: decision)
        XCTAssertEqual(routed.utteranceIntent, .question)
        XCTAssertEqual(routed.questionCategory, .technical)
        XCTAssertEqual(routed.transcriptSource, .systemAudio)
        XCTAssertEqual(routed.id, original.id)
    }

    func testJevProxyResponseDecodes() throws {
        let data = Data(#"{"route":"wait","confidence":0.88,"category":"technical","category_confidence":0.77,"model":"typesafe/jev-1.13-20260917"}"#.utf8)
        let decision = try LiveTurnDecisionClient.decode(data)
        XCTAssertEqual(decision.route, .wait)
        XCTAssertEqual(decision.category, .technical)
        XCTAssertEqual(decision.confidence, 0.88, accuracy: 0.0001)
    }

    func testMalformedConfidenceIsRejected() {
        let data = Data(#"{"route":"answer","confidence":1.4,"category":"technical","model":"typesafe/jev-1.13"}"#.utf8)
        XCTAssertThrowsError(try LiveTurnDecisionClient.decode(data))
    }

    func testDecisionContextIsTheConversationBeforeTheTurn() {
        let asked = ConversationTurn(speaker: .interviewer, text: "How would you scale the feed?", confidence: 0.9)
        let suggestion = ConversationTurn(speaker: .ai, text: String(repeating: "s", count: 900), confidence: 1)
        let spoken = ConversationTurn(speaker: .candidate, text: "I'd add caching.", confidence: 0.9)
        let pushback = ConversationTurn(speaker: .interviewer, text: "That's still too high level.", confidence: 0.9)
        let later = ConversationTurn(speaker: .candidate, text: "Sure, let me go deeper.", confidence: 0.9)
        let history = [asked, suggestion, spoken, pushback, later]

        let context = LiveTurnDecisionContext.from(history: history, before: pushback.id, meetingType: .interview)
        XCTAssertEqual(context.meetingType, "interview")
        XCTAssertEqual(context.recentTurns.map(\.speaker), ["other", "assistant", "user"])
        XCTAssertEqual(context.recentTurns[1].text.count, LiveTurnDecisionContext.maxSuggestionCharacters)

        // A partial is not in history yet: the latest turns are its context.
        let partial = LiveTurnDecisionContext.from(history: history, before: nil, meetingType: .clientCall)
        XCTAssertEqual(partial.recentTurns.count, LiveTurnDecisionContext.maxTurns)
        XCTAssertEqual(partial.recentTurns.last?.text, "Sure, let me go deeper.")
        XCTAssertEqual(partial.meetingType, "client_call")
    }
}
