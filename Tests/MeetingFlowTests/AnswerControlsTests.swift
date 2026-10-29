import XCTest
@testable import MeetingFlow

final class AnswerControlsTests: XCTestCase {

    // MARK: Key-line highlights

    func testLeadAndExampleSentencesAreFound() {
        let text = "I stay calm under pressure and plan backwards from the deadline. I agree what must ship first. For example, at Acme we cut reporting to ship payments on time. It worked."
        let ranges = FormattedResponseText.keyLineRanges(in: text)
        XCTAssertEqual(ranges.lead.map { String(text[$0]) }, "I stay calm under pressure and plan backwards from the deadline.")
        XCTAssertEqual(ranges.example.map { String(text[$0]) }, "For example, at Acme we cut reporting to ship payments on time.")
    }

    func testNoLeadForBulletsOrOneSentenceAnswers() {
        XCTAssertNil(FormattedResponseText.keyLineRanges(in: "• First point\n• Second point that is long enough to count").lead)
        XCTAssertNil(FormattedResponseText.keyLineRanges(in: "Yes, I can start in March.").lead)
    }

    func testLeadStopsAtLineBreak() {
        let text = "Start with impact\nThen explain how you contained it and what changed afterwards in the process."
        let ranges = FormattedResponseText.keyLineRanges(in: text)
        XCTAssertEqual(ranges.lead.map { String(text[$0]) }, "Start with impact")
    }

    func testExampleInsideABulletIsFound() {
        let text = "Here is how.\n• For instance, I paired with the new hire for a week.\n• Then I handed over."
        let example = FormattedResponseText.keyLineRanges(in: text).example
        XCTAssertEqual(example.map { String(text[$0]) }, "For instance, I paired with the new hire for a week.")
    }

    func testHighlightsAreOffByDefault() throws {
        let attributed = try XCTUnwrap(FormattedResponseText.attributedAnswer("I plan backwards from the deadline. Then I agree scope with everyone involved early."))
        XCTAssertTrue(attributed.runs.allSatisfy { $0.inlinePresentationIntent == nil })
        let highlighted = try XCTUnwrap(FormattedResponseText.attributedAnswer("I plan backwards from the deadline. Then I agree scope with everyone involved early.", highlightsKeyLines: true))
        // The lead line keeps full brightness and the rest steps back: no
        // weight, no wash.
        XCTAssertTrue(highlighted.runs.allSatisfy { $0.inlinePresentationIntent == nil && $0.backgroundColor == nil })
        let lead = try XCTUnwrap(highlighted.runs.first)
        XCTAssertNil(lead.foregroundColor)
        XCTAssertTrue(highlighted.runs.contains { $0.foregroundColor != nil })
    }

    // MARK: Misheard question

    func testCorrectedTurnKeepsIdentity() {
        var turn = ConversationTurn(speaker: .interviewer, text: "Have you used Cuban Eddies?", confidence: 0.8,
                                    speakerIdentityID: "voice:2", speakerName: "Mina")
        turn.voiceNumber = 2
        let fixed = turn.replacingText("Have you used Kubernetes?")
        XCTAssertEqual(fixed.id, turn.id)
        XCTAssertEqual(fixed.speaker, .interviewer)
        XCTAssertEqual(fixed.timestamp, turn.timestamp)
        XCTAssertEqual(fixed.speakerName, "Mina")
        XCTAssertEqual(fixed.voiceNumber, 2)
        XCTAssertEqual(fixed.text, "Have you used Kubernetes?")
    }

    @MainActor
    func testCorrectionUpdatesTheTranscriptButNeverAnAIAnswer() {
        let context = ConversationContextManager.shared
        let saved = context.history
        defer { context.restoreHistory(saved) }
        let question = ConversationTurn(speaker: .interviewer, text: "Tell me about cube control", confidence: 0.9)
        let answer = ConversationTurn(speaker: .ai, text: "An answer", confidence: 1)
        context.restoreHistory([question, answer])
        context.correctTurnText(turnID: question.id, text: "  Tell me about Kubernetes  ")
        context.correctTurnText(turnID: answer.id, text: "Rewritten")
        XCTAssertEqual(context.history.first?.text, "Tell me about Kubernetes")
        XCTAssertEqual(context.history.last?.text, "An answer")
    }

    func testSteeringNoteIsQuotedAsTheUsersOwnWords() {
        let instruction = ResponseManager.steeringInstruction(for: "mention my Python project")
        XCTAssertTrue(instruction.contains("\"mention my Python project\""))
        XCTAssertTrue(instruction.contains("not something said in the meeting"))
    }

    // MARK: Shortcuts

    func testEveryMeetingTypeHasAShortcutPerRefineChip() {
        for type in MeetingType.allCases {
            XCTAssertLessThanOrEqual(InteractionIntent.available(for: type).count, MeetingShortcut.refineKeyCodes.count, "\(type)")
        }
        XCTAssertEqual(Set(MeetingShortcut.refineKeyCodes).count, MeetingShortcut.refineKeyCodes.count)
    }

    // MARK: Style preview

