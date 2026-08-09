import XCTest
@testable import MeetingFlow

final class STTHardeningTests: XCTestCase {

    func testSpeakerOverridePersistsThroughCommitRouting() {
        let speaker = STTService.inferredSpeaker(
            source: .microphone,
            speakerOverride: .interviewer
        )

        XCTAssertEqual(speaker, .interviewer)
    }

    func testTurnAssemblyRollbackRemovesDuplicateMicSegment() {
        let turn = TurnAssembly(source: .microphone)
        turn.appendConfirmedText("Tell me about yourself")
        turn.appendConfirmedText("Tell me about yourself")

        turn.removeTrailingSegment("Tell me about yourself")

        XCTAssertEqual(turn.confirmedText, "Tell me about yourself")
    }

    func testTurnAssemblyRollbackRemovesDuplicateSystemSegment() {
        let turn = TurnAssembly(source: .systemAudio)
        turn.appendConfirmedText("Design a scalable API")
        turn.appendConfirmedText("Design a scalable API")

        turn.removeTrailingSegment("Design a scalable API")

        XCTAssertEqual(turn.confirmedText, "Design a scalable API")
    }

    func testCloudInFlightDerivedFromPerSourceCounters() {
        XCTAssertTrue(STTService.isAnyCloudTranscriptionInFlight(.init(micCount: 1, systemCount: 0)))
        XCTAssertTrue(STTService.isAnyCloudTranscriptionInFlight(.init(micCount: 0, systemCount: 1)))
        XCTAssertTrue(STTService.isAnyCloudTranscriptionInFlight(.init(micCount: 1, systemCount: 1)))
        XCTAssertFalse(STTService.isAnyCloudTranscriptionInFlight(.init(micCount: 0, systemCount: 0)))
    }

    func testCommitDelayUsesPostTranscriptionWindowWhenTextConfirmed() {
        let delay = STTService.commitDelay(.init(engine: .whisper, hasConfirmedText: true))
        XCTAssertEqual(delay, AppConfig.postTranscriptionCommitDelay, accuracy: 0.001)
    }

    func testCommitDelayUsesCloudWindowBeforeFinalText() {
        let delay = STTService.commitDelay(.init(engine: .gpt4oMiniTranscribe, hasConfirmedText: false))
        XCTAssertEqual(delay, AppConfig.cloudTurnCommitDelay, accuracy: 0.001)
    }

    func testTurnCommitPolicyAcrossConsecutiveSentenceStates() {
        let cases: [(String, STTService.TurnCommitContext, Bool, Bool)] = [
            ("final pending", .init(
                isSpeechActive: false,
                pendingFinalCount: 1,
                hasConfirmedText: false,
                isDeferred: false
            ), true, false),
            ("next sentence active", .init(
                isSpeechActive: true,
                pendingFinalCount: 0,
                hasConfirmedText: true,
                isDeferred: true
            ), true, false),
            ("all finals complete", .init(
                isSpeechActive: false,
                pendingFinalCount: 0,
                hasConfirmedText: true,
                isDeferred: true
            ), false, true),
            ("empty final", .init(
                isSpeechActive: false,
                pendingFinalCount: 0,
                hasConfirmedText: false,
                isDeferred: true
            ), false, false),
        ]

        for (name, context, expectedDefer, expectedCommit) in cases {
            XCTAssertEqual(STTService.shouldDeferTurnCommit(context), expectedDefer, name)
            XCTAssertEqual(STTService.shouldCommitDeferredTurn(context), expectedCommit, name)
        }
    }

    func testCandidateAttributionWaitsForUnresolvedSystemFinal() {
        XCTAssertTrue(STTService.shouldDeferCandidateAttribution(.init(
            systemAudioEnabled: true,
            hasSpeakerOverride: false,
            micClearlyDominant: false,
            systemSpeechActive: false,
            systemFinalPending: true,
            systemTranscribing: true,
            recentSystemActivity: true,
            elapsed: 0.4
        )))
    }

    func testCandidateAttributionWaitsPastShortWindowWhileSystemFinalIsPending() {
        XCTAssertTrue(STTService.shouldDeferCandidateAttribution(.init(
            systemAudioEnabled: true,
            hasSpeakerOverride: false,
            micClearlyDominant: false,
            systemSpeechActive: true,
            systemFinalPending: true,
            systemTranscribing: true,
            recentSystemActivity: true,
            elapsed: AppConfig.speakerAttributionResolutionWindow
        )))
    }

