import XCTest
import SwiftUI
@testable import MeetingFlow

/// A quiet local voice is independent of the remote playback volume. No second
/// local utterance is sent in these cases: remote completion must be sufficient.
final class DoubleTalkReliabilityTests: XCTestCase {
    private let question = "Tell me about your experience and the systems you developed."
    private let reply = "Are you still there?"

    private final class Finals: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [ConversationTurn] = []
        func append(_ turn: ConversationTurn) { lock.lock(); values.append(turn); lock.unlock() }
        var candidateTexts: [String] {
            lock.lock(); defer { lock.unlock() }
            return values.filter { $0.speaker == .candidate }.map(\.text)
        }
    }

    @MainActor
    private func withQuietOverlap(_ body: (STTService, Finals) async -> Void) async {
        let s = STTService.shared
        let running = s.isSystemAudioServiceRunning
        s.cancelTurnCommitTimers()
        s.micPipeline.reset(); s.systemPipeline.reset()
        s.micTurn.reset(); s.systemTurn.reset(); s.attribution.reset()
        s.streamClocks.removeAll(); s.streamedFinalLedgers.removeAll()
        s.lastStreamedTurnAudioEnd.removeAll()
        s.isSystemAudioServiceRunning = true
        s.attribution.isCapturingSpeaker = true
        s.partialTranscript = ""; s.speakerPartialTranscript = question
        s.isCandidateAttributionPending = false
        let began = Date().addingTimeInterval(-5)
        for index in 0..<10 {
            let t = began.addingTimeInterval(Double(index) * 0.3)
            s.attribution.hearSpeakerChunk(rms: 0.1, at: t)
            s.attribution.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: t)
            s.attribution.hearMicChunk(rms: 0.015, isSpeech: true, at: t)
            s.attribution.hearVoiceDecision(on: .microphone, isSpeech: true, at: t)
        }
        s.micTurn.startedAt = began
        s.markMicTurnEvidenceStart()
        s.systemPipeline.isSpeechDetected = true
        s.systemTurn.startedAt = began
        let finals = Finals()
        let subscription = EventBus.shared.subscribe(on: .main, filter: {
            if case .transcriptionFinal = $0 { return true }; return false
        }) { event in
            if case .transcriptionFinal(let turn) = event { finals.append(turn) }
        }
        defer {
            subscription.cancel()
            s.cancelTurnCommitTimers(); s.staleDraftTask?.cancel()
            s.micPipeline.reset(); s.systemPipeline.reset()
            s.micTurn.reset(); s.systemTurn.reset(); s.attribution.reset()
            s.partialTranscript = ""; s.speakerPartialTranscript = ""
            s.isSystemAudioServiceRunning = running
            s.isCandidateAttributionPending = false
            s.draftWatchdogs.removeAll(); s.forcedStreamEnds.removeAll()
        }
        await body(s, finals)
    }

    func testStreamingKeepsQuietDoubleTalkAndItsSilenceEvenWhenEnergyGateCallsItBleed() {
        XCTAssertEqual(ChunkRoute.of(droppedAsBleed: true, streams: true, isSpeech: true), .streamToSocket)
        XCTAssertEqual(ChunkRoute.of(droppedAsBleed: true, streams: true, isSpeech: false), .streamToSocket)
    }

    @MainActor
    func testDistinctQuietMicWordsAreVisibleWhileTheRemoteSpeakerIsStillSpeaking() async {
        await withQuietOverlap { s, _ in
            XCTAssertFalse(s.micTurnHasOwnVoice, "The energy-only heuristic cannot identify this quiet voice")
            s.handleStreamingEvent(.draft(reply), source: .microphone)
            XCTAssertEqual(s.partialTranscript, reply)
        }
    }

    @MainActor
    func testMatchingRemoteWordsStillRetractAnEarlierCandidateDraft() async {
        await withQuietOverlap { s, _ in
            s.handleStreamingEvent(.draft(reply), source: .microphone)
            XCTAssertEqual(s.partialTranscript, reply)
            s.isCandidateAttributionPending = true
            s.handleStreamingEvent(.draft(reply), source: .systemAudio)
            XCTAssertEqual(s.partialTranscript, "", "Continuity must not preserve confirmed speaker echo")
        }
    }

    @MainActor
    func testPanelDoesNotHideAcceptedCandidateWordsJustBecauseAttributionIsPending() async {
        await withQuietOverlap { s, _ in
            s.partialTranscript = reply
            s.isCandidateLiveTranscriptSuppressed = false
            s.isCandidateAttributionPending = true
            s.micPipeline.heldLivePartial = ""
            let panel = TranscriptPanelView(sttService: s, contextManager: .shared,
                searchQuery: .constant(""), isSearching: .constant(false))
            XCTAssertFalse(panel.candidateSuppressed)
        }
    }

    @MainActor
    func testVisibleCandidateWordsSurviveAReferenceGapDuringFinalization() async {
        await withQuietOverlap { s, _ in
            s.handleStreamingEvent(.draft(reply), source: .microphone)
            XCTAssertEqual(s.partialTranscript, reply)
            // The remote draft has handed off; its next words have not arrived.
            // Attribution may wait without retracting already accepted words.
            s.speakerPartialTranscript = ""
            s.isCandidateAttributionPending = true
            s.setPartialTranscript(reply, for: .microphone)
            XCTAssertEqual(s.partialTranscript, reply)
            XCTAssertFalse(s.isCandidateLiveTranscriptSuppressed)
        }
    }

    @MainActor
    func testQuietReplyCommitsAfterRemoteSpeechWithoutAnySecondMicUtterance() async {
        await expectQuietReply(from: reply)
    }

    @MainActor
    func testKnownSpeakerEchoStillDoesNotAppearAsTheCandidate() async {
        await withQuietOverlap { s, finals in
            s.handleStreamingEvent(.draft(question), source: .microphone)
            s.handleStreamingEvent(.turnEnded(text: question, confidence: 0.95), source: .microphone)
            try? await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(s.partialTranscript, "")
            XCTAssertTrue(finals.candidateTexts.isEmpty)
        }
    }
    @MainActor
    func testLocalVadCannotReopenAFinalReplyHeldOnlyForSpeakerAttribution() async {
        await withQuietOverlap { s, finals in
            s.speakerPartialTranscript = ""
            s.handleStreamingEvent(.turnEnded(text: reply, confidence: 0.95), source: .microphone)
            // The recognizer ended the reply, then local echo/noise kept VAD active.
            s.micPipeline.isSpeechDetected = true
            s.handleStreamingEvent(.turnEnded(text: question, confidence: 0.95), source: .systemAudio)
            s.isSpeakerSpeechActive = false
            try? await Task.sleep(for: .milliseconds(800))
            XCTAssertEqual(finals.candidateTexts, [reply])
        }
    }

    @MainActor
    func testQuietReplySurvivesWhenTheMicAlsoContainsKnownSpeakerEcho() async {
        await expectQuietReply(from: question + " " + reply)
    }

    @MainActor
    private func expectQuietReply(from micText: String) async {
        await withQuietOverlap { s, finals in
            s.handleStreamingEvent(.draft(micText), source: .microphone)
            s.handleStreamingEvent(.turnEnded(text: micText, confidence: 0.95), source: .microphone)
            s.handleStreamingEvent(.turnEnded(text: question, confidence: 0.95), source: .systemAudio)
            s.isSpeakerSpeechActive = false
            try? await Task.sleep(for: .milliseconds(800))
            XCTAssertEqual(finals.candidateTexts, [reply])
        }
    }

    @MainActor
    func testNextProviderTurnDoesNotAbsorbTheReplyWhoseFinalAlreadyArrived() async {
        await withQuietOverlap { s, finals in
            s.speakerPartialTranscript = ""
            s.handleStreamingEvent(.turnEnded(text: reply, confidence: 0.95), source: .microphone)
            s.handleStreamingEvent(.turnStarted, source: .microphone)
            try? await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(finals.candidateTexts, [reply])
            XCTAssertTrue(s.micTurn.confirmedText.isEmpty)
        }
    }

    @MainActor
    func testRemoteReferenceArrivalRevealsTheQuietDraftWithoutANewMicEvent() async {
        await withQuietOverlap { s, _ in
            s.speakerPartialTranscript = ""
            s.handleStreamingEvent(.draft(reply), source: .microphone)
            XCTAssertEqual(s.partialTranscript, "")
            s.handleStreamingEvent(.draft(question), source: .systemAudio)
            XCTAssertEqual(s.partialTranscript, reply)
        }
    }

}
