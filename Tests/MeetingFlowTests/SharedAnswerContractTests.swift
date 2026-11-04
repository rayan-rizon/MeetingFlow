import XCTest
import MeetingFlowCore
@testable import MeetingFlow

@MainActor
final class SharedAnswerContractTests: XCTestCase {
    func testMeetingFactsAreValidatedWithoutAnUnrelatedInterviewResume() {
        var facts = MeetingContext()
        facts.reference = "The current incident rate fell by 59%."
        let profile = UserProfile(meetingType: .meeting,
                                  resumeText: "An earlier project reduced latency by 35%.",
                                  meetingContext: facts)
        XCTAssertFalse(ResponseQualityValidator.hasProfileFactConflict(
            responseText: "We reduced the incident rate by 59%.",
            question: "What is the current incident-rate update?", profile: profile))
    }

    func testStoredMeetingInstructionsAreNotSilentlyDiscarded() {
        let constraint = "Do not offer a discount or promise a deadline."
        let profile = UserProfile(meetingType: .clientCall,
                                  extraContext: String(repeating: "Agenda context. ", count: 30) + constraint)
        XCTAssertTrue(profile.effectiveExtraContext.contains(constraint))
    }

    func testSharedFocusedValidationFixtures() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("shared/test-fixtures/focused-answer-contract.json"))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        for sample in cases {
            let key = try XCTUnwrap(sample["task"] as? String)
            let text = try XCTUnwrap(sample["text"] as? String)
            let expected = try XCTUnwrap(sample["valid"] as? Bool)
            let plan = MeetingFlowCore.FocusedAnswerPlan(hasImage: false, task: key, prompt: "", systemInstruction: "", maxOutputTokens: 384,
                temperature: 0.4, answerLanguage: sample["language"] as? String ?? "en", humanSources: ["Mina: I will send the proposal on Friday."], factContext: "Price is $199.")
            XCTAssertEqual(MeetingFlowCore.focusedAnswerIsValid(result: .init(text: text, plan: plan, profile: UserProfile().toRust(), question: "What next?")), expected, text)
        }
    }

    func testMeetingContextDoesNotCrowdOutStoredConstraints() {
        var facts = MeetingContext()
        facts.goal = String(repeating: "g", count: 400)
        facts.agenda = String(repeating: "a", count: 400)
        facts.reference = String(repeating: "r", count: 400)
        facts.boundaries = String(repeating: "b", count: 400)
        let constraint = "Do not offer a discount or promise a deadline."
        let profile = UserProfile(meetingType: .clientCall,
            extraContext: String(repeating: "Meeting notes. ", count: 65) + constraint, meetingContext: facts)
        let prompt = MeetingFlowCore.ContextManager().buildSystemInstruction(profile: profile.toRust())
        XCTAssertTrue(prompt.contains(constraint))
    }
    func testAutomaticLanguageOfANewQuestionInANoteReachesTheActualPlan() {
        let key = "onboardingMeetingAudioLanguage"
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            UserDefaults.standard.set(saved, forKey: key)
            ProfileManager.shared.debugOverrideActiveProfile(nil)
        }
        UserDefaults.standard.set(WhisperModelResolver.automaticLanguageDisplayName, forKey: key)
        ProfileManager.shared.debugOverrideActiveProfile(UserProfile(interviewLanguage: "en"))
        let plan = ConversationContextManager.shared.buildFocusedAnswer(control: .init(task: "note", note: "ডেটাবেসের ইনডেক্স কীভাবে কাজ করে বুঝিয়ে বলবেন?"),
            turn: ConversationTurn(speaker: .interviewer, text: "Explain a cache.", confidence: 1, detectedLanguage: "en"),
            previousResponse: "A cache reuses earlier results.")
        XCTAssertTrue(plan.systemInstruction.contains("If the note is a new question, answer it in Bengali."))
    }

}

extension SharedAnswerContractTests {
    func testFinalLanguageValidationSeesTheWholeAnswerLikeWindows() {
        let english = String(repeating: "This is an English introduction to the response. ", count: 8)
        let bengali = String(repeating: "এই উত্তরের মূল অংশ বাংলায় লেখা হয়েছে এবং তথ্য যাচাই করা প্রয়োজন। ", count: 40)
        XCTAssertEqual(ResponseQualityValidator.detectDominantLanguageForMismatch(english + bengali, expectedLanguage: "en"), "bn")
    }
}
