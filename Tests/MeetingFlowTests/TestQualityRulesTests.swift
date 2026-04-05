import XCTest
@testable import MeetingFlow

final class TestQualityRulesTests: XCTestCase {

    func testHowQuestionIsNotTreatedAsFollowUp() {
        XCTAssertFalse(TestQualityRules.isExplicitFollowUpPrompt("How's your day going?"))
        XCTAssertFalse(TestQualityRules.isExplicitFollowUpPrompt("How would you optimize a slow database query?"))
    }

    func testMetricsFollowUpIsTreatedAsExplicitFollowUp() {
        XCTAssertTrue(TestQualityRules.isExplicitFollowUpPrompt("What metrics did you use to measure success?"))
    }

    func testSmallTalkRelevancePassesNaturalReply() {
        let relevance = TestQualityRules.assessRelevance(
            responseText: "Pretty good, actually! Just wrapped up a review this morning, so I'm in a good rhythm.",
            question: "How's your day going?",
            questionCategory: .smallTalk,
            utteranceIntent: .question,
            expectedLanguage: "en",
            priorAnswer: nil
        )

        XCTAssertEqual(relevance.verdict, "pass")
    }

    func testMetricFollowUpPassesWhenAnchoredToPriorAnswer() {
        let relevance = TestQualityRules.assessRelevance(
            responseText: "We tracked API latency, incident volume, and uptime after the migration to confirm the change improved stability.",
            question: "What metrics did you use to measure success?",
            questionCategory: .unknown,
            utteranceIntent: .question,
            expectedLanguage: "en",
            priorAnswer: "I led a migration from a monolith to microservices and focused on reducing operational incidents."
        )

        XCTAssertEqual(relevance.verdict, "pass")
    }
}
