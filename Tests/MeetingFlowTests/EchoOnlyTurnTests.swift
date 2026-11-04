import XCTest
@testable import MeetingFlow

/// 2026-10-31, third report: the speaker's echo showed on the user's row, then
/// vanished, and the user's own words sometimes vanished with it. The speaker's
/// lane had not delivered one of the sentences the mic transcribed, so the
/// words alone could not say it was echo; the audio can.
final class EchoOnlyTurnTests: XCTestCase {
    private let heardByTheSpeakersLane = [
        "Hi, what's your name?",
        "I think you should quit now. You need to think before answer.",
    ]
    // "What is your plan for this week" never reached the speaker's lane, and the
    // mic punctuated the line differently.
    private let micLine = "Hi, what's your name? What is your plan for this week, I think you should quit now."

    private final class Committed: @unchecked Sendable {
        private let lock = NSLock()
        private var turns: [ConversationTurn] = []
        func add(_ turn: ConversationTurn) { lock.lock(); turns.append(turn); lock.unlock() }
        var all: [ConversationTurn] { lock.lock(); defer { lock.unlock() }; return turns }
    }

    @MainActor
    private func withEcho(userSpeaks: Bool, _ body: (STTService, Committed, Date) async throws -> Void) async rethrows {
        ProfileManager.shared.debugOverrideActiveProfile(UserProfile())
        defer { ProfileManager.shared.debugOverrideActiveProfile(nil) }
        let service = STTService.shared
        let wasRunning = service.isSystemAudioServiceRunning
        service.cancelTurnCommitTimers()
        service.micTurn.reset()
        service.systemTurn.reset()
        service.attribution.reset()
        service.lastStreamedTurnEndAt.removeAll()
        service.partialTranscript = ""
        service.speakerPartialTranscript = ""
        service.isSystemAudioServiceRunning = true
        service.attribution.isCapturingSpeaker = true
        let committed = Committed()
        let subscription = EventBus.shared.subscribe(
            on: .main,
            filter: { if case .transcriptionFinal = $0 { return true } else { return false } }
        ) { event in
            if case .transcriptionFinal(let turn) = event { committed.add(turn) }
        }
        defer {
            subscription.cancel()
            service.cancelTurnCommitTimers()
            service.micTurn.reset()
            service.attribution.reset()
            service.partialTranscript = ""
            service.speakerPartialTranscript = ""
            service.lastStreamedCommitAt.removeAll()
            service.lastStreamedTurnEndAt.removeAll()
            service.isSystemAudioServiceRunning = wasRunning
        }

        // The speaker talks for 9s, 12s ago; the mic hears only their echo.
        let began = Date().addingTimeInterval(-12)
        var t: TimeInterval = 0
        while t < 9 {
            service.attribution.hearSpeakerChunk(rms: 0.1, at: began.addingTimeInterval(t))
            service.attribution.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: began.addingTimeInterval(t))
            service.attribution.hearMicChunk(rms: 0.02, isSpeech: true, at: began.addingTimeInterval(t + 0.05))
            service.attribution.hearVoiceDecision(on: .microphone, isSpeech: true, at: began.addingTimeInterval(t + 0.05))
            t += AppConfig.audioChunkDuration
        }
        if userSpeaks {
            service.attribution.hearMicChunk(rms: 0.09, isSpeech: true, at: began.addingTimeInterval(10.5))
        }
        for line in heardByTheSpeakersLane {
            _ = service.attribution.recordSpeakerFinal(line, capturedAt: began.addingTimeInterval(8), at: Date())
        }
        service.micTurn.startedAt = began.addingTimeInterval(0.2)
        try await body(service, committed, began)
    }

    // MARK: Live row

    @MainActor
    func testUnmatchedMicWordsAreNotErasedByRelativeEnergyAlone() async throws {
        try await withEcho(userSpeaks: false) { service, _, _ in
            XCTAssertTrue(service.micTurnLooksLikeEchoOnly)
            XCTAssertEqual(service.micPartialWithoutSpeakerEcho(micLine), "What is your plan for this week, I think you should quit now.")
        }
    }

    @MainActor
    func testTheUsersOwnWordsStayOnTheirRowNextToTheEcho() async throws {
        try await withEcho(userSpeaks: true) { service, _, _ in
            XCTAssertFalse(service.micTurnLooksLikeEchoOnly)
            let shown = service.micPartialWithoutSpeakerEcho(micLine + " Okay, I will do that.")
            XCTAssertTrue(shown.contains("Okay, I will do that."), shown)
            XCTAssertFalse(shown.hasPrefix("Hi, what's your name?"), shown)
        }
    }

    // MARK: Final

    @MainActor
    func testRecognizedContinuationStillKeepsTheCandidateAnswerOpen() async throws {
        try await withEcho(userSpeaks: true) { service, committed, _ in
            service.micTurn.appendConfirmedText("The first step is complete.")
            service.micTurn.holdsSpeechClearOfSpeaker = true
            service.micTurn.holdsPossibleEcho = false
            service.scheduleTurnCommit(source: .microphone, delayOverride: 0.05)
            service.handleVADSpeechStart(pipeline: service.micPipeline, turn: service.micTurn, source: .microphone)
            service.micPipeline.isSpeechDetected = true
            service.micPipeline.lastPartialText = "and next I will"
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertTrue(committed.all.isEmpty)
            XCTAssertEqual(service.micTurn.confirmedText, "The first step is complete.")
        }
    }

    @MainActor
    func testWordlessNewSegmentCannotCancelAnAlreadyFinalizedReply() async throws {
        try await withEcho(userSpeaks: true) { service, committed, _ in
            let finalized = expectation(description: "Candidate final survives detector-only speech")
            let subscription = EventBus.shared.subscribe(on: .main) { event in
                if case .transcriptionFinal(let turn) = event,
                   turn.speaker == .candidate, turn.text == "Yes, that makes sense." {
                    finalized.fulfill()
                }
            }
            defer { subscription.cancel() }
            service.micTurn.appendConfirmedText("Yes, that makes sense.")
            service.micTurn.holdsSpeechClearOfSpeaker = true
            service.micTurn.holdsPossibleEcho = false
            service.micPipeline.isSpeechDetected = false
            service.scheduleTurnCommit(source: .microphone, delayOverride: 0.05)
            service.handleVADSpeechStart(pipeline: service.micPipeline, turn: service.micTurn, source: .microphone)
            service.micPipeline.isSpeechDetected = true
            await fulfillment(of: [finalized], timeout: 5)
            XCTAssertEqual(committed.all.filter { $0.speaker == .candidate }.map(\.text),
                           ["Yes, that makes sense."])
        }
    }

    @MainActor
    func testFinalFromAudioClearOfSpeakerDoesNotWaitForLaterVADOverlap() async throws {
        try await withEcho(userSpeaks: true) { service, committed, _ in
            let now = Date()
            for index in 1...3 {
                let at = now.addingTimeInterval(Double(index) * 0.3)
                service.attribution.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: at)
                service.attribution.hearVoiceDecision(on: .microphone, isSpeech: true, at: at)
            }
            service.micPipeline.isSpeechDetected = false
            service.micTurn.appendConfirmedText("Yes, that makes sense.")
            service.micTurn.holdsSpeechClearOfSpeaker = true
            service.micTurn.holdsPossibleEcho = false
            service.commitPendingTurn(source: .microphone)
            try await Task.sleep(for: .milliseconds(150))
            XCTAssertEqual(committed.all.filter { $0.speaker == .candidate }.map(\.text),
                           ["Yes, that makes sense."])
        }
    }


    @MainActor
    func testUnmatchedMicFinalIsKeptUntilSpeakerWordsActuallyProveItWasEcho() async throws {
        try await withEcho(userSpeaks: false) { service, committed, _ in
            service.handleStreamingEvent(.turnStarted, source: .microphone, now: Date())
            service.handleStreamingEvent(.turnEnded(text: self.micLine, confidence: 0.9), source: .microphone, now: Date())
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(committed.all.map(\.text), ["What is your plan for this week, I think you should quit now."])
            XCTAssertTrue(service.micTurn.confirmedText.isEmpty)
            XCTAssertEqual(service.partialTranscript, "")
        }
    }

    @MainActor
    func testALiveFinalWithTheUsersVoiceInItIsKept() async throws {
        try await withEcho(userSpeaks: true) { service, committed, _ in
            service.handleStreamingEvent(.turnStarted, source: .microphone, now: Date())
            service.handleStreamingEvent(
                .turnEnded(text: self.micLine + " Okay, I will do that.", confidence: 0.9),
                source: .microphone, now: Date()
            )
            try await Task.sleep(for: .milliseconds(200))
            let kept = service.micTurn.confirmedText + committed.all.map(\.text).joined()
            XCTAssertTrue(kept.contains("Okay, I will do that."), kept)
        }
    }

    @MainActor
    func testEchoAroundIndependentReplyKeepsWholeReplyBeforePause() async throws {
        let scenario = "A delivery has a strict deadline. The truck cannot use the bridge. What is your route?"
        let reply = "I will call dispatch and choose a safe alternative. I will notify the customer about the revised arrival time."
        try await withEcho(userSpeaks: true) { service, committed, _ in
            _ = service.attribution.recordSpeakerFinal(scenario, capturedAt: Date(), at: Date())
            service.handleStreamingEvent(.turnStarted, source: .microphone, now: Date())
            service.handleStreamingEvent(.turnEnded(text: "A delivery has a strict deadline. " + reply + " What is your route?", confidence: 0.98), source: .microphone, now: Date())
            try await Task.sleep(for: .seconds(AppConfig.postTranscriptionCommitDelay + 0.5))
            let candidates = committed.all.filter { $0.speaker == .candidate }.map(\.text)
            XCTAssertEqual(candidates, [reply], "independent words must commit without waiting for capture to pause")
        }
    }

    // MARK: Reclaim

    @MainActor
    func testALineOfOnlyTheSpeakersWordsGoesEvenWhenTheUserSpokeThen() async throws {
        // 2026-11-02 laptop-speaker test: the user said their name during the
        // question, and "You need to think before answer." stayed as "You".
        // A word-for-word copy holds none of the user's words to protect.
        try await withEcho(userSpeaks: true) { service, _, began in
            XCTAssertEqual(
                STTService.echoReclaim("Hi, what's your name?", speakerTexts: self.heardByTheSpeakersLane, userSpokeInIt: true),
                .remove
            )
            XCTAssertEqual(
                STTService.echoReclaim("Hi, what's your name? My name is Rayan.", speakerTexts: self.heardByTheSpeakersLane, userSpokeInIt: true),
                .trim("My name is Rayan.")
            )
            XCTAssertEqual(
                STTService.echoReclaim("Hi, what's your name?", speakerTexts: self.heardByTheSpeakersLane, userSpokeInIt: false),
                .remove
            )
            _ = began
        }
    }

    /// Cutting the echo off the front of a line moves its start to when the
    /// echo ended. The user's voice, said over that echo, is then earlier than
    /// the line's start, and the whole line was suppressed as echo with it.
    @MainActor
    func testMovingALinesStartPastTheEchoDoesNotForgetTheUserSpokeInIt() async throws {
        try await withEcho(userSpeaks: false) { service, _, began in
            service.attribution.hearMicChunk(rms: 0.09, isSpeech: true, at: began.addingTimeInterval(3))
            service.handleStreamingEvent(.turnStarted, source: .microphone, now: Date())
            service.micTurn.startedAt = began.addingTimeInterval(0.2)
            service.markMicTurnEvidenceStart()
            XCTAssertTrue(service.micTurnHasOwnVoice)
            service.micTurn.startedAt = began.addingTimeInterval(9)
            XCTAssertTrue(service.micTurnHasOwnVoice, "the start moved, the evidence did not")
        }
    }

    /// The user talked over the speaker from 3s in. Their line began there, not
    /// when the echo did and not when the speaker stopped.
    @MainActor
    func testALineTheUserTalkedOverTheSpeakerInIsFiledWhereTheirVoiceBegan() async throws {
        try await withEcho(userSpeaks: false) { service, committed, began in
            service.attribution.hearSpeakerChunk(rms: 0.1, at: began.addingTimeInterval(3.2))
            service.attribution.hearMicChunk(rms: 0.09, isSpeech: true, at: began.addingTimeInterval(3.25))
            service.markMicTurnEvidenceStart()
            service.micTurn.holdsPossibleEcho = true
            service.micTurn.appendConfirmedText("Okay, thank you very much.")
            service.commitPendingTurn(source: .microphone, allowAttributionDeferral: false)
            try await Task.sleep(for: .milliseconds(150))
            let turn = try XCTUnwrap(committed.all.last)
            XCTAssertEqual(turn.timestamp.timeIntervalSince(began), 3.25, accuracy: 1.0)
        }
    }

    /// The mic's lane reports the echo of the speaker's last sentence after the
    /// speaker has stopped: the turn looks like it began in silence, but its
    /// words were spoken over the speaker's sound.
    @MainActor
    func testALateReportedTurnWhoseWordsWereSpokenOverTheSpeakerIsStillEcho() async throws {
        try await withEcho(userSpeaks: false) { service, _, began in
            service.micTurn.startedAt = began.addingTimeInterval(10)
            XCTAssertFalse(service.micTurnLooksLikeEchoOnly, "by its start alone it began after the speaker")
            service.micTurn.providerAudioSpan = began.addingTimeInterval(6)...began.addingTimeInterval(8.5)
            XCTAssertTrue(service.micTurnLooksLikeEchoOnly)
        }
    }

    @MainActor
    func testALateReportedTurnTheUserSpokeInIsNotEcho() async throws {
        try await withEcho(userSpeaks: false) { service, _, began in
            service.attribution.hearSpeakerChunk(rms: 0.1, at: began.addingTimeInterval(7))
            service.attribution.hearMicChunk(rms: 0.09, isSpeech: true, at: began.addingTimeInterval(7.05))
            service.micTurn.startedAt = began.addingTimeInterval(10)
            service.micTurn.providerAudioSpan = began.addingTimeInterval(6)...began.addingTimeInterval(8.5)
            XCTAssertFalse(service.micTurnLooksLikeEchoOnly)
        }
    }

    /// Speech on the mic long before the turn (a voice detector held open) is
    /// not this turn's voice: the provider says where its words lay.
    @MainActor
    func testOnlyVoiceInsideTheTurnsOwnWordsDecidesWhereItBegan() async throws {
        try await withEcho(userSpeaks: false) { service, committed, began in
            service.attribution.hearMicChunk(rms: 0.09, isSpeech: true, at: began.addingTimeInterval(-5))
            service.attribution.hearSpeakerChunk(rms: 0.1, at: began.addingTimeInterval(3.2))
            service.attribution.hearMicChunk(rms: 0.09, isSpeech: true, at: began.addingTimeInterval(3.25))
            service.micTurn.startedAt = began.addingTimeInterval(-6)
            service.markMicTurnEvidenceStart()
            service.micTurn.providerAudioSpan = began.addingTimeInterval(2)...began.addingTimeInterval(8)
            service.micTurn.holdsPossibleEcho = true
            service.micTurn.appendConfirmedText("Okay, thank you very much.")
            service.commitPendingTurn(source: .microphone, allowAttributionDeferral: false)
            try await Task.sleep(for: .milliseconds(150))
            let turn = try XCTUnwrap(committed.all.last)
            XCTAssertEqual(turn.timestamp.timeIntervalSince(began), 3.25, accuracy: 1.0)
        }
    }

    /// One mic turn holds the user's reply and, appended after it, the echo of
    /// the speaker's last sentence. Relabelling on that last segment alone filed
    /// the user's whole reply under "Speaker".
    @MainActor
    func testAnEchoSegmentAppendedToTheUsersReplyDoesNotRelabelTheWholeTurn() async throws {
        try await withEcho(userSpeaks: true) { service, _, _ in
            _ = service.attribution.recordSpeakerFinal("You need to think before you answer.", capturedAt: Date(), at: Date())
            service.micTurn.confirmedText = "Okay, thank you very much. I will do that. Do you need to think before you answer?"
            service.updateMicSpeakerOverride(
                text: "Do you need to think before you answer?",
                confidence: 0.94, turn: service.micTurn, couldBeBleed: true
            )
            XCTAssertNil(service.micTurn.speakerOverride)
        }
    }

    func testAnEchoSentenceGarbledByAWordIsStillCutFromTheUsersReply() {
        let line = "Okay, thank you very much. I will do that. Do you need to."
        XCTAssertEqual(
            STTService.textWithoutSpeakerBleed(line, speakerTexts: ["You need to think before you answer."]),
            "Okay, thank you very much. I will do that."
        )
        // Said in order, but nearly all of it is the user's own.
        XCTAssertNil(STTService.textWithoutSpeakerBleed(
            "Okay, thank you very much. I will think about that.",
            speakerTexts: ["You need to think before you answer."]
        ))
    }
}
