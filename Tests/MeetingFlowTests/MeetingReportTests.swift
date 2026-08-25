import XCTest
@testable import MeetingFlow

final class MeetingReportTests: XCTestCase {
    func testExplicitSessionStartPreservesDurationForSingleTurn() {
        let generatedAt = Date(timeIntervalSince1970: 10_120)
        let report = MeetingReport.build(
            turns: [ConversationTurn(
                speaker: .candidate,
                text: "A single useful answer",
                timestamp: generatedAt.addingTimeInterval(-10),
                confidence: 0.9
            )],
            responses: [],
            profileName: "Test",
            sessionCost: 0,
            inputTokens: 0,
            outputTokens: 0,
            sessionStartedAt: generatedAt.addingTimeInterval(-120),
            generatedAt: generatedAt
        )

        XCTAssertEqual(report.durationSeconds, 120)
        XCTAssertEqual(report.formattedDuration, "2m 0s")
    }

    // MARK: - Talk balance

    /// Turn counts made a lopsided conversation look even: one short question
    /// counted the same as a long answer. Balance is measured in words.
    func testTalkRatioIsMeasuredInWordsNotTurns() {
        let start = Date(timeIntervalSince1970: 0)
        let report = MeetingReport.build(
            turns: [
                ConversationTurn(speaker: .interviewer, text: "Why us?", timestamp: start, confidence: 0.9),
                ConversationTurn(
                    speaker: .candidate,
                    text: String(repeating: "word ", count: 90).trimmingCharacters(in: .whitespaces),
                    timestamp: start.addingTimeInterval(5),
                    confidence: 0.9
                ),
            ],
            responses: [], profileName: "T", sessionCost: 0, inputTokens: 0, outputTokens: 0,
            sessionStartedAt: start, generatedAt: start.addingTimeInterval(120)
        )

        XCTAssertEqual(report.speakerWordTotal, 2)
        XCTAssertEqual(report.candidateWordTotal, 90)
        // One turn each — a turn-count split would report 50%.
        XCTAssertEqual(report.interviewerQuestions, 1)
        XCTAssertEqual(report.candidateResponses, 1)
        XCTAssertGreaterThan(report.candidateTalkRatio, 0.9)
    }

    func testTalkRatioIsZeroWhenNothingWasSpoken() {
        let report = MeetingReport.build(
            turns: [], responses: [], profileName: "T",
            sessionCost: 0, inputTokens: 0, outputTokens: 0
        )
        XCTAssertEqual(report.candidateTalkRatio, 0)
        XCTAssertNil(report.paceAssessment)
    }

    // MARK: - Questions

    func testQuestionsArePairedWithTheAnswerThatFollows() {
        let start = Date(timeIntervalSince1970: 0)
        let report = MeetingReport.build(
            turns: [
                ConversationTurn(speaker: .interviewer, text: "Tell me about a conflict.", timestamp: start, confidence: 0.9),
                ConversationTurn(speaker: .candidate, text: "One two three four five", timestamp: start.addingTimeInterval(3), confidence: 0.9),
                ConversationTurn(speaker: .interviewer, text: "And your weakness?", timestamp: start.addingTimeInterval(9), confidence: 0.9),
            ],
            responses: [], profileName: "T", sessionCost: 0, inputTokens: 0, outputTokens: 0,
            sessionStartedAt: start, generatedAt: start.addingTimeInterval(60)
        )

        XCTAssertEqual(report.questionsAsked.count, 2)
        XCTAssertEqual(report.questionsAsked[0].text, "Tell me about a conflict.")
        XCTAssertEqual(report.questionsAsked[0].answerWordCount, 5)
        // A trailing question nobody answered must be visible as unanswered
        // rather than silently borrowing the previous answer.
        XCTAssertNil(report.questionsAsked[1].answerWordCount)
    }

    func testQuestionsRecordAIAnswerSeparatelyWhenCandidateIsSilent() {
        let start = Date(timeIntervalSince1970: 0)
        let question = ConversationTurn(
            speaker: .interviewer,
            text: "Summarize the launch plan.",
            timestamp: start,
            confidence: 0.9
        )
        let response = AIResponse(
            text: "The launch is planned for next Tuesday.",
            questionText: question.text,
            model: .gemini25Flash,
            confidence: 0.9
        )

        let report = MeetingReport.build(
            turns: [question],
            responses: [response],
            profileName: "T",
            sessionCost: 0,
            inputTokens: 0,
            outputTokens: 0,
            sessionStartedAt: start,
            generatedAt: start.addingTimeInterval(10)
        )

        XCTAssertNil(report.questionsAsked[0].answerWordCount)
        XCTAssertEqual(report.questionsAsked[0].aiAnswerWordCount, 7)
    }

    func testAnswerSpanIsReportedAcrossMultipleAnswers() {
        let start = Date(timeIntervalSince1970: 0)
        let report = MeetingReport.build(
            turns: [
                ConversationTurn(speaker: .interviewer, text: "Q1?", timestamp: start, confidence: 0.9),
                ConversationTurn(speaker: .candidate, text: "Yes", timestamp: start.addingTimeInterval(1), confidence: 0.9),
                ConversationTurn(speaker: .interviewer, text: "Q2?", timestamp: start.addingTimeInterval(2), confidence: 0.9),
                ConversationTurn(speaker: .candidate, text: "One two three four", timestamp: start.addingTimeInterval(3), confidence: 0.9),
            ],
            responses: [], profileName: "T", sessionCost: 0, inputTokens: 0, outputTokens: 0,
            sessionStartedAt: start, generatedAt: start.addingTimeInterval(60)
        )

        XCTAssertEqual(report.shortestAnswerWords, 1)
        XCTAssertEqual(report.longestAnswerWords, 4)
    }

    // MARK: - Pace

    /// Pace is per speaking-second, not per wall-clock-second, or a long silent
    /// meeting would report an alarmingly slow speaker.
    func testPaceIgnoresSilenceAndStaysInASaneRange() {
        let start = Date(timeIntervalSince1970: 0)
        let report = MeetingReport.build(
            turns: [ConversationTurn(
                speaker: .candidate,
                text: String(repeating: "word ", count: 150).trimmingCharacters(in: .whitespaces),
                timestamp: start.addingTimeInterval(5),
                confidence: 0.9
            )],
            responses: [], profileName: "T", sessionCost: 0, inputTokens: 0, outputTokens: 0,
            sessionStartedAt: start,
            generatedAt: start.addingTimeInterval(1800) // 30 minutes, mostly silence
        )

        XCTAssertGreaterThan(report.candidateWordsPerMinute, 100)
        XCTAssertLessThan(report.candidateWordsPerMinute, 260)
        XCTAssertNotNil(report.paceAssessment)
    }

    @MainActor
    func testCompactSummaryIncludesCandidateOnlyConversation() {
        let summary = MeetingReportService.buildCompactSummary(
            turns: [ConversationTurn(
                speaker: .candidate,
                text: "We should retry failed jobs with bounded backoff",
                confidence: 0.9
            )],
            responses: []
        )

        XCTAssertTrue(summary.contains("You"))
        XCTAssertTrue(summary.contains("bounded backoff"))
        XCTAssertFalse(summary.contains("No transcribed speech"))
    }
}
