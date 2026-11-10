import XCTest
@testable import MeetingFlow

@MainActor
final class InterviewReplyContractTests: XCTestCase {
    func testEveryInterviewAnswerUsesTheChosenStyleAcrossLabelsAndPromptLengths() {
        for meeting in [MeetingType.interview, .unknown] {
            for level in ["Junior", "Mid-Level", "Senior"] {
                // Small talk is the one label that sets its own length (next test).
                for category in QuestionCategory.allCases where category != .smallTalk {
                    for count in [1, 3, 8, 24] {
                        let turn = ConversationTurn(speaker: .interviewer,
                            text: Array(repeating: "topic", count: count).joined(separator: " "),
                            confidence: 0.95, questionCategory: category, utteranceIntent: .question)
                        let profile = UserProfile(experienceLevel: level, meetingType: meeting, length: .concise)
                        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)
                        XCTAssertEqual(policy.band, .standard)
                        XCTAssertEqual(policy.minSentences, 2)
                        XCTAssertEqual(policy.maxSentences, 3)
                        XCTAssertEqual(policy.minWords, 30)
                        XCTAssertEqual(policy.maxWords, 60)
                        // All delivery sources use this same final validator.
                        XCTAssertFalse(ResponseManager.isUsableFinalResponse("I would check it.",
                            turn: turn, profile: profile, policy: policy))
                    }
                }
            }
        }
    }

    func testInterviewSmallTalkIsAnsweredBrieflyWhateverTheChosenStyle() {
        for meeting in [MeetingType.interview, .unknown] {
            for length in [ResponseLength.concise, .detailed, .comprehensive] {
                for count in [3, 8, 14] {
                    let turn = ConversationTurn(speaker: .interviewer,
                        text: Array(repeating: "topic", count: count).joined(separator: " "),
                        confidence: 0.95, questionCategory: .smallTalk, utteranceIntent: .question)
                    let profile = UserProfile(meetingType: meeting, length: length)
                    let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)
                    XCTAssertTrue([.micro, .short].contains(policy.band), "\(meeting)/\(length)/\(count): \(policy.band)")
                    XCTAssertFalse(policy.prefersBullets)
                }
            }
        }
    }

    func testEveryDeliverySourceIsHeldToTheCoreVerdict() {
        let turn = ConversationTurn(speaker: .interviewer, text: "How would your team handle our migration?",
            confidence: 0.95, questionCategory: .technical, utteranceIntent: .question)
        let profile = UserProfile(meetingType: .clientCall, length: .concise)
        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)
        // Deep enough for the depth budget, too thin for a client's question.
        let text = "We would move your data in small batches overnight, check each batch against the source, and keep the old system running."
        let refinement = ResponseRefinement(turn: turn, profile: profile, policy: policy)

        XCTAssertFalse(ResponseManager.needsMoreResponseDepth(text, policy: policy))
        XCTAssertNil(refinement.deliverableText(text))
        XCTAssertFalse(ResponseManager.isUsableFinalResponse(text, turn: turn, profile: profile, policy: policy))
    }

    func testDeliveryUsesTheRoutedIntentInsteadOfInferringItFromTheCategory() {
        let turn = ConversationTurn(speaker: .interviewer, text: "Can you hear me?",
            confidence: 0.95, questionCategory: .technical, utteranceIntent: .checkIn)
        let response = AIResponse(text:
            "Yes, I can hear you clearly, and the audio is working well enough for us to continue. Let me know if the connection changes during the call so I can flag any audio issues.",
            questionText: turn.text, model: .gpt6Luna, confidence: 0.85, questionCategory: .technical)
        let normalized = ResponseDeliveryNormalizer.normalizedResponse(for:
            ResponseDeliveryNormalizationContext(response: response,
                profile: UserProfile(length: .concise), priorResponse: nil, turn: turn))
        XCTAssertTrue(normalized.text.hasPrefix("Yes, I can hear you clearly"))
        XCTAssertFalse(normalized.text.contains("Let me know"))
    }

    func testCompleteConciseAnswerIsAcceptedButNoCannedPaddingIsAdded() {
        let turn = ConversationTurn(speaker: .interviewer, text: "How do you handle changing requirements?",
            confidence: 0.95, questionCategory: .situational, utteranceIntent: .question)
        let profile = UserProfile(length: .concise)
        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)
        let text = "I clarify which outcomes are essential and assess how the change affects the remaining work. Then I agree the scope and deadline tradeoffs with the team, update the plan, and keep stakeholders informed so we can adapt without silently compromising quality."
        XCTAssertTrue(ResponseManager.isUsableFinalResponse(text, turn: turn, profile: profile, policy: policy))
        XCTAssertEqual(ResponseTextProcessor.finalizeText(context:
            ResponsePostProcessContext(generatedText: text, turn: turn, profile: profile, priorResponse: nil)), text)
    }

    func testDepthCountingSupportsLanguagesWithoutSpaces() {
        let turn = ConversationTurn(speaker: .interviewer, text: "topic", confidence: 0.95,
            questionCategory: .technical, utteranceIntent: .question)
        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: UserProfile(length: .concise))
        let text = "まず重要な要件を確認し、変更による納期への影響をチームと評価します。その後、範囲と優先順位を合意し、計画を更新して関係者に進捗を共有します。これにより品質を維持しながら柔軟に対応できます。"
        XCTAssertFalse(ResponseManager.needsMoreResponseDepth(text, policy: policy))
    }
}
