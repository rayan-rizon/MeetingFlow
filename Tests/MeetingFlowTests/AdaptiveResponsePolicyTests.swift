import XCTest
@testable import MeetingFlow

final class AdaptiveResponsePolicyTests: XCTestCase {

    func testMicroPromptGetsMicroReplyPolicy() {
        let profile = UserProfile()
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "Hi, can you hear me properly?",
            confidence: 0.95,
            questionCategory: .smallTalk,
            utteranceIntent: .checkIn
        )

        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)

        XCTAssertEqual(policy.band, .micro)
        XCTAssertEqual(policy.maxSentences, 1)
        XCTAssertLessThanOrEqual(policy.maxOutputTokens, 96)
    }

    func testSystemDesignPromptRespectsSelectedDetailedStyle() {
        let profile = UserProfile(length: .detailed)
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "Design a notification system that can handle millions of events per minute.",
            confidence: 0.95,
            questionCategory: .systemDesign,
            utteranceIntent: .question
        )

        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)

        XCTAssertEqual(policy.band, .standard)
        XCTAssertGreaterThanOrEqual(policy.maxSentences, 4)
        XCTAssertGreaterThan(policy.maxOutputTokens, 240)
    }

    func testConciseProfileUsesSmallerBudgetThanDetailedProfile() {
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "How would you explain the trade-offs between REST and GraphQL?",
            confidence: 0.95,
            questionCategory: .technical,
            utteranceIntent: .question
        )

        let concise = AdaptiveResponsePolicy.resolve(for: turn, profile: UserProfile(length: .concise))
        let detailed = AdaptiveResponsePolicy.resolve(for: turn, profile: UserProfile(length: .detailed))

        XCTAssertLessThan(concise.maxOutputTokens, detailed.maxOutputTokens)
        XCTAssertLessThanOrEqual(concise.maxSentences, detailed.maxSentences)
    }

    func testSchedulingRemarkGetsMicroReplyPolicy() {
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "Okay, then we can start from next week.",
            confidence: 0.95,
            questionCategory: .unknown,
            utteranceIntent: .scheduling
        )

        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: UserProfile(length: .detailed))

        XCTAssertEqual(policy.band, .micro)
        XCTAssertEqual(policy.utteranceIntent, .scheduling)
        XCTAssertLessThanOrEqual(policy.maxSentences, 1)
    }

    func testTechnicalInstructionGetsSubstantivePresentationPolicy() {
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "Explain hybrid vector and keyword search to an engineering audience.",
            confidence: 0.95,
            questionCategory: .technical,
            utteranceIntent: .instruction
        )
        let profile = UserProfile(
            experienceLevel: "Senior",
            meetingType: .presentation,
            length: .detailed
        )

        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)

        XCTAssertGreaterThanOrEqual(policy.band, .standard)
        XCTAssertGreaterThanOrEqual(policy.minWords, 40)
        XCTAssertFalse(policy.speakabilityHint.hasPrefix("Confirm or respond"))
    }

    func testStatementInMeetingStaysShortNotExpanded() {
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "In my last job, I worked closely with a team to meet tight deadlines and kept learning as we went.",
            confidence: 0.95,
            questionCategory: .unknown,
            utteranceIntent: .statement
        )

        let profile = UserProfile(meetingType: .meeting, length: .comprehensive)
        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)

        XCTAssertNotEqual(policy.band, .expanded)
        XCTAssertLessThanOrEqual(policy.maxSentences, 4)
    }

    /// A language that costs about twice the tokens per word doubles the policy's
    /// allowance. The live budget must keep that doubling through the Swift policy
    /// struct, which rebuilds the core record: a cap tuned in English tokens cut
    /// Bengali answers at half the words they were asked for.
    func testANonEnglishAnswerKeepsItsDoubledLiveBudget() {
        func budget(_ language: String) -> (policy: Int, live: Int) {
            var profile = UserProfile(length: .detailed)
            profile.interviewLanguage = language
            let turn = ConversationTurn(
                speaker: .interviewer,
                text: "Tell me about a time you debugged a hard production incident under pressure.",
                confidence: 0.95,
                detectedLanguage: language,
                questionCategory: .technical,
                utteranceIntent: .question
            )
            let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)
            return (policy.maxOutputTokens, ResponseStreamingBudget.liveTokenBudget(for: .gpt6Luna, policy: policy, category: .technical))
        }
        let english = budget("en")
        let bengali = budget("bn")
        XCTAssertEqual(bengali.policy, english.policy * 2)
        XCTAssertEqual(english.live, english.policy)
        XCTAssertEqual(bengali.live, bengali.policy)
    }
}