    func testCandidateAttributionPendingFinalHoldIsBounded() {
        XCTAssertFalse(STTService.shouldDeferCandidateAttribution(.init(
            systemAudioEnabled: true,
            hasSpeakerOverride: false,
            micClearlyDominant: false,
            systemSpeechActive: true,
            systemFinalPending: true,
            systemTranscribing: true,
            recentSystemActivity: true,
            elapsed: AppConfig.speakerAttributionPendingFinalWindow
        )))
    }

    func testBoundedAttributionTimeoutResolvesUnresolvedSystemSpeechAsInterviewer() {
        XCTAssertTrue(STTService.shouldResolveCandidateAsInterviewerAfterDeferral(.init(
            systemAudioEnabled: true,
            hasSpeakerOverride: false,
            micClearlyDominant: false,
            systemSpeechActive: true,
            systemFinalPending: true,
            systemTranscribing: true,
            recentSystemActivity: true,
            elapsed: AppConfig.speakerAttributionPendingFinalWindow
        )))
    }

    func testBoundedAttributionTimeoutKeepsActiveSystemSpeechAsInterviewerEvenWhenMicIsLouder() {
        XCTAssertTrue(STTService.shouldResolveCandidateAsInterviewerAfterDeferral(.init(
            systemAudioEnabled: true,
            hasSpeakerOverride: false,
            micClearlyDominant: true,
            systemSpeechActive: true,
            systemFinalPending: true,
            systemTranscribing: true,
            recentSystemActivity: true,
            elapsed: AppConfig.speakerAttributionPendingFinalWindow
        )))
    }

    func testBoundedRecentOnlyActivityKeepsClearlyDominantMicAsCandidate() {
        XCTAssertFalse(STTService.shouldResolveCandidateAsInterviewerAfterDeferral(.init(
            systemAudioEnabled: true,
            hasSpeakerOverride: false,
            micClearlyDominant: true,
            systemSpeechActive: false,
            systemFinalPending: false,
            systemTranscribing: false,
            recentSystemActivity: true,
            elapsed: AppConfig.speakerAttributionResolutionWindow
        )))
    }

    func testMicTurnThatStartedDuringSystemAudioAlwaysResolvesAsInterviewer() {
        XCTAssertTrue(STTService.shouldResolveCandidateAsInterviewerAfterDeferral(.init(
            systemAudioEnabled: true,
            hasSpeakerOverride: false,
            micClearlyDominant: true,
            systemSpeechActive: false,
            systemFinalPending: false,
            systemTranscribing: false,
            recentSystemActivity: false,
            elapsed: AppConfig.speakerAttributionResolutionWindow,
            startedDuringSystemAudioActivity: true
        )))
    }

    func testClearlyDominantMicDoesNotBypassActiveSystemAttributionHold() {
        XCTAssertTrue(STTService.isMicClearlyDominantForAttribution(.init(
            micLevel: 0.08,
            systemAudioLevel: 0.02
        )))
        XCTAssertTrue(STTService.shouldDeferCandidateAttribution(.init(
            systemAudioEnabled: true,
            hasSpeakerOverride: false,
            micClearlyDominant: true,
            systemSpeechActive: true,
            systemFinalPending: true,
            systemTranscribing: true,
            recentSystemActivity: true,
            elapsed: 0.2
        )))
    }

    func testClearlyDominantMicBypassesRecentOnlyAttributionHold() {
        XCTAssertFalse(STTService.shouldDeferCandidateAttribution(.init(
            systemAudioEnabled: true,
            hasSpeakerOverride: false,
            micClearlyDominant: true,
            systemSpeechActive: false,
            systemFinalPending: false,
            systemTranscribing: false,
            recentSystemActivity: true,
            elapsed: 0.2
        )))
    }

    @MainActor
    func testLateSystemFinalRepairsPreviouslyCommittedMicBleed() {
        let context = ConversationContextManager.shared
        context.clear()
        defer { context.clear() }
        let timestamp = Date()
        context.addTurn(ConversationTurn(
            speaker: .candidate,
            text: "Explain the retry strategy for the background worker",
            timestamp: timestamp,
            confidence: 0.55
        ))
        context.addTurn(ConversationTurn(
            speaker: .interviewer,
            text: "Can you explain the retry strategy for the background worker?",
            timestamp: timestamp.addingTimeInterval(4.5),
            confidence: 0.92
        ))

        XCTAssertEqual(context.history.count, 1)
        XCTAssertEqual(context.history[0].speaker, .interviewer)
    }

    func testTranscriptionDurationGateAcceptsOneLiveChunk() {
        XCTAssertTrue(STTService.shouldAttemptTranscription(.init(seconds: AppConfig.audioChunkDuration)))
        XCTAssertFalse(STTService.shouldAttemptTranscription(.init(seconds: 0.1)))
    }

