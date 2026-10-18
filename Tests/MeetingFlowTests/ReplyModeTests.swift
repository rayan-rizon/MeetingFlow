import XCTest
@testable import MeetingFlow

final class ReplyModeTests: XCTestCase {
    func testOnlyWhenIAskNeverAnswersOrSpeculatesOnItsOwn() {
        XCTAssertFalse(ReplyModePolicy.answersAutomatically(.onRequest))
        XCTAssertFalse(ReplyModePolicy.allowsSpeculation(.onRequest))
        XCTAssertTrue(ReplyModePolicy.answersAutomatically(.questions))
        XCTAssertTrue(ReplyModePolicy.answersAutomatically(.everything))
    }

    func testEverythingAnswersTheOtherPersonButNotAcknowledgementsOrYou() {
        XCTAssertTrue(ReplyModePolicy.bypassesRouting(.everything, speaker: .interviewer, source: .systemAudio, words: 12))
        XCTAssertFalse(ReplyModePolicy.bypassesRouting(.everything, speaker: .interviewer, source: .systemAudio, words: 2), "“okay thanks”")
        XCTAssertFalse(ReplyModePolicy.bypassesRouting(.everything, speaker: .candidate, source: .microphone, words: 12))
        XCTAssertFalse(ReplyModePolicy.bypassesRouting(.everything, speaker: .interviewer, source: .microphoneOnly, words: 12),
                       "unattributed microphone audio may be the user")
        XCTAssertFalse(ReplyModePolicy.bypassesRouting(.questions, speaker: .interviewer, source: .systemAudio, words: 12))
    }

    func testPauseAnswerOnlyInQuestionsModeWhenEnabled() {
        XCTAssertTrue(ReplyModePolicy.waitsForPause(.questions, enabled: true, speaker: .interviewer, words: 8))
        XCTAssertFalse(ReplyModePolicy.waitsForPause(.questions, enabled: false, speaker: .interviewer, words: 8))
        XCTAssertFalse(ReplyModePolicy.waitsForPause(.questions, enabled: true, speaker: .interviewer, words: 2))
        XCTAssertFalse(ReplyModePolicy.waitsForPause(.questions, enabled: true, speaker: .candidate, words: 8))
        XCTAssertFalse(ReplyModePolicy.waitsForPause(.everything, enabled: true, speaker: .interviewer, words: 8))
        XCTAssertFalse(ReplyModePolicy.waitsForPause(.onRequest, enabled: true, speaker: .interviewer, words: 8))
    }

    func testPauseAnswerIsCancelledByNewSpeechOrAnAnswer() {
        let id = UUID()
        let text = "So walk me through your last project"
        func valid(_ latest: (UUID, String, SpeakerLabel)?, speaking: Bool = false, generating: Bool = false) -> Bool {
            ReplyModePolicy.pauseAnswerStillValid(skippedID: id, skippedText: text, latest: latest.map { (id: $0.0, text: $0.1, speaker: $0.2) },
                                                  someoneSpeaking: speaking, isGenerating: generating)
        }
        XCTAssertTrue(valid((id, text, .interviewer)))
        XCTAssertTrue(valid((UUID(), "Okay. " + text, .interviewer)), "merged into the earlier turn")
        XCTAssertFalse(valid((UUID(), "Something new entirely", .interviewer)), "they said something else since")
        XCTAssertFalse(valid((UUID(), "I worked on billing", .candidate)), "the user started answering")
        XCTAssertFalse(valid((id, text, .interviewer), speaking: true))
        XCTAssertFalse(valid((id, text, .interviewer), generating: true))
        XCTAssertFalse(valid(nil))
    }

    func testNoticesSayWhatHappensNext() {
        XCTAssertTrue(ReplyModePolicy.skippedNotice(isWaitingForMore: false, pauseSeconds: 3).contains("3s"))
        XCTAssertTrue(ReplyModePolicy.skippedNotice(isWaitingForMore: false, pauseSeconds: nil).contains("Answer now"))
        XCTAssertTrue(ReplyModePolicy.skippedNotice(isWaitingForMore: true, pauseSeconds: 3).contains("finish"))
    }

    func testModeDefaultsToQuestions() {
        let saved = UserDefaults.standard.string(forKey: ReplyMode.defaultsKey)
        defer { UserDefaults.standard.set(saved, forKey: ReplyMode.defaultsKey) }
        UserDefaults.standard.removeObject(forKey: ReplyMode.defaultsKey)
        XCTAssertEqual(ReplyMode.current, .questions)
        UserDefaults.standard.set("nonsense", forKey: ReplyMode.defaultsKey)
        XCTAssertEqual(ReplyMode.current, .questions)
    }
}

extension ReplyModeTests {
    /// The real entry point, not just the policy: in Only when I ask, a clear
    /// question from the other person starts nothing.
    @MainActor
    func testOnlyWhenIAskLeavesAQuestionUnanswered() async {
        let saved = UserDefaults.standard.string(forKey: ReplyMode.defaultsKey)
        defer { UserDefaults.standard.set(saved, forKey: ReplyMode.defaultsKey) }
        UserDefaults.standard.set(ReplyMode.onRequest.rawValue, forKey: ReplyMode.defaultsKey)
        let manager = ResponseManager.shared
        let turn = ConversationTurn(speaker: .interviewer, text: "Can you walk me through your most recent project?",
                                    confidence: 0.95, transcriptSource: .systemAudio)
        await manager.generateResponse(for: turn)
        XCTAssertFalse(manager.isGenerating)
        XCTAssertNil(manager.streamingQuestionText)
    }

    /// A "Not a question" notice from Questions only must not outlive a switch to
    /// Only when I ask: that mode judges nothing, so the notice would describe a
    /// line it never looked at.
    @MainActor
    func testOnlyWhenIAskClearsAStaleSkippedNotice() async {
        let saved = UserDefaults.standard.string(forKey: ReplyMode.defaultsKey)
        defer { UserDefaults.standard.set(saved, forKey: ReplyMode.defaultsKey) }
        let manager = ResponseManager.shared
        let ack = ConversationTurn(speaker: .interviewer, text: "Okay, thanks.", confidence: 0.95, transcriptSource: .systemAudio)

        UserDefaults.standard.set(ReplyMode.questions.rawValue, forKey: ReplyMode.defaultsKey)
        await manager.generateResponse(for: ack)
        XCTAssertNotNil(manager.skippedReplyNotice, "Questions only explains why nothing was answered")

        UserDefaults.standard.set(ReplyMode.onRequest.rawValue, forKey: ReplyMode.defaultsKey)
        await manager.generateResponse(for: ack)
        XCTAssertNil(manager.skippedReplyNotice)
    }
}
