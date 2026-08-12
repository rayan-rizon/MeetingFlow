import XCTest
@testable import MeetingFlow

/// The latency that actually matters for a live meeting assistant: how long after
/// the other person stops speaking before their question is committed and the AI
/// starts generating an answer.
///
/// It is the sum of four independent delays, none of which is visible from any
/// single file, which is how it grew to five seconds without anyone choosing
/// that number:
///
///   1. VAD silence hangover — nothing is even sent until it elapses
///   2. Audio chunk quantization — VAD only decides on 300ms boundaries
///   3. Cloud STT round trip — measured at runtime, not asserted here
///   4. Post-final commit window — held open for a possible continuation
///
/// These tests pin the parts the app controls. They are arithmetic on config
/// constants, deliberately: that is exactly how the regression happened, and it
/// is the only part of the budget that can be checked without a live meeting.
final class SpeakerToAnswerLatencyTests: XCTestCase {

    /// Worst-case hangover for one pipeline, in seconds, after the Rust VAD's
    /// adaptive stretch and its ceiling.
    private func worstCaseHangoverSeconds(baseMs: Int) -> Double {
        let framesPerSecond = 1.0 / AppConfig.audioChunkDuration
        let baseFrames = max(1, Int((Double(baseMs) / 1000.0 * framesPerSecond).rounded(.up)))
        let ceilingFrames = Int((Double(AppConfig.maxVadSilenceHangoverMs) / 1000.0 * framesPerSecond).rounded(.up))
        // Matches `VadInner::effective_hangover_frames`: 2x for a long utterance,
        // clamped to the ceiling, and never below the configured base.
        let stretched = min(baseFrames * 2, max(ceilingFrames, baseFrames))
        return Double(stretched) * AppConfig.audioChunkDuration
    }

    /// The interviewer's question arrives on the system-audio pipeline, so its
    /// hangover is the one on the critical path. A question long enough to
    /// trigger the 2x stretch is the common case, not the edge case.
    func testSpeakerHangoverStaysWithinTheLatencyBudget() {
        let worstCase = worstCaseHangoverSeconds(baseMs: AppConfig.systemAudioVadHangoverMs)

        XCTAssertLessThanOrEqual(
            worstCase,
            1.8,
            "Uncapped, the 1400ms speaker base stretched to 3.0s of dead air before anything was sent"
        )
        XCTAssertGreaterThanOrEqual(
            worstCase,
            Double(AppConfig.systemAudioVadHangoverMs) / 1000.0,
            "The cap must never shorten the configured base — conferencing jitter still needs it"
        )
    }

    func testMicrophoneHangoverStaysWithinTheLatencyBudget() {
        XCTAssertLessThanOrEqual(worstCaseHangoverSeconds(baseMs: AppConfig.vadSilenceHangoverMs), 1.8)
    }

    /// A finished question does not need the ambiguity window that an unfinished
    /// sentence does.
    func testCompletedInterviewerQuestionCommitsFasterThanAnOpenSentence() {
        let question = STTService.postFinalCommitDelay(.init(
            isInterviewerTurn: true,
            text: "So how would you scale that to a million users?",
            intent: .question
        ))
        let openSentence = STTService.postFinalCommitDelay(.init(
            isInterviewerTurn: true,
            text: "I have",
            intent: .statement
        ))

        XCTAssertEqual(question, AppConfig.completedQuestionCommitDelay)
        XCTAssertEqual(openSentence, AppConfig.postTranscriptionCommitDelay)
        XCTAssertLessThan(question, openSentence)
    }

    /// The candidate's own speech is not on the answer path, and committing it
    /// early would fragment their answers.
    func testCandidateTurnsKeepTheFullContinuationWindow() {
        XCTAssertEqual(
            STTService.postFinalCommitDelay(.init(
                isInterviewerTurn: false,
                text: "Does that answer your question?",
                intent: .question
            )),
            AppConfig.postTranscriptionCommitDelay
        )
    }

    /// Punctuation and classification must agree. Either signal alone starts
    /// answering half a sentence.
    func testFastCommitRequiresBothPunctuationAndQuestionIntent() {
        XCTAssertFalse(STTService.isCompletedQuestion(text: "Tell me about yourself", intent: .question))
        XCTAssertFalse(STTService.isCompletedQuestion(text: "Walk me through it.", intent: .instruction))
        XCTAssertFalse(STTService.isCompletedQuestion(text: "So?", intent: .question), "One word is a fragment")
        XCTAssertTrue(STTService.isCompletedQuestion(text: "Why not?", intent: .question))
    }

    /// The whole point of the exercise: the delays the app fully controls have to
    /// leave room for a cloud round trip inside a budget a user reads as "fast".
    func testAppControlledDelaysLeaveRoomForACloudRoundTrip() {
        let hangover = worstCaseHangoverSeconds(baseMs: AppConfig.systemAudioVadHangoverMs)
        let quantization = AppConfig.audioChunkDuration
        let commit = AppConfig.completedQuestionCommitDelay
        let appControlled = hangover + quantization + commit

        XCTAssertLessThanOrEqual(
            appControlled,
            2.5,
            """
            Before the cap and the fast-commit path this was 3.0 + 0.3 + 1.2 = 4.5s \
            of app-imposed delay, on top of the cloud round trip.
            """
        )
    }

    /// A cloud request must not sit behind a multi-second local readiness check
    /// for a quota the proxy re-validates anyway.
    func testSubscriptionReadinessWaitIsNotAMultiSecondGate() {
        XCTAssertLessThanOrEqual(AppConfig.subscriptionReadinessWaitSeconds, 0.5)
    }
}