    func testQuietSystemSpeechHasNoSuppressionDeadZone() {
        XCTAssertLessThanOrEqual(AppConfig.systemAudioVadThreshold, AppConfig.systemAudioEnergyThreshold)

        let vad = VADProcessor(
            energyThreshold: AppConfig.systemAudioVadThreshold,
            silenceHangoverMs: AppConfig.systemAudioVadHangoverMs
        )
        let amplitude: Float = 0.007
        let samples = (0..<Int(AppConfig.audioSampleRate * AppConfig.audioChunkDuration)).map { index in
            amplitude * sin(2 * .pi * 220 * Float(index) / Float(AppConfig.audioSampleRate))
        }

        XCTAssertTrue(vad.process(AudioChunk(samples: samples)).isSpeech)
    }

    func testCloudFinalAcceptsShortAcknowledgementButPartialDoesNot() {
        let shortDuration = AppConfig.audioChunkDuration
        XCTAssertTrue(STTService.shouldRequestCloudTranscription(.init(
            durationSeconds: shortDuration,
            rms: 0.02,
            isFinal: true
        )))
        XCTAssertFalse(STTService.shouldRequestCloudTranscription(.init(
            durationSeconds: shortDuration,
            rms: 0.02,
            isFinal: false
        )))
    }

    func testCloudModeUsesLocalWhisperForLivePartials() {
        XCTAssertEqual(
            STTService.executionEngine(selectedEngine: .gpt4oMiniTranscribe, isFinal: false),
            .whisper
        )
        XCTAssertEqual(
            STTService.executionEngine(selectedEngine: .gpt4oMiniTranscribe, isFinal: true),
            .gpt4oMiniTranscribe
        )
    }

    func testSystemAudioRecoveryUsesBoundedBackoff() {
        XCTAssertEqual(SystemAudioCaptureRetryPolicy.delaySeconds(forAttempt: 1), 0.5)
        XCTAssertEqual(SystemAudioCaptureRetryPolicy.delaySeconds(forAttempt: 2), 1.0)
        XCTAssertEqual(SystemAudioCaptureRetryPolicy.delaySeconds(forAttempt: 3), 2.0)
        XCTAssertNil(SystemAudioCaptureRetryPolicy.delaySeconds(forAttempt: 4))
    }

    func testSystemAudioSampleConverterDownsamples48kTo16k() {
        let samples = (0..<480).map(Float.init)
        let converted = SystemAudioSampleConverter.normalizeTo16kMono(
            samples,
            sourceSampleRate: 48_000
        )

        XCTAssertEqual(converted.count, 160)
        XCTAssertEqual(converted[0], 0, accuracy: 0.001)
        XCTAssertEqual(converted[1], 3, accuracy: 0.001)
        XCTAssertEqual(converted[159], 477, accuracy: 0.001)
    }

    func testSystemAudioSampleConverterKeeps16kInput() {
        let samples: [Float] = [0, 0.25, -0.5, 1.0]
        XCTAssertEqual(
            SystemAudioSampleConverter.normalizeTo16kMono(samples, sourceSampleRate: 16_000),
            samples
        )
    }

    func testSystemAudioDecoderDownmixesInterleavedStereo() {
        let samples: [Float] = [1.0, 0.0, 0.5, -0.5, -1.0, 1.0]

        XCTAssertEqual(
            SystemAudioPCMDecoder.downmixInterleaved(samples, channelCount: 2),
            [0.5, 0.0, 0.0]
        )
    }

    func testSystemAudioDecoderDownmixesPlanarStereo() {
        let channels: [[Float]] = [
            [1.0, 0.5, -1.0],
            [0.0, -0.5, 1.0]
        ]

        XCTAssertEqual(SystemAudioPCMDecoder.downmixPlanar(channels), [0.5, 0.0, 0.0])
    }

    func testSystemAudioDecoderNormalizesInterleavedInt16() {
        let samples: [Int16] = [.max, .max, .min, .min]
        let decoded = SystemAudioPCMDecoder.downmixInterleaved(samples, channelCount: 2)

        XCTAssertEqual(decoded[0], Float(Int16.max) / 32_768.0, accuracy: 0.0001)
        XCTAssertEqual(decoded[1], -1.0, accuracy: 0.0001)
    }

    func testSystemAudioDecoderDownmixesPlanarInt16() {
        let channels: [[Int16]] = [[16_384, -16_384], [0, 16_384]]

        XCTAssertEqual(SystemAudioPCMDecoder.downmixPlanar(channels), [0.25, 0.0])
    }

