import XCTest
@testable import MeetingFlow

final class ConciseResponseConsistencyTests: XCTestCase {
    private func policy(_ text: String, category: QuestionCategory = .unknown) -> AdaptiveResponsePolicy {
        AdaptiveResponsePolicy.resolve(for: ConversationTurn(
            speaker: .interviewer, text: text, confidence: 0.95,
            questionCategory: category, utteranceIntent: .question
        ), profile: UserProfile(experienceLevel: "Junior", length: .concise))
    }

    func testCompleteShortAnswerDoesNotTriggerTheOld55WordFloor() {
        let short = policy("What motivates you in your work?")
        let answer = "I enjoy solving practical problems and seeing the result help people. Working with a team that values clear feedback keeps me engaged and improving."
        XCTAssertEqual(short.band, .standard)
        XCTAssertFalse(ResponseManager.needsMoreResponseDepth(answer, policy: short))
    }

    func testSubstantiveAnswerFragmentNeedsDepthButCheckInDoesNot() {
        let substantive = policy("Design a reliable distributed notification system.", category: .systemDesign)
        XCTAssertTrue(ResponseManager.needsMoreResponseDepth("I would use a queue.", policy: substantive))
        let checkIn = AdaptiveResponsePolicy.resolve(for: ConversationTurn(
            speaker: .interviewer, text: "Can you hear me?", confidence: 0.95,
            questionCategory: .smallTalk, utteranceIntent: .checkIn
        ), profile: UserProfile(length: .concise))
        XCTAssertFalse(ResponseManager.needsMoreResponseDepth("Yes, clearly.", policy: checkIn))
    }

    func testPartialAnswerCannotBeReusedWhenFinalQuestionNeedsMoreDepth() {
        let partial = policy("What motivates you?")
        let final = policy("Design a reliable distributed notification system.", category: .systemDesign)
        let answer = "I enjoy solving practical problems and seeing the result help people. Working with a team that values clear feedback keeps me engaged and improving."
        XCTAssertFalse(ResponseManager.canReuseSpeculativeResponse(answer,
            generatedPolicyKey: partial.cacheVariantKey, finalPolicy: final))
        XCTAssertTrue(ResponseManager.canReuseSpeculativeResponse(answer,
            generatedPolicyKey: partial.cacheVariantKey, finalPolicy: partial))
        XCTAssertFalse(ResponseManager.canReuseSpeculativeResponse("I would use a queue.",
            generatedPolicyKey: final.cacheVariantKey, finalPolicy: final))
    }
}
