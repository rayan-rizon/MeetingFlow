import XCTest
@testable import MeetingFlow

/// The speaker's lane often has no text yet when the mic lane has already
/// transcribed the loudspeaker's echo: an idle lane resumes (~2s), or the
/// provider is simply a sentence behind. The user's row must not show it.
final class EchoLiveRowBeforeSpeakerTextTests: XCTestCase {
    @MainActor
    private func withSpeakerPlaying(_ body: (STTService) -> Void) {
        let s = STTService.shared
        let running = s.isSystemAudioServiceRunning
        s.cancelTurnCommitTimers()
        s.micPipeline.reset(); s.systemPipeline.reset()
        s.micTurn.reset(); s.systemTurn.reset(); s.attribution.reset()
        s.isSystemAudioServiceRunning = true
        s.attribution.isCapturingSpeaker = true
        s.partialTranscript = ""; s.speakerPartialTranscript = ""
        s.isCandidateAttributionPending = false
        let began = Date().addingTimeInterval(-1.2)
        for index in 0..<4 {
            let t = began.addingTimeInterval(Double(index) * 0.3)
            s.attribution.hearSpeakerChunk(rms: 0.1, at: t)
            s.attribution.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: t)
            s.attribution.hearMicChunk(rms: 0.02, isSpeech: true, at: t)
            s.attribution.hearVoiceDecision(on: .microphone, isSpeech: true, at: t)
        }
        s.micTurn.startedAt = began
        s.markMicTurnEvidenceStart()
        defer {
            s.cancelTurnCommitTimers()
            s.micPipeline.reset(); s.systemPipeline.reset()
            s.micTurn.reset(); s.systemTurn.reset(); s.attribution.reset()
            s.partialTranscript = ""; s.speakerPartialTranscript = ""
            s.isSystemAudioServiceRunning = running
            s.isCandidateAttributionPending = false
        }
        body(s)
    }

    @MainActor
    func testMicWordsStayOffTheUsersRowWhileTheSpeakerLaneHasNoTextYet() {
        withSpeakerPlaying { s in
            XCTAssertTrue(s.speakerPartialTranscript.isEmpty)
            s.handleStreamingEvent(.draft("Hi. What's your name?"), source: .microphone)
            XCTAssertEqual(s.partialTranscript, "", "echo of a speaker whose own text has not arrived yet")
        }
    }

    /// The sentence before is on file, so "no reference" is not the case: it
    /// is a reference to a different sentence, which made the echo look like
    /// independent words and put it on the user's row.
    @MainActor
    func testAnEarlierSentenceIsNoReferenceForTheOneInProgress() {
        withSpeakerPlaying { s in
            _ = s.attribution.recordSpeakerFinal("Tell me about your experience.", capturedAt: Date().addingTimeInterval(-2), at: Date().addingTimeInterval(-2))
            XCTAssertFalse(s.liveSystemTranscriptCandidates().isEmpty)
            s.handleStreamingEvent(.draft("Hi. What's your name?"), source: .microphone)
            XCTAssertEqual(s.partialTranscript, "")
        }
    }

    @MainActor
    func testHeldEchoStaysHiddenOnceTheSpeakersWordsArrive() {
        withSpeakerPlaying { s in
            _ = s.attribution.recordSpeakerFinal("Tell me about your experience.", capturedAt: Date().addingTimeInterval(-2), at: Date().addingTimeInterval(-2))
            s.handleStreamingEvent(.draft("Hi. What's your name?"), source: .microphone)
            s.setPartialTranscript("Hi. What's your name?", for: .systemAudio)
            XCTAssertEqual(s.partialTranscript, "", "same words on both lanes are the speaker's")
        }
    }

    /// "Hi, wh" is the echo of "Hi. What" caught mid-word: the half word
    /// proved nothing, and it sat on the user's row as "independent words".
    @MainActor
    func testAWordStillBeingSpokenDoesNotMakeEchoLookIndependent() {
        withSpeakerPlaying { s in
            s.speakerPartialTranscript = "Hi. What"
            s.handleStreamingEvent(.draft("Hi, wh"), source: .microphone)
            XCTAssertEqual(s.partialTranscript, "")
        }
    }

    func testSettledWordsDropOnlyAnUnfinishedLastWord() {
        XCTAssertEqual(STTService.settledWords(of: "Hi, wh"), "Hi,")
        XCTAssertEqual(STTService.settledWords(of: "Hi, what's your name?"), "Hi, what's your name?")
        XCTAssertEqual(STTService.settledWords(of: "Okay, thank "), "Okay, thank")
        XCTAssertEqual(STTService.settledWords(of: "Okay"), "")
    }

    @MainActor
    func testQuietOwnWordsAppearOnceTheSpeakersLaneHasDifferentText() {
        withSpeakerPlaying { s in
            s.handleStreamingEvent(.draft("Are you still there?"), source: .microphone)
            XCTAssertEqual(s.partialTranscript, "")
            s.setPartialTranscript("Tell me about your experience.", for: .systemAudio)
            XCTAssertEqual(s.partialTranscript, "Are you still there?")
        }
    }

    /// The user talks over the speaker; the speaker's sentence is cut off by
    /// their voice and the lane writes both as one line.
    func testTheEchoCutOffByTheUsersVoiceIsNotKeptInTheirLine() {
        let speaker = ["I think you should quit now."]
        XCTAssertEqual(
            STTService.textWithoutSpeakerBleed("I think you should— Okay, thank you very much.", speakerTexts: speaker),
            "Okay, thank you very much."
        )
        XCTAssertNil(
            STTService.textWithoutSpeakerBleed("Okay— thank you very much.", speakerTexts: speaker),
            "words the speaker never said are the user's"
        )
    }
}
