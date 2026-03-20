import XCTest
@testable import MeetingFlow

final class SilenceCoachTests: XCTestCase {

    func testSilenceSuggestionsAreEmptyUntilCandidateHasSpoken() async {
        let history = [
            ConversationTurn(
                speaker: .interviewer,
                text: "We'll practice 10 sentences together.",
                confidence: 0.95,
                questionCategory: .unknown
            ),
            ConversationTurn(
                speaker: .interviewer,
                text: "That is also a wonderful way to practice.",
                confidence: 0.95,
                questionCategory: .unknown
            ),
            ConversationTurn(
                speaker: .interviewer,
                text: "It helps you improve not only your speaking, but also your listening and writing skills.",
                confidence: 0.95,
                questionCategory: .unknown
            )
        ]

        let snapshot = FollowUpContextAnalyzer.snapshot(from: history)
        var profile = UserProfile()
        profile.meetingType = .interview

        let suggestions = await PrefetchManager.shared.suggestionsForSilence(
            snapshot: snapshot,
            profile: profile,
            maxResults: 3
        )

        XCTAssertTrue(suggestions.isEmpty)
    }

    func testInterviewSilenceSuggestionsStayQuestionOnlyAfterCandidateSpeaks() {
        let history = [
            ConversationTurn(
                speaker: .interviewer,
                text: "Tell me about a time you had to improve a process.",
                confidence: 0.95,
                questionCategory: .behavioral
            ),
            ConversationTurn(
                speaker: .candidate,
                text: "I usually start by mapping the current workflow and the friction points first.",
                confidence: 0.92,
                questionCategory: .behavioral
            )
        ]

        let snapshot = FollowUpContextAnalyzer.snapshot(from: history)
        let suggestions = FollowUpPredictor.shared.predictSilenceSuggestions(
            snapshot: snapshot,
            role: "Software Engineer",
            meetingType: .interview,
            maxResults: 3
        )

        XCTAssertFalse(suggestions.isEmpty)
        XCTAssertTrue(suggestions.allSatisfy { $0.kind == .question })
    }

    func testTrainingSilenceSuggestionsCanReturnRepliesOrClarifications() {
        let history = [
            ConversationTurn(
                speaker: .candidate,
                text: "I think practicing aloud helps with confidence and recall.",
                confidence: 0.93,
                questionCategory: .unknown
            ),
            ConversationTurn(
                speaker: .interviewer,
                text: "That makes sense. Which part of the exercise feels most useful right now?",
                confidence: 0.95,
                questionCategory: .unknown
            )
        ]

        let snapshot = FollowUpContextAnalyzer.snapshot(from: history)
        let suggestions = FollowUpPredictor.shared.predictSilenceSuggestions(
            snapshot: snapshot,
            role: "Language Learner",
            meetingType: .presentation,
            maxResults: 3
        )

        XCTAssertFalse(suggestions.isEmpty)
        XCTAssertTrue(suggestions.contains { $0.kind == .reply || $0.kind == .clarification })
    }
}
