import XCTest
@testable import MeetingFlow

final class TurnContinuationTests: XCTestCase {
    private let committedAt = Date(timeIntervalSince1970: 1_000)

    private func turn(
        _ text: String,
        at offset: TimeInterval,
        speaker: SpeakerLabel = .interviewer,
        source: TranscriptSource = .systemAudio,
        voice: String? = "soniox:1",
        pause: TimeInterval? = nil
    ) -> ConversationTurn {
        var turn = ConversationTurn(speaker: speaker, text: text,
                                    timestamp: committedAt.addingTimeInterval(offset), confidence: 0.9,
                                    transcriptSource: source, speakerIdentityID: voice)
        turn.pauseBefore = pause
        return turn
    }

    func testFragmentResumedWithinWindowJoinsThePreviousTurn() {
        let previous = turn("Recently?", at: -1)
        let continued = ConversationContextManager.continuedTurn(
            previous: previous, incoming: turn("The Jamuna River?", at: 0.8), previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2))
        XCTAssertEqual(continued?.text, "Recently? The Jamuna River?")
        XCTAssertEqual(continued?.id, previous.id)
        XCTAssertEqual(continued?.timestamp, previous.timestamp)
    }

    func testSpeechStartedBeforeTheCommitStillJoins() {
        let continued = ConversationContextManager.continuedTurn(
            previous: turn("Have you visited", at: -2), incoming: turn("the river at night?", at: -0.2),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2))
        XCTAssertEqual(continued?.text, "Have you visited the river at night?")
    }

    func testLaterSpeechIsATurnOfItsOwn() {
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn("Recently?", at: -1), incoming: turn("Next question.", at: 2),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2)))
    }

    func testAnotherVoiceNeverJoins() {
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn("Recently?", at: -1), incoming: turn("Yes.", at: 0.5, voice: "soniox:2"),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2)))
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn("Recently?", at: -1), incoming: turn("Yes.", at: 0.5, speaker: .candidate),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2)))
    }

    func testMicrophoneTurnsBesideSystemAudioNeverJoin() {
        // `.microphone` turns can still be reclaimed whole as speaker bleed.
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn("I worked on", at: -1, speaker: .candidate, source: .microphone, voice: nil),
            incoming: turn("the payments team.", at: 0.5, speaker: .candidate, source: .microphone, voice: nil),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2)))
    }

    func testMicrophoneOnlyMeetingJoins() {
        let continued = ConversationContextManager.continuedTurn(
            previous: turn("Tell me about", at: -1, source: .microphoneOnly),
            incoming: turn("your last project.", at: 0.4, source: .microphoneOnly),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2))
        XCTAssertEqual(continued?.text, "Tell me about your last project.")
    }

    func testWordLimitStopsAMonologueBecomingOneTurn() {
        let long = Array(repeating: "word", count: ConversationContextManager.continuationWordLimit).joined(separator: " ")
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn(long, at: -1), incoming: turn("And more?", at: 0.3),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2)))
    }

    func testNoPreviousCommitNoJoin() {
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn("Recently?", at: -1), incoming: turn("Right?", at: 0.3), previousAddedAt: nil, now: committedAt))
    }

    func testProviderPauseDecidesOnALaggingLane() {
        // Ten seconds behind: the local onset is clamped to the previous commit
        // and the commit lands late, but the provider clock still sees the pause.
        let lagging = committedAt.addingTimeInterval(12)
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn("Why?", at: -1), incoming: turn("Okay. What would you do next time?", at: 0, pause: 5.4),
            previousAddedAt: committedAt, now: lagging))
        XCTAssertEqual(ConversationContextManager.continuedTurn(
            previous: turn("So tell me, how", at: -1), incoming: turn("did you handle it?", at: 0, pause: 0.6),
            previousAddedAt: committedAt, now: lagging)?.text, "So tell me, how did you handle it?")
    }

    func testWithoutProviderClockLateCommitsStayApart() {
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn("Why?", at: -1), incoming: turn("Okay.", at: 0),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(12)))
    }

    func testRelayFrameCarriesItsSpeechTiming() {
        let frame = #"{"type":"TurnInfo","event":"EndOfTurn","transcript":"Recently?","speech_start":4.0,"speech_end":4.6}"#
        guard case .turnEnded(_, _, _, let window)? = DeepgramFluxEngine.parse(Data(frame.utf8)) else {
            return XCTFail("Final frame lost")
        }
        XCTAssertEqual(window, 4.0...4.6)
    }

    func testFluxAudioWindowIsNotSpeechTiming() {
        // Flux windows include the silence: every turn starts where the last ended.
        let frame = #"{"type":"TurnInfo","event":"EndOfTurn","transcript":"Why?","audio_window_start":8.2,"audio_window_end":9.9}"#
        guard case .turnEnded(_, _, _, let window)? = DeepgramFluxEngine.parse(Data(frame.utf8)) else {
            return XCTFail("Final frame lost")
        }
        XCTAssertNil(window)
    }

    func testWordRepeatedAcrossTheSeamIsKeptOnce() {
        XCTAssertEqual(ConversationContextManager.joinedContinuation("Hi. Thanks.", "Thanks for joining."),
                       "Hi. Thanks for joining.")
        XCTAssertEqual(ConversationContextManager.joinedContinuation("Thanks.", "Thanks for joining."),
                       "Thanks for joining.")
        XCTAssertEqual(ConversationContextManager.joinedContinuation("Recently?", "The Jamuna River?"),
                       "Recently? The Jamuna River?")
        // Two repeated words go together; an unrelated shared word stays.
        XCTAssertEqual(ConversationContextManager.joinedContinuation("Tell me about", "me about yourself."),
                       "Tell me about yourself.")
        XCTAssertEqual(ConversationContextManager.joinedContinuation("I said no.", "Really, no."),
                       "I said no. Really, no.")
    }
}
