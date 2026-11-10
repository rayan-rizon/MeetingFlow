import XCTest
@testable import MeetingFlow

/// 2026-11-10, Smart Saver (local Whisper microphone, Soniox speaker): Google
/// Translate said "Hey, what's up? What are you doing?" through the speakers.
/// The speaker's bubble was right, and the user's row also showed "up? What are
/// you doing?" under LISTENING, long after the speaker had finished.
///
/// The mic's voice detector opened late on the quiet echo, so it caught the
/// speaker's sound for less than the two chunks `micSpeakerOverlapChunks`
/// asks for, and the local transcriber delivered its draft seconds later,
/// when the speaker was no longer "recently active". Neither audio gate fired,
/// yet the draft was a verbatim stretch of what the speaker had just said.
final class EchoTailLiveRowTests: XCTestCase {
    private let spoken = "Hey, what's up? What are you doing?"
    private let echoTail = "up? What are you doing?"

    /// The speaker talks for 3s, `endedAgo` seconds ago. The mic's voice
    /// detector opens `micLag` seconds after the speaker's last sound and the
    /// echo only reaches it for `overlapChunks` of the speaker's chunks.
    @MainActor
    private func withSpeakerHavingSpoken(
        endedAgo: TimeInterval = 4,
        micOpensAfterSpeakerEnds micLag: TimeInterval = 0.2,
        overlapChunks: Int = 1,
        speakerFinal: String? = nil,
        speakerLiveLine: String = "",
        earlierPlayOfTheSamePhrase: Bool = false,
        ownVoiceReadsTrue: Bool = false,
        _ body: (STTService, Date) async throws -> Void
    ) async rethrows {
        ProfileManager.shared.debugOverrideActiveProfile(UserProfile())
        defer { ProfileManager.shared.debugOverrideActiveProfile(nil) }
        let service = STTService.shared
        let wasRunning = service.isSystemAudioServiceRunning
        service.cancelTurnCommitTimers()
        service.micTurn.reset()
        service.systemTurn.reset()
        service.attribution.reset()
        service.partialTranscript = ""
        service.speakerPartialTranscript = ""
        service.micPipeline.heldLivePartial = ""
        service.isSystemAudioServiceRunning = true
        service.attribution.isCapturingSpeaker = true
        defer {
            service.cancelTurnCommitTimers()
            service.micTurn.reset()
            service.attribution.reset()
            service.partialTranscript = ""
            service.speakerPartialTranscript = ""
            service.micPipeline.heldLivePartial = ""
            service.isSystemAudioServiceRunning = wasRunning
        }

        let chunk = AppConfig.audioChunkDuration
        let speakerEnd = Date().addingTimeInterval(-endedAgo)
        let speakerBegan = speakerEnd.addingTimeInterval(-3)
        var t = speakerBegan
        while t <= speakerEnd {
            service.attribution.hearSpeakerChunk(rms: 0.1, at: t)
            service.attribution.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: t)
            t = t.addingTimeInterval(chunk)
        }
        // The mic hears the echo's tail only: `overlapChunks` chunks while the
        // speaker still sounds, then whatever follows the speaker's last word.
        let micFirst = speakerEnd.addingTimeInterval(micLag - Double(max(0, overlapChunks - 1)) * chunk)
        for i in 0..<max(overlapChunks, 1) {
            let at = micFirst.addingTimeInterval(Double(i) * chunk)
            service.attribution.hearMicChunk(rms: 0.02, isSpeech: true, at: at)
            service.attribution.hearVoiceDecision(on: .microphone, isSpeech: true, at: at)
        }
        if earlierPlayOfTheSamePhrase {
            _ = service.attribution.recordSpeakerFinal(
                spoken, capturedAt: speakerBegan.addingTimeInterval(-30), at: speakerBegan.addingTimeInterval(-27)
            )
        }
        // Default: the speaker's lane delivered the whole sentence.
        if let final = speakerFinal ?? (speakerLiveLine.isEmpty ? spoken : nil) {
            _ = service.attribution.recordSpeakerFinal(final, capturedAt: speakerBegan, at: speakerEnd)
        }
        service.speakerPartialTranscript = speakerLiveLine
        if ownVoiceReadsTrue {
            // The level reading false-fires on laptop speakers: it said "own
            // voice" through the whole echo in the user's logs.
            for i in 0..<3 { service.attribution.hearMicChunk(rms: 0.09, isSpeech: true, at: Date().addingTimeInterval(-0.9 + Double(i) * 0.3)) }
        }
        service.micTurn.startedAt = micFirst
        // What the voice detector saw when it opened, not what is true now.
        service.micTurn.startedDuringSystemAudioActivity =
            micFirst.timeIntervalSince(speakerEnd) <= AttributionArbiter.attributionWindow
        try await body(service, speakerEnd)
    }

    // MARK: The reported leak

    @MainActor
    func testTheTailOfTheSpeakersSentenceDoesNotShowOnTheUsersRowSecondsLater() async throws {
        try await withSpeakerHavingSpoken { service, _ in
            service.setPartialTranscript(echoTail, for: .microphone)
            XCTAssertEqual(service.partialTranscript, "", "the speaker's own words must not appear as the user's")
        }
    }

    @MainActor
    func testTheTailStaysHiddenWhenTheLocalTranscriberIsFarBehind() async throws {
        try await withSpeakerHavingSpoken(endedAgo: 9) { service, _ in
            service.setPartialTranscript(echoTail, for: .microphone)
            XCTAssertEqual(service.partialTranscript, "")
        }
    }

    // MARK: The row stays gone

    /// The log of the real run: the mic's draft held "up? What are you doing?"
    /// for three hypotheses (so the row showed it), then the speaker's text
    /// arrived and the draft was taken back as echo. The row kept the words,
    /// "LISTENING" under them, for as long as the mic stayed busy, and the
    /// mic stays busy: Whisper kept discarding non-speech segments every 0.3s.
    @MainActor
    func testAnEchoLineTakenBackLeavesTheRowWhileTheMicStaysBusy() async throws {
        try await withSpeakerHavingSpoken(overlapChunks: 3) { service, _ in
            let wasListening = service.isListening
            service.isListening = true
            service.isMicTranscribing = true
            defer { service.isListening = wasListening; service.isMicTranscribing = false }
            let presence = LiveTranscriptPresence()

            service.partialTranscript = echoTail
            for _ in 0..<3 { LiveTranscriptFeed.sync(presence, stt: service) }
            XCTAssertTrue(presence.candidate.isVisible, "precondition: the echo was on the row")

            service.setPartialTranscript(echoTail, for: .microphone)
            XCTAssertEqual(service.partialTranscript, "")
            LiveTranscriptFeed.sync(presence, stt: service)
            try await Task.sleep(for: .milliseconds(900))
            XCTAssertFalse(presence.candidate.isVisible, "the retracted echo stayed pinned on the user's row")
        }
    }

    @MainActor
    func testTheUsersWordsAfterAnEchoLineWasTakenBackReturnToTheRow() async throws {
        try await withSpeakerHavingSpoken(overlapChunks: 3) { service, _ in
            let wasListening = service.isListening
            service.isListening = true
            service.isMicTranscribing = true
            defer { service.isListening = wasListening; service.isMicTranscribing = false }
            let presence = LiveTranscriptPresence()

            service.setPartialTranscript(echoTail, for: .microphone)
            LiveTranscriptFeed.sync(presence, stt: service)
            XCTAssertTrue(LiveTranscriptFeed.candidateSuppressed(service) || service.partialTranscript.isEmpty)

            let reply = "I am preparing for an interview."
            service.attribution.hearMicChunk(rms: 0.2, isSpeech: true, at: Date())
            service.setPartialTranscript(echoTail + " " + reply, for: .microphone)
            XCTAssertEqual(service.partialTranscript, reply)
            XCTAssertFalse(LiveTranscriptFeed.candidateSuppressed(service))
            for _ in 0..<6 { LiveTranscriptFeed.sync(presence, stt: service) }
            XCTAssertTrue(presence.candidate.isVisible)
            XCTAssertTrue(presence.candidate.text.hasPrefix("I am preparing"), presence.candidate.text)
        }
    }

    /// The user's 16:20 log: right after the echo was retracted, the detector
    /// opened a new segment on the room's noise (a 0.9s "Transcribing" that
    /// found nothing). A new segment is not the user's words, and it brought
    /// the retracted row back for the length of the bridge.
    @MainActor
    func testANoiseSegmentOpeningAfterTheRetractionDoesNotBringTheRowBack() async throws {
        try await withSpeakerHavingSpoken(overlapChunks: 3) { service, _ in
            let wasListening = service.isListening
            service.isListening = true
            service.isMicTranscribing = true
            defer { service.isListening = wasListening; service.isMicTranscribing = false }
            let presence = LiveTranscriptPresence()

            service.partialTranscript = echoTail
            for _ in 0..<3 { LiveTranscriptFeed.sync(presence, stt: service) }
            XCTAssertTrue(presence.candidate.isVisible, "precondition: the echo was on the row")

            service.setPartialTranscript(echoTail, for: .microphone)
            LiveTranscriptFeed.sync(presence, stt: service)
            service.micPipeline.beginSegment()
            service.isSpeechDetected = true
            LiveTranscriptFeed.sync(presence, stt: service)
            try await Task.sleep(for: .milliseconds(900))
            service.isSpeechDetected = false
            XCTAssertFalse(presence.candidate.isVisible, "noise reopened the retracted echo's row")
        }
    }

    // MARK: The drop path (user's log, 2026-11-10 16:07)

    /// The mic line showed "What are you doing?" (the speaker's lane had said
    /// only "Hey, what's up" yet), the speaker's bubble committed, and the mic's
    /// final, the whole echo, was dropped. The row got no "hidden" for 90s.
    @MainActor
    func testARowShowingEchoStaysNoLongerOnceItsFinalIsDroppedAsEcho() async throws {
        try await withSpeakerHavingSpoken(overlapChunks: 3) { service, _ in
            let wasListening = service.isListening
            service.isListening = true
            service.isMicTranscribing = true
            defer { service.isListening = wasListening; service.isMicTranscribing = false }
            let presence = LiveTranscriptPresence()

            service.partialTranscript = echoTail
            for _ in 0..<3 { LiveTranscriptFeed.sync(presence, stt: service) }
            XCTAssertTrue(presence.candidate.isVisible, "precondition: the echo was on the row")

            let final = STTService.TranscriptionApplication(
                text: spoken,
                envelope: TranscriptionEnvelope(text: spoken, confidence: 0.9, detectedLanguage: "en", engine: .whisper, isFinal: true),
                isFinal: true, source: .microphone, turn: service.micTurn
            )
            XCTAssertNil(service.applyFinalTranscription(final), "precondition: the final is dropped as echo")
            XCTAssertEqual(service.partialTranscript, "")
            LiveTranscriptFeed.sync(presence, stt: service)
            try await Task.sleep(for: .milliseconds(900))
            XCTAssertFalse(presence.candidate.isVisible, "the row stayed up after its final was dropped")
        }
    }

    // MARK: Safety net

    /// Whatever path empties a live line, a row held only by a mic that is
    /// merely busy must not outlive the words it was showing.
    @MainActor
    func testARowNobodyIsFillingExpiresEvenWhileTheEngineStaysBusy() async throws {
        let presence = LiveTranscriptPresence()
        presence.activityBridge = 0.3
        for _ in 0..<3 {
            presence.update(.candidate, hasActivity: true, text: echoTail, turnStartedAt: Date())
        }
        XCTAssertTrue(presence.candidate.isVisible)
        presence.update(.candidate, hasActivity: true, text: "", turnStartedAt: Date())
        XCTAssertTrue(presence.candidate.isVisible, "a short gap between chunks is still bridged")
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertFalse(presence.candidate.isVisible)
    }

    @MainActor
    func testNewWordsRestartTheBridge() async throws {
        let presence = LiveTranscriptPresence()
        presence.activityBridge = 0.4
        presence.update(.candidate, hasActivity: true, text: "I am preparing for an interview", turnStartedAt: Date())
        presence.update(.candidate, hasActivity: true, text: "", turnStartedAt: Date())
        try await Task.sleep(for: .milliseconds(250))
        presence.update(.candidate, hasActivity: true, text: "I am preparing for an interview and", turnStartedAt: Date())
        presence.update(.candidate, hasActivity: true, text: "", turnStartedAt: Date())
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(presence.candidate.isVisible, "words arrived 250ms ago; the bridge restarted")
    }

    // MARK: The speaker's lane is behind the mic (user's 16:24 Google Translate run)

    /// Soniox had "Hey, what's up?" while the local mic already had the whole
    /// echo: "What are you doing?" had no reference yet and showed as the user's
    /// for 1.6s until the speaker's bubble committed.
    @MainActor
    func testTheEchoBeyondWhatTheSpeakersLaneHasHeardIsHeldWhileTheyStillPlay() async throws {
        try await withSpeakerHavingSpoken(endedAgo: 0.1, overlapChunks: 3, speakerLiveLine: "Hey, what's up?") { service, _ in
            service.setPartialTranscript("Hey, what's up? What are you doing?", for: .microphone)
            XCTAssertEqual(service.partialTranscript, "", "echo the speaker's lane has not reached yet showed as the user's")
        }
    }

    @MainActor
    func testTheHeldEchoStaysGoneOnceTheSpeakersLaneCatchesUp() async throws {
        try await withSpeakerHavingSpoken(endedAgo: 0.1, overlapChunks: 3, speakerLiveLine: "Hey, what's up?") { service, _ in
            service.setPartialTranscript("Hey, what's up? What are you doing?", for: .microphone)
            service.setPartialTranscript("Hey, what's up? What are you doing?", for: .systemAudio)
            XCTAssertEqual(service.partialTranscript, "")
            service.speakerPartialTranscript = "Hey, what's up? What are you doing?"
            service.setPartialTranscript("Hey, what's up? What are you doing?", for: .microphone)
            XCTAssertEqual(service.partialTranscript, "")
        }
    }

    /// 2026-11-10, four of four real Google Translate plays: Soniox delivers
    /// "Hey, what's up?" and 0.6s later "What are you doing?". In between its lane
    /// is idle (no live words, nothing transcribing) while the speaker is still
    /// playing, and the mic's copy of the second half showed as the user's.
    @MainActor
    func testTheSecondHalfOfTheEchoIsHeldWhileTheSpeakersLaneIsBetweenHalves() async throws {
        try await withSpeakerHavingSpoken(
            endedAgo: 0.1, overlapChunks: 3, speakerFinal: "Hey, what's up?",
            earlierPlayOfTheSamePhrase: true, ownVoiceReadsTrue: true
        ) { service, _ in
            XCTAssertTrue(service.speakerPartialTranscript.isEmpty)
            XCTAssertFalse(service.isSystemCloudTranscribing || service.isSystemTranscribing)
            service.setPartialTranscript("Hey, what's up? What are you?", for: .microphone)
            XCTAssertEqual(service.partialTranscript, "", "the second half of the echo showed between the speaker's halves")
        }
    }

    @MainActor
    func testTheUsersWordsAfterTheEchoAppearOnceTheSpeakerHasStoppedPlaying() async throws {
        try await withSpeakerHavingSpoken(endedAgo: 4, overlapChunks: 3, speakerFinal: "Hey, what's up?") { service, _ in
            service.setPartialTranscript("Hey, what's up? I am doing fine.", for: .microphone)
            XCTAssertEqual(service.partialTranscript, "I am doing fine.")
        }
    }

    // MARK: What must keep working

    @MainActor
    func testTheUsersOwnWordsStayWhenTheyOpenTheirMicRightAfterTheSpeaker() async throws {
        try await withSpeakerHavingSpoken { service, _ in
            service.setPartialTranscript("I am preparing for an interview.", for: .microphone)
            XCTAssertEqual(service.partialTranscript, "I am preparing for an interview.")
        }
    }

    @MainActor
    func testWordsThatReuseTheQuestionsWordsButAnswerItStayOnTheUsersRow() async throws {
        try await withSpeakerHavingSpoken { service, _ in
            service.setPartialTranscript("Not much, what are you doing?", for: .microphone)
            XCTAssertEqual(service.partialTranscript, "Not much, what are you doing?")
        }
    }

    @MainActor
    func testARepeatOfTheQuestionTheUserVoicesWellAfterTheSpeakerIsKept() async throws {
        // They ask it back once the speaker is long quiet: their own voice,
        // on a mic turn that began nowhere near the speaker's sound.
        try await withSpeakerHavingSpoken(endedAgo: 4, micOpensAfterSpeakerEnds: 3.5, overlapChunks: 0) { service, _ in
            service.attribution.hearMicChunk(rms: 0.09, isSpeech: true, at: Date())
            service.setPartialTranscript("What are you doing?", for: .microphone)
            XCTAssertEqual(service.partialTranscript, "What are you doing?")
        }
    }
}