    func testPreviewFollowsLengthAndBullets() {
        let concise = ResponseStyleSample.make(tone: .balanced, length: .concise, bullets: false, isInterview: true)
        let full = ResponseStyleSample.make(tone: .balanced, length: .comprehensive, bullets: false, isInterview: true)
        XCTAssertLessThan(concise.answer.count, full.answer.count)
        let bulleted = ResponseStyleSample.make(tone: .balanced, length: .detailed, bullets: true, isInterview: true)
        XCTAssertEqual(bulleted.answer.components(separatedBy: "\n").filter { $0.hasPrefix("• ") }.count, 2)
        XCTAssertNotEqual(ResponseStyleSample.make(tone: .formal, length: .concise, bullets: false, isInterview: false).question,
                          concise.question)
    }

    func testEveryToneHasItsOwnPreview() {
        let answers = ResponseTone.allCases.map {
            ResponseStyleSample.make(tone: $0, length: .detailed, bullets: false, isInterview: true).answer
        }
        XCTAssertEqual(Set(answers).count, ResponseTone.allCases.count)
    }

    // MARK: Recently Deleted

    @MainActor
    func testDeletedMeetingCanBeRestoredUntilErased() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(storageDirectory: root) { data, url, _ in try data.write(to: url) }
        store.saveSession(turns: [.init(speaker: .interviewer, text: "Why this role?", confidence: 1)], profileName: "Fixture")
        let id = try XCTUnwrap(store.summaries.first?.id)
        let file = root.appendingPathComponent("sessions/\(id.uuidString).json")

        store.moveToRecentlyDeleted(id: id)
        store.flushPendingWrites()
        XCTAssertTrue(store.summaries.isEmpty)
        XCTAssertEqual(store.recentlyDeleted.map(\.id), [id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "a deleted meeting stays restorable")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("deleted_index.json").path))

        store.restoreDeleted(id: id)
        XCTAssertEqual(store.summaries.map(\.id), [id])
        XCTAssertTrue(store.recentlyDeleted.isEmpty)

        store.moveToRecentlyDeleted(id: id)
        store.eraseDeleted(id: id)
        store.flushPendingWrites()
        XCTAssertTrue(store.recentlyDeleted.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    @MainActor
    func testDeletedMeetingCannotBeEditedOrOpened() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(storageDirectory: root) { data, url, _ in try data.write(to: url) }
        let turn = ConversationTurn(speaker: .interviewer, text: "Why this role?", confidence: 1)
        store.saveSession(turns: [turn], profileName: "Fixture")
        let id = try XCTUnwrap(store.summaries.first?.id)
        store.moveToRecentlyDeleted(id: id)
        XCTAssertNil(store.nameSpeaker(sessionID: id, turnID: turn.id, name: "Mina", allMatchingVoice: false))
        let opened = await store.loadFullSession(id: id)
        XCTAssertNil(opened)
    }

    func testDeletedMeetingCountsDownThirtyDays() throws {
        let summary = SessionSummary(id: UUID(), date: Date(), profileName: "P", turnCount: 1, questionCount: 1, durationSeconds: 60)
        let deletedAt = Date(timeIntervalSince1970: 1_000_000)
        let entry = DeletedSession(summary: summary, deletedAt: deletedAt)
        XCTAssertEqual(entry.daysLeft(now: deletedAt.addingTimeInterval(3600)), 29)
        XCTAssertFalse(entry.isExpired(now: deletedAt.addingTimeInterval(29 * 86_400)))
        XCTAssertTrue(entry.isExpired(now: deletedAt.addingTimeInterval(30 * 86_400)))
        XCTAssertEqual(entry.daysLeft(now: deletedAt.addingTimeInterval(31 * 86_400)), 0)
    }
}

extension AnswerControlsTests {
    /// "One example is…" opens the answer; the real example comes later.
    func testExampleSkipsAnOpeningThatSoundsLikeOne() {
        let text = "One example is a billing release we had three weeks to ship. I agreed scope early. For example, we moved reporting to a later release."
        let ranges = FormattedResponseText.keyLineRanges(in: text)
        XCTAssertEqual(ranges.lead.map { String(text[$0]) }, "One example is a billing release we had three weeks to ship.")
        XCTAssertEqual(ranges.example.map { String(text[$0]) }, "For example, we moved reporting to a later release.")
    }
}

extension AnswerControlsTests {
    func testAnswerNowAnswersTheOtherPersonNotYourOwnReply() {
        let question = ConversationTurn(speaker: .interviewer, text: "Tell me about a tight deadline.", confidence: 1)
        let mine = ConversationTurn(speaker: .candidate, text: "Sure, let me think about that.", confidence: 1)
        let answer = ConversationTurn(speaker: .ai, text: "An answer", confidence: 1)
        XCTAssertEqual(ResponseManager.latestTurnToAnswer(in: [question, mine, answer])?.id, question.id)
        XCTAssertNil(ResponseManager.latestTurnToAnswer(in: [mine, answer]), "your own speech is never answered")
    }
}

extension AnswerControlsTests {
    func testFollowUpEmailTakesTheSubjectLineFromTheDraft() {
        let mail = FollowUpEmail.compose("Subject: Next steps on billing\n\nHi Mina,\nThanks for today.")
        XCTAssertEqual(mail.subject, "Next steps on billing")
        XCTAssertEqual(mail.body, "Hi Mina,\nThanks for today.")
        XCTAssertEqual(FollowUpEmail.compose("Hi Mina").subject, FollowUpEmail.defaultSubject)
        let url = FollowUpEmail.mailtoURL("Hi & thanks")
        XCTAssertEqual(url?.scheme, "mailto")
        XCTAssertTrue(url?.absoluteString.contains("body=Hi%20%26%20thanks") ?? false)
    }
}