    func testSelectedWhisperModelPreferenceWins() {
        let defaults = UserDefaults(suiteName: #function)!
        defer { defaults.removePersistentDomain(forName: #function) }

        defaults.set(WhisperModelSize.small.rawValue, forKey: WhisperModelResolver.preferenceKey)

        let resolved = WhisperModelResolver.resolvedModel(userDefaults: defaults)
        XCTAssertEqual(resolved, .small)
    }

    func testSingleSourceDeclarativeSpeechRemainsCandidate() {
        let speaker = STTService.inferredSpeaker(
            source: .microphone,
            speakerOverride: nil
        )

        XCTAssertEqual(speaker, .candidate)
    }

    func testMicBleedThroughRuleRequiresRecentSystemActivity() {
        XCTAssertFalse(
            STTService.shouldRelabelMicAsInterviewer(context: .init(
                systemAudioEnabled: true,
                recentSystemActivity: false,
                textSimilarity: 0.8,
                micRMS: 0.01,
                systemAudioLevel: 0.03,
                confidence: 0.4
            ))
        )
    }

    func testMicBleedThroughRuleTriggersOnOverlapAndLowConfidence() {
        XCTAssertTrue(
            STTService.shouldRelabelMicAsInterviewer(context: .init(
                systemAudioEnabled: true,
                recentSystemActivity: true,
                textSimilarity: 0.2,
                micRMS: 0.003,
                systemAudioLevel: 0.03,
                confidence: 0.30
            ))
        )
    }

    func testMicCommitSuppressionTriggersForLiveSystemOverlap() {
        XCTAssertTrue(
            STTService.shouldSuppressMicDuplicateInterviewer(context: .init(
                match: .init(
                    candidateText: "middle section",
                    speakerTexts: ["Middle section", "and fruit?"]
                ),
                systemAudioEnabled: true,
                speakerActivityConfirmed: true
            ))
        )
    }

    func testMicCommitSuppressionRequiresSystemActivity() {
        XCTAssertFalse(
            STTService.shouldSuppressMicDuplicateInterviewer(context: .init(
                match: .init(
                    candidateText: "middle section",
                    speakerTexts: ["Middle section"]
                ),
                systemAudioEnabled: true,
                speakerActivityConfirmed: false
            ))
        )
    }

    func testCandidateLiveSuppressionActivatesForSpeakerDominantOverlap() {
        XCTAssertTrue(
            STTService.shouldSuppressCandidateLiveTranscript(context: .init(
                match: .init(
                    candidateText: "to each interview question in the description",
                    speakerTexts: ["to each interview question in the description below the video"]
                ),
                systemAudioEnabled: true,
                speakerActivityConfirmed: true
            ))
        )
    }

    func testCandidateLiveSuppressionAllowsDominantInterruption() {
        XCTAssertFalse(
            STTService.shouldSuppressCandidateLiveTranscript(context: .init(
                match: .init(
                    candidateText: "let me jump in for a second",
                    speakerTexts: ["the architecture uses a background worker for retries"]
                ),
                systemAudioEnabled: true,
                speakerActivityConfirmed: true
            ))
        )
    }

    func testConfirmedMicDuplicateRollsBackWhenSpeakerLaterConfirmsIt() {
        let turn = TurnAssembly(source: .microphone)
        turn.appendConfirmedText("to each interview question in the description")

        XCTAssertTrue(
            STTService.shouldRollbackCandidateConfirmedTranscript(context: .init(
                match: .init(
                    candidateText: "to each interview question in the description",
                    speakerTexts: ["to each interview question in the description below the video"]
                ),
                systemAudioEnabled: true,
                speakerActivityConfirmed: true
            ))
        )

        turn.removeTrailingSegment("to each interview question in the description")
        XCTAssertEqual(turn.confirmedText, "")
    }

    func testCandidateBubbleSuppressionOverridesSpeechAndCommitHandoff() {
        XCTAssertFalse(
            CandidateLiveTranscriptPresentation.shouldShowBubble(
                isListening: true,
                suppressionActive: true,
                liveText: "This belongs to the speaker",
                latestCommittedText: "",
                justCommitted: false
            )
        )
    }

    func testCandidateBubbleDoesNotRenderBlankCommitHandoff() {
        XCTAssertFalse(
            CandidateLiveTranscriptPresentation.shouldShowBubble(
                isListening: true,
                suppressionActive: false,
                liveText: "",
                latestCommittedText: "A completed answer",
                justCommitted: true
            )
        )
    }

    func testCandidateBubbleStaysMountedUntilHistoryAcceptsCommit() {
        XCTAssertTrue(
            CandidateLiveTranscriptPresentation.shouldShowBubble(
                isListening: true,
                suppressionActive: false,
                liveText: "A stable candidate answer",
                latestCommittedText: "",
                justCommitted: true
            )
        )
    }

    func testCandidateBubbleHandsOffWithoutDuplicateAfterHistoryCommit() {
        XCTAssertFalse(
            CandidateLiveTranscriptPresentation.shouldShowBubble(
                isListening: true,
                suppressionActive: false,
                liveText: "A stable candidate answer",
                latestCommittedText: "A stable candidate answer",
                justCommitted: true
            )
        )
    }

    func testLiveAndCommittedTranscriptItemsFollowAudioStartTime() {
        let candidateStartedAt = Date(timeIntervalSince1970: 100)
        let speakerCommittedAt = candidateStartedAt.addingTimeInterval(2)
        let speakerTurn = ConversationTurn(
            speaker: .interviewer,
            text: "A later speaker question",
            timestamp: speakerCommittedAt,
            confidence: 0.9
        )

        let ordered = TranscriptTimelineItem.chronological([
            .committed(speakerTurn),
            .liveCandidate(startedAt: candidateStartedAt)
        ])

        XCTAssertEqual(ordered.map { $0.id }, ["live-candidate", "committed-\(speakerTurn.id)"])
    }

    func testSpeakerLiveBubbleHidesRetainedCommitDuplicate() {
        XCTAssertFalse(
            SpeakerLiveTranscriptPresentation.shouldShowBubble(
                isListening: true,
                liveText: "Thank you for giving me the opportunity to be interviewed today.",
                latestCommittedText: "Thank you for giving me the opportunity to be interviewed today.",
                isCloudProcessing: false,
                isSpeechDetected: true,
                hasRecentEnergy: true,
                justCommitted: true
            )
        )
    }

    func testSpeakerLiveBubbleSuppressesProcessingSpinnerImmediatelyAfterCommit() {
        XCTAssertFalse(
            SpeakerLiveTranscriptPresentation.shouldShowBubble(
                isListening: true,
                liveText: "",
                latestCommittedText: "Thank you for giving me the opportunity to be interviewed today.",
                isCloudProcessing: true,
                isSpeechDetected: false,
                hasRecentEnergy: false,
                justCommitted: true
            )
        )
    }

    func testSpeakerLiveBubbleNeverRendersAnEmptyProcessingPlaceholder() {
        XCTAssertFalse(
            SpeakerLiveTranscriptPresentation.shouldShowBubble(
                isListening: true,
                liveText: "",
                latestCommittedText: "",
                isCloudProcessing: true,
                isSpeechDetected: true,
                hasRecentEnergy: true,
                justCommitted: false
            )
        )
    }

    func testMicrophoneOnlyTurnIsExplicitlyUnattributedInPromptHistory() {
        let turn = ConversationTurn(
            speaker: .candidate,
            text: "This may be call audio from the room speaker.",
            confidence: 0.7,
            transcriptSource: .microphoneOnly
        )

        XCTAssertEqual(
            turn.promptRepresentation,
            "Unattributed microphone audio: This may be call audio from the room speaker."
        )
    }

    func testSpeakerLiveBubbleStaysMountedUntilHistoryAcceptsCommit() {
        XCTAssertTrue(
            SpeakerLiveTranscriptPresentation.shouldShowBubble(
                isListening: true,
                liveText: "A stable speaker question",
                latestCommittedText: "",
                isCloudProcessing: false,
                isSpeechDetected: false,
                hasRecentEnergy: false,
                justCommitted: true
            )
        )
    }

    func testMicDominanceRequiresAbsoluteOrRelativeStrength() {
        XCTAssertFalse(
            STTService.isMicDominantForSpeakerPriority(.init(
                micLevel: 0.01,
                systemAudioLevel: 0.02
            ))
        )
        XCTAssertTrue(
            STTService.isMicDominantForSpeakerPriority(.init(
                micLevel: 0.031,
                systemAudioLevel: 0.04
            ))
        )
        XCTAssertTrue(
            STTService.isMicDominantForSpeakerPriority(.init(
                micLevel: 0.03,
                systemAudioLevel: 0.015
            ))
        )
    }

    func testGptMiniTranscribeUsesJsonResponseFormat() {
        XCTAssertEqual(
            OpenAITranscriptionEngine.responseFormat(for: OpenAITranscriptionEngine.transcriptionModel),
            "json"
        )
    }

    func testLegacyWhisperStyleModelsCanStillUseVerboseJson() {
        XCTAssertEqual(
            OpenAITranscriptionEngine.responseFormat(for: "whisper-1"),
            "verbose_json"
        )
    }
}
