import Foundation
import XCTest
import AppKit
@testable import MeetingFlow

/// STT vocabulary hints, lost-speech recovery and name-aware routing.
final class LiveVocabularyAndRecoveryTests: XCTestCase {

    // MARK: - Vocabulary

    func testVocabularyComesFromTheAccountNameAndProfile() {
        var profile = UserProfile()
        profile.companyName = "Stripe"
        profile.jobDescription = "You will work with PostgreSQL and Kafka on AWS."
        let terms = STTVocabulary.build(fullName: "Rayan Rizon", profile: profile)
        XCTAssertEqual(Array(terms.prefix(3)), ["Rayan", "Rayan Rizon", "Stripe"])
        for term in ["PostgreSQL", "Kafka", "AWS"] {
            XCTAssertTrue(terms.contains(term), "missing \(term) in \(terms)")
        }
        // The factory role placeholder adds nothing.
        XCTAssertTrue(STTVocabulary.build(fullName: "", profile: UserProfile()).isEmpty)
    }

    func testRelayURLCarriesEachTermAsARepeatedKeyterm() throws {
        let url = try XCTUnwrap(StreamingLaneEngine.relayURL(
            kind: .soniox, lane: "microphone", languageHint: "en", keyterms: ["Rayan", "C++"]
        ))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.filter { $0.name == "keyterm" }.map(\.value), ["Rayan", "C++"])
        // The `+` must survive the query encoding, or the relay reads "C  ".
        XCTAssertTrue(url.absoluteString.contains("keyterm=C%2B%2B"), url.absoluteString)
        // Deepgram bills keyterms as an add-on: its lanes never carry them.
        for kind in [StreamingLaneEngine.StreamKind.flux, .nova3] {
            let deepgram = try XCTUnwrap(StreamingLaneEngine.relayURL(
                kind: kind, lane: "microphone", languageHint: "en", keyterms: ["Rayan"]
            ))
            XCTAssertFalse(deepgram.absoluteString.contains("keyterm"), "\(kind)")
        }
        // At most ten reach Soniox.
        let many = try XCTUnwrap(StreamingLaneEngine.relayURL(
            kind: .soniox, lane: "microphone", languageHint: "en", keyterms: (1...20).map { "Term\($0)" }
        ))
        let sent = URLComponents(url: many, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "keyterm" }
        XCTAssertEqual(sent?.count, 10)
    }

    func testFinalTextIsCorrectedAgainstTheVocabularyForFree() {
        defer { STTVocabulary.setForTesting([]) }
        STTVocabulary.setForTesting(["Rayan", "PostgreSQL", "MySQL", "C++"])
        XCTAssertEqual(STTVocabulary.correct("We moved from my sql to postgres QL in c plus plus."),
                       "We moved from MySQL to PostgreSQL in C++.")
        XCTAssertEqual(STTVocabulary.correct("Ryan, can you check it?"), "Ryan, can you check it?",
                       "names and ordinary words are never rewritten")
        STTVocabulary.setForTesting([])
        XCTAssertEqual(STTVocabulary.correct("my sql"), "my sql", "no vocabulary, no change")
    }

    // MARK: - Lost-speech recovery

    private func tone(_ seconds: Double) -> [Float] {
        (0..<Int(AppConfig.audioSampleRate * seconds)).map { 0.2 * sin(Float($0) * 0.05) }
    }

    private func silence(_ seconds: Double) -> [Float] {
        [Float](repeating: 0, count: Int(AppConfig.audioSampleRate * seconds))
    }

    func testRecorderReturnsOnlySpeechTheProviderNeverCommitted() {
        let recorder = StreamingGapRecorder()
        recorder.record(tone(1))
        recorder.markCommitted()
        recorder.markTurnOpen()
        recorder.record(silence(1) + tone(2) + silence(1))
        let lost = recorder.takeUncommittedSpeech()
        let seconds = Double(lost.count) / AppConfig.audioSampleRate
        XCTAssertEqual(seconds, 2.5, accuracy: 0.11, "2 s of speech plus padding")
        XCTAssertTrue(recorder.takeUncommittedSpeech().isEmpty, "taking empties it")
        recorder.markTurnOpen()
        recorder.record(silence(3))
        XCTAssertTrue(recorder.takeUncommittedSpeech().isEmpty, "silence is not lost speech")
        recorder.record(tone(3))
        XCTAssertTrue(recorder.takeUncommittedSpeech().isEmpty,
                      "loud audio the provider answered without opening a turn was its verdict")
    }

    func testRecorderMeasuresSpeechSentWithNoReply() {
        let recorder = StreamingGapRecorder()
        recorder.record(tone(4))
        recorder.record(silence(2))
        XCTAssertEqual(recorder.speechSecondsWithoutReply, 4, accuracy: 0.01)
        recorder.markReply()
        XCTAssertEqual(recorder.speechSecondsWithoutReply, 0)
    }

    func testRecoveryWindowAndStallThresholdStayInTheirBudgets() {
        // Longer than a long question; well under the memory a lane can spare.
        XCTAssertGreaterThanOrEqual(AppConfig.streamingGapRecoverySeconds, 30)
        XCTAssertLessThanOrEqual(AppConfig.streamingGapRecoverySeconds, 60)
        // Above the relay's 5 s Soniox keepalive, far below the 30 s watchdog.
        XCTAssertGreaterThan(AppConfig.streamingReplyStallSpeechSeconds, 5)
        XCTAssertLessThan(AppConfig.streamingReplyStallSpeechSeconds, 30)
    }

    // MARK: - Name-aware routing

    private func context(name: String = "", lastAnswered: String = "") -> LiveTurnDecisionContext {
        LiveTurnDecisionContext(recentTurns: [], meetingType: "meeting", userName: name, lastAnswered: lastAnswered)
    }

    private func localRoute(_ text: String, _ context: LiveTurnDecisionContext) -> LiveTurnRoute? {
        let analysis = QuestionClassifier.shared.analyze(text)
        return LiveTurnRoutingPolicy.localDecision(text: text, phase: .final, analysis: analysis, context: context)?.route
    }

    func testAQuestionForAColleagueIsSentToJevInsteadOfAnsweredLocally() {
        let text = "Raj, how is the migration going?"
        XCTAssertEqual(QuestionClassifier.shared.analyze(text).intent, .question)
        XCTAssertNil(localRoute(text, context(name: "Rayan Rizon")))
        XCTAssertEqual(localRoute("Ryan, how is the migration going?", context(name: "Rayan Rizon")), .answer,
                       "a misspelling of the user's own name is still the user")
        XCTAssertEqual(localRoute("How is the migration going?", context(name: "Rayan Rizon")), .answer)
    }

    func testARestatedQuestionIsSentToJev() {
        let last = "Why did you choose Postgres over MongoDB for the ledger?"
        XCTAssertNil(localRoute("So why did you choose Postgres for the ledger?", context(lastAnswered: last)))
        XCTAssertEqual(localRoute("How would you shard the ledger across regions?", context(lastAnswered: last)), .answer)
    }

    func testLastAnsweredIsTheQuestionBeforeTheLatestSuggestion() {
        let history = [
            ConversationTurn(speaker: .interviewer, text: "Tell me about yourself.", timestamp: Date(), confidence: 1),
            ConversationTurn(speaker: .ai, text: "I'm a backend engineer…", timestamp: Date(), confidence: 1),
            ConversationTurn(speaker: .interviewer, text: "Why did you choose Postgres?", timestamp: Date(), confidence: 1),
            ConversationTurn(speaker: .ai, text: "Because of transactions…", timestamp: Date(), confidence: 1),
            ConversationTurn(speaker: .candidate, text: "Right, and…", timestamp: Date(), confidence: 1),
        ]
        let built = LiveTurnDecisionContext.from(history: history, before: nil, meetingType: .interview, userName: " Rayan ")
        XCTAssertEqual(built.lastAnswered, "Why did you choose Postgres?")
        XCTAssertEqual(built.userName, "Rayan")
        XCTAssertEqual(LiveTurnDecisionContext.from(history: [], before: nil, meetingType: .interview).lastAnswered, "")
    }
}

/// Windows AppKit makes for us (pickers, alerts) must follow stealth too.
@MainActor
final class StealthWindowSweeperTests: XCTestCase {
    func testSweepExcludesEveryWindowAndRestoresOnlyWhatItChanged() {
        let picker = NSOpenPanel()
        picker.sharingType = .readOnly
        let alert = NSAlert().window
        alert.sharingType = .readOnly
        let ownStealthWindow = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        ownStealthWindow.sharingType = .none

        let changed = NSHashTable<NSWindow>.weakObjects()
        XCTAssertEqual(StealthWindowSweeper.exclude([picker, alert, ownStealthWindow], recordingIn: changed), 2)
        XCTAssertEqual(picker.sharingType, .none)
        XCTAssertEqual(alert.sharingType, .none)
        // A second sweep finds nothing new.
        XCTAssertEqual(StealthWindowSweeper.exclude([picker, alert, ownStealthWindow], recordingIn: changed), 0)

        StealthWindowSweeper.restore(changed)
        XCTAssertEqual(picker.sharingType, .readOnly)
        XCTAssertEqual(alert.sharingType, .readOnly)
        XCTAssertEqual(ownStealthWindow.sharingType, .none, "a window that manages itself is left alone")
    }
}
