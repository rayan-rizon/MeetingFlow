import XCTest
@testable import MeetingFlow

/// Opt-in, synthetic evidence checks through the app's authenticated transport.
/// Three logical completions, no test-level retries; transport fallback can
/// make at most two provider attempts per completion. No semantic score claim.
@MainActor
final class ConversationContextLiveTests: XCTestCase {
    func testBoundedLongScenarioCorrectionsAndSpeakerAttribution() async throws {
        guard ProcessInfo.processInfo.environment["RUN_CONVERSATION_CONTEXT_LIVE"] == "1" else {
            throw XCTSkip("Set RUN_CONVERSATION_CONTEXT_LIVE=1 for three paid synthetic context probes.")
        }
        let deadline = Date().addingTimeInterval(12)
        while SupabaseService.shared.isLoading, Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        guard SupabaseService.shared.isAuthenticated else {
            throw XCTSkip("No existing authenticated Meeting Flow session is available.")
        }
        let context = ConversationContextManager.shared
        let profile = UserProfile(meetingType: .meeting, length: .concise)
        ProfileManager.shared.debugOverrideActiveProfile(profile)
        defer {
            context.clear()
            ProfileManager.shared.debugOverrideActiveProfile(nil)
        }
        let transport = LiveAnswerTransport()
        let cases: [(name: String, speaker: [String], candidate: String, question: String, expected: String, rejected: String)] = [
            ("corrected-unit", ["The approved limit is 35 requests per minute.",
                "Correction: the approved limit is 12 requests per second, replacing the earlier limit."],
             "I was going to use the old limit.",
             "What is the currently approved request limit, including its exact unit?", "12", "35"),
            ("long-scenario", ["The workshop must finish by 17:30. The venue has no lift, so all sessions must be on the ground floor.",
                "Keep those accessibility and closing-time constraints when recommending the schedule."],
             "We could perhaps use the first floor if it helped.",
             "Which floor must the workshop use, and what is the latest finish time?", "17:30", "first floor"),
            ("attributed-budget", ["The interviewer confirms the approved budget is $60000.",
                "The candidate's suggestion is not approved. The approved budget remains $60000."],
             "I assume the budget could be $200000.",
             "State the approved budget as digits without separators; do not use the candidate's assumption.", "60000", "200000"),
        ]
        for scenario in cases {
            context.clear()
            let start = Date().addingTimeInterval(-60)
            _ = context.addTurn(ConversationTurn(speaker: .interviewer, text: scenario.speaker[0],
                timestamp: start, confidence: 1, utteranceIntent: .statement, transcriptSource: .systemAudio))
            for index in 1...24 {
                _ = context.addTurn(ConversationTurn(speaker: .interviewer,
                    text: "The scenario also includes a team discussion about practical options and implementation detail \(index).",
                    timestamp: start.addingTimeInterval(Double(index)), confidence: 1,
                    utteranceIntent: .statement, transcriptSource: .systemAudio))
            }
            _ = context.addTurn(ConversationTurn(speaker: .candidate, text: scenario.candidate,
                timestamp: start.addingTimeInterval(25), confidence: 1, transcriptSource: .microphone))
            _ = context.addTurn(ConversationTurn(speaker: .interviewer, text: scenario.speaker[1],
                timestamp: start.addingTimeInterval(26), confidence: 1,
                utteranceIntent: .statement, transcriptSource: .systemAudio))
            let question = ConversationTurn(speaker: .interviewer, text: scenario.question,
                timestamp: start.addingTimeInterval(27), confidence: 1,
                utteranceIntent: .question, transcriptSource: .systemAudio)
            _ = context.addTurn(question)
            let before = Date()
            let result = try await transport.generate(prompt: context.buildPrompt(for: question),
                systemInstruction: context.buildSystemInstruction(), model: AppConfig.primaryAIModel,
                temperature: 0, maxOutputTokens: 256, priority: .interactive)
            print("CONVERSATION_LIVE \(scenario.name) elapsed_ms=\(Int(Date().timeIntervalSince(before) * 1000)) answer=\(result.text)")
            XCTAssertTrue(result.text.contains(scenario.expected), "\(scenario.name): \(result.text)")
            XCTAssertFalse(result.text.localizedCaseInsensitiveContains(scenario.rejected), "\(scenario.name): \(result.text)")
        }
    }
}
