import Speech
import XCTest
import WhisperKit
@testable import MeetingFlow

final class STTHardeningTests: XCTestCase {
    func testMicrophoneBleedMatchesMultipleProviderSegmentsWithoutDroppingNewSpeech() {
        let parts = ["Can you explain the difference between a process and a thread?", "Please give one simple example."]
        XCTAssertTrue(STTService.matchesCombinedSystemSegments("Can you explain the difference between a process and a thread? Please give one simple example.", segments: parts))
        XCTAssertFalse(STTService.matchesCombinedSystemSegments("No, a process and a thread are not the same.", segments: parts))
        XCTAssertFalse(STTService.matchesCombinedSystemSegments("Yes, please", segments: ["Yes", "please"]))
    }
    func testCommittedFinalClearsEquivalentLiveDraftWithoutErasingNewSpeech() {
        XCTAssertTrue(STTService.shouldClearLiveTextAfterCommit(
            liveText: "Can you hear me clearly",
            committedText: "Can you hear me clearly?",
            isSpeechDetected: false
        ))
        XCTAssertFalse(STTService.shouldClearLiveTextAfterCommit(
            liveText: "Can you hear me clearly and tomorrow",
            committedText: "Can you hear me clearly?",
            isSpeechDetected: false
        ))
        XCTAssertFalse(STTService.shouldClearLiveTextAfterCommit(
            liveText: "Can you hear me clearly",
            committedText: "Can you hear me clearly?",
            isSpeechDetected: true
        ))
    }

    @MainActor
    func testSmartSaverRoutesCandidateLocallyAndInterviewerToSoniox() {
        let defaults = UserDefaults.standard
        let previousMode = defaults.object(forKey: "transcriptionRoutingMode")
        let previousEngine = defaults.object(forKey: "transcriptionEngine")
        defer {
            if let previousMode { defaults.set(previousMode, forKey: "transcriptionRoutingMode") }
            else { defaults.removeObject(forKey: "transcriptionRoutingMode") }
            if let previousEngine { defaults.set(previousEngine, forKey: "transcriptionEngine") }
            else { defaults.removeObject(forKey: "transcriptionEngine") }
        }

        defaults.set(TranscriptionRoutingMode.smartSaver.rawValue, forKey: "transcriptionRoutingMode")
        defaults.set(TranscriptionEngine.deepgramFlux.rawValue, forKey: "transcriptionEngine")

        XCTAssertEqual(STTService.shared.currentTranscriptionEngine(for: .microphone), .whisper)
        XCTAssertEqual(STTService.shared.currentTranscriptionEngine(for: .systemAudio), .soniox)
    }

    func testSelectedWhisperNeverEscalatesMeetingAudioToCloudRescue() {
        XCTAssertFalse(
            STTService.selectedWhisperPermitsCloudRescue,
            "The Local Whisper picker promises on-device, no-credit transcription."
        )
    }

    /// Pairs heard live: the speaker lane (Soniox) and the microphone's copy of
    /// the same question (local Whisper). Space-splitting scored the CJK pairs 0.
    func testMicBleedOfTheSameQuestionMatchesAcrossScriptsAndRecognizers() {
        let pairs = [
            ("誇りに思っているプロジェクトについて教えてください", "ほこりに思っているプロジェクトについて教えてください。"),
            ("你能谈谈一个让你感到自豪的项目吗？", "你能談談一個讓你感到自豪的項目嗎?"),
            ("Pouvez-vous me parler d'un projet dont vous êtes fier ?", "Pouvez-vous me parler d'un projet dont vous êtes fiers?"),
            ("Voitko kertoa projektista, josta olet ylpeä?", "Voitko kertoa projektista, joista olet ylpeä?"),
        ]
        for (speaker, mic) in pairs {
            XCTAssertGreaterThanOrEqual(STTService.textSimilarity(.init(lhs: speaker, rhs: mic)), 0.5, mic)
        }
        // Different questions in the same unspaced script stay apart.
        XCTAssertLessThan(STTService.textSimilarity(.init(lhs: "你能谈谈一个让你感到自豪的项目吗", rhs: "我们明天下午三点开会讨论预算")), 0.2)
        XCTAssertEqual(ComparisonTokens.tokens("你好吗"), ["你好", "好吗"])
        XCTAssertEqual(ComparisonTokens.tokens("Hello, WORLD!"), ["hello", "world"])
    }

    func testWhisperStockPhrasesAreDroppedInEveryMeetingLanguage() {
        for phrase in ["Thank you.", "Let's see.", "Gracias.", "ご視聴ありがとうございました。", "Спасибо!", "ধন্যবাদ।", "Thank you very much!"] {
            XCTAssertTrue(STTService.isWhisperStockPhrase(phrase), phrase)
        }
        for real in ["Thank you for the question, I'd explain it this way.", "Okay.", "Yes, exactly.", "Gracias por la pregunta."] {
            XCTAssertFalse(STTService.isWhisperStockPhrase(real), real)
        }
    }

    func testDedupWindowIsMeasuredBetweenCaptureTimes() {
        let system = Date(timeIntervalSince1970: 1_000)
        // The large Whisper model returned the mic's copy 10s later; the audio itself ended 0.4s apart.
        XCTAssertLessThan(AttributionArbiter.gap(system, system.addingTimeInterval(0.4)), 8)
        XCTAssertEqual(AttributionArbiter.gap(system.addingTimeInterval(3), system), 3)
    }

    /// Cloud Quality with Soniox is what a new install starts on and what the
    /// settings recommend; Smart Saver stays one tap away.
    func testCloudQualityWithSonioxIsTheDefaultAndRecommended() {
        XCTAssertEqual(TranscriptionRoutingMode.defaultMode, .cloudQuality)
        XCTAssertEqual(TranscriptionEngine.defaultEngine, .soniox)
        XCTAssertEqual(TranscriptionRoutingMode.allCases.filter(\.isRecommended), [.cloudQuality])
        XCTAssertTrue(TranscriptionEngine.soniox.isRecommended)
        XCTAssertEqual(TranscriptionEngine.allCases.filter(\.isRecommended), [.soniox])
        XCTAssertEqual(TranscriptionRoutingMode.liveEngine(routing: TranscriptionRoutingMode.defaultMode,
                                                          selected: TranscriptionEngine.defaultEngine), .soniox)
    }

    func testSmartSaverIsPricedAsOneSonioxLane() {
        XCTAssertEqual(
            TranscriptionRoutingMode.smartSaver.fixedCreditsPerMinute ?? 0,
            TranscriptionEngine.soniox.creditsPerLaneMinute,
            accuracy: 0.001,
            "Only the other side streams; the microphone is transcribed on this Mac"
        )
        XCTAssertEqual(TranscriptionRoutingMode.localPrivacy.fixedCreditsPerMinute, 0)
        XCTAssertNil(TranscriptionRoutingMode.cloudQuality.fixedCreditsPerMinute)
        XCTAssertFalse(TranscriptionEngine.soniox.description.contains("Flux"))
    }

    func testFinalInferenceSuppressesNewPartialWorkUntilItCompletes() {
        XCTAssertTrue(WhisperEngine.shouldSkipPartialWhileFinalPending(1))
        XCTAssertTrue(WhisperEngine.shouldSkipPartialWhileFinalPending(2))
        XCTAssertFalse(WhisperEngine.shouldSkipPartialWhileFinalPending(0))
    }

    func testWhisperDropsNearZeroConfidenceSegmentsInventedFromRoomNoise() {
        let spoken = TranscriptionSegment(text: " Can you walk me through your last project?", avgLogprob: -0.31, compressionRatio: 1.3)
        let invented = TranscriptionSegment(text: " The road to the city is now closed.", avgLogprob: -1.42, compressionRatio: 1.4)
        let looping = TranscriptionSegment(text: " the road is closed the road is closed the road is closed", avgLogprob: -0.4, compressionRatio: 3.1)
        let blank = TranscriptionSegment(text: "  ", avgLogprob: -0.2, compressionRatio: 1.0)

        XCTAssertEqual(WhisperEngine.speechSegments([spoken, invented, looping, blank]).map(\.text), [spoken.text])
        XCTAssertTrue(WhisperEngine.speechSegments([invented]).isEmpty, "A quiet microphone must not produce a candidate turn")

        let rejected = TranscriptionEnvelope(
            result: TranscriptionResult(text: "", confidence: 0, rejectedAsNonSpeech: true),
            engine: .whisper
        )
        XCTAssertTrue(rejected.wasRejectedAsNonSpeech, "The live caption must not resurrect a final judged non-speech")
        XCTAssertFalse(TranscriptionEnvelope(
            result: TranscriptionResult(text: "", confidence: 0),
            engine: .whisper
        ).wasRejectedAsNonSpeech, "An ordinary empty final still recovers the live caption")
        XCTAssertEqual(
            WhisperEngine.speechSegments([TranscriptionSegment(text: " How would you scale this service?", avgLogprob: -1.0, compressionRatio: 0.9)]).count,
            1,
            "Whisper's own floor is inclusive at -1.0"
        )
    }

    func testWhisperForcesTheLanguageOnlyWhereItIsNeeded() {
        XCTAssertTrue(WhisperEngine.forcesLanguageAndTask(language: "es", task: .transcribe))
        XCTAssertTrue(WhisperEngine.forcesLanguageAndTask(language: nil, task: .translate))
        XCTAssertFalse(WhisperEngine.forcesLanguageAndTask(language: "en", task: .transcribe))
        XCTAssertFalse(WhisperEngine.forcesLanguageAndTask(language: nil, task: .transcribe))
    }

    func testWhisperKeepsBengaliAndHindiSpeechThatCompressesWell() {
        // Measured on large-v3, 2026-10-26: clean Bengali scored 3.2–4.5 at a
        // log-prob near -0.2, and every one was discarded as non-speech.
        let bengali = TranscriptionSegment(text: " আপনি কি আপনার কাজের অভিজ্ঞতা সম্পর্কে একটু বিস্তারিত বলতে পারবেন", avgLogprob: -0.2, compressionRatio: 4.4)
        let hindi = TranscriptionSegment(text: " मैं पिछले पाँच सालों से एक सॉफ्टवेयर कंपनी में काम कर रहा हूँ", avgLogprob: -0.13, compressionRatio: 2.6)
        XCTAssertEqual(WhisperEngine.speechSegments([bengali], language: "bn").count, 1)
        XCTAssertEqual(WhisperEngine.speechSegments([hindi], language: "hi").count, 1)

        // The same ratio in a Latin-script meeting is still a repetition loop.
        XCTAssertTrue(WhisperEngine.speechSegments([bengali], language: "en").isEmpty)
        XCTAssertTrue(WhisperEngine.speechSegments([bengali]).isEmpty)

        // A real loop (measured 19 and 41.7 in Bengali) and low confidence still go.
        let loop = TranscriptionSegment(text: " আআআআআআআআআআআআআআআআ", avgLogprob: -0.32, compressionRatio: 19.0)
        let invented = TranscriptionSegment(text: " আপনি কি আপনার কাজের অভিজ্ঞতা সম্পর্কে একটু বিস্তারিত বলতে পারবেন", avgLogprob: -1.4, compressionRatio: 4.4)
        XCTAssertTrue(WhisperEngine.speechSegments([loop, invented], language: "bn").isEmpty)
    }

    func testRealSpeechAheadOfARepetitionLoopIsKeptAndTheLoopIsDropped() {
        let spoken = "আমি গত পাঁচ বছর ধরে একটি কোম্পানিতে কাজ করছি"
        let loop = String(repeating: " ধন্যবাদ আপনাকে", count: 5)
        let tail = TranscriptionSegment(text: " " + spoken + loop, avgLogprob: -0.39, compressionRatio: 11.1)
        XCTAssertEqual(WhisperEngine.speechSegments([tail], language: "bn").map { $0.text.trimmingCharacters(in: .whitespaces) }, [spoken])

        // A loop from the first word is invented text, however confident.
        let fromTheStart = TranscriptionSegment(text: " ধন্যবাদ আপনাকে ধন্যবাদ আপনাকে ধন্যবাদ আপনাকে ধন্যবাদ আপনাকে", avgLogprob: -0.3, compressionRatio: 11)
        XCTAssertTrue(WhisperEngine.speechSegments([fromTheStart], language: "bn").isEmpty)
        // And one word that is itself a long loop.
        let oneWord = TranscriptionSegment(text: " " + String(repeating: "আ", count: 120), avgLogprob: -0.3, compressionRatio: 39.8)
        XCTAssertTrue(WhisperEngine.speechSegments([oneWord], language: "bn").isEmpty)
        // The rescued speech still has to be confident.
        let unsure = TranscriptionSegment(text: " " + spoken + loop, avgLogprob: -1.3, compressionRatio: 11.1)
        XCTAssertTrue(WhisperEngine.speechSegments([unsure], language: "bn").isEmpty)
    }

    func testBengaliPartialsStreamEvenWhenShortAndLessConfident() {
        let partial = TranscriptionSegment(text: " আমি গত পাঁচ বছর", avgLogprob: -0.62, compressionRatio: 3.6)
        XCTAssertEqual(WhisperEngine.speechSegments([partial], language: "bn", isFinal: false).count, 1)
        // A final still needs the extra certainty, and a partial still needs the ordinary floor.
        XCTAssertTrue(WhisperEngine.speechSegments([partial], language: "bn", isFinal: true).isEmpty)
        let junk = TranscriptionSegment(text: " আমি গত পাঁচ বছর", avgLogprob: -1.2, compressionRatio: 3.6)
        XCTAssertTrue(WhisperEngine.speechSegments([junk], language: "bn", isFinal: false).isEmpty)
    }

    func testWhisperTextLosesBrokenBytesAndInWordLoops() {
        XCTAssertEqual(WhisperEngine.cleanedText("এমন য়দি হত\u{FFFD}", language: "bn"), "এমন য়দি হত")
        XCTAssertEqual(WhisperEngine.cleanedText("ভা\u{FFFD}িটাই পের", language: "bn"), "ভািটাই পের")
        XCTAssertEqual(WhisperEngine.cleanedText("জায়গায়ায়ায়ায় আর", language: "bn"), "জায়গায় আর")
        // Latin text is never touched beyond broken bytes and spacing.
        XCTAssertEqual(WhisperEngine.cleanedText("hahaha  so funny", language: "en"), "hahaha so funny")
    }

    func testWhisperKeepsTheMeetingLanguageUnlessItClearlyHearsEnglish() {
        XCTAssertEqual(WhisperEngine.spokenLanguage(configured: "es", detected: "en", probability: 0.9), "en")
        XCTAssertEqual(WhisperEngine.spokenLanguage(configured: "es", detected: "en", probability: 0.4), "es")
        // A recent English verdict is sticky: a weak Spanish guess does not flip it back,
        // a confident one does, and a weak English guess does not flip Spanish to English.
        XCTAssertEqual(WhisperEngine.spokenLanguage(configured: "es", detected: "es", probability: 0.6, previous: "en"), "en")
        XCTAssertEqual(WhisperEngine.spokenLanguage(configured: "es", detected: "es", probability: 0.9, previous: "en"), "es")
        XCTAssertEqual(WhisperEngine.spokenLanguage(configured: "es", detected: "en", probability: 0.3, previous: "en"), "en")
        XCTAssertEqual(WhisperEngine.spokenLanguage(configured: "es", detected: "fr", probability: 0.9, previous: "en"), "en")
        XCTAssertEqual(WhisperEngine.spokenLanguage(configured: "es", detected: "en", probability: 0.3, previous: "es"), "es")
        XCTAssertEqual(WhisperEngine.spokenLanguage(configured: "es", detected: "es", probability: 0.95), "es")
        // Close languages are never second-guessed, and an English meeting stays put.
        XCTAssertEqual(WhisperEngine.spokenLanguage(configured: "bn", detected: "hi", probability: 0.99), "bn")
        XCTAssertEqual(WhisperEngine.spokenLanguage(configured: "en", detected: "es", probability: 0.99), "en")
        XCTAssertEqual(WhisperEngine.spokenLanguage(configured: "es", detected: "en", probability: nil), "es")
    }

    func testCandidatesOwnWordsSurviveSpeakerBleedOnTheSameLine() {
        let speaker = ["Got it, General, and then Software Update. If you're still not seeing it, pull down to refresh; you'll see it."]
        let line = "Go to general and then software update. If you're still not seeing it, pull down to refresh. You'll see it. What are you doing right now?"
        XCTAssertEqual(STTService.textWithoutSpeakerBleed(line, speakerTexts: speaker), "What are you doing right now?")
        // Nothing to remove, or nothing left: the whole-line checks decide.
        XCTAssertNil(STTService.textWithoutSpeakerBleed("What are you doing right now? Tell me more.", speakerTexts: speaker))
        XCTAssertNil(STTService.textWithoutSpeakerBleed("If you're still not seeing it, pull down to refresh. You'll see it.", speakerTexts: speaker))
        XCTAssertNil(STTService.textWithoutSpeakerBleed(line, speakerTexts: []))
        // The echo comes first, so what is left was said after it.
        XCTAssertTrue(STTService.speakerBleedOpensLine("\(speaker[0]) Okay, I will do that.", speakerTexts: speaker))
        XCTAssertFalse(STTService.speakerBleedOpensLine("Okay, I will do that. \(speaker[0])", speakerTexts: speaker))
    }

    func testWhisperDropsShortPhrasesInventedFromTheQuietTail() {
        let phantoms = [
            TranscriptionSegment(text: " ¡No, no, no, no!", avgLogprob: -0.91, compressionRatio: 1.0),
            TranscriptionSegment(text: " ¡Párate!", avgLogprob: -0.55, compressionRatio: 1.0),
        ]
        XCTAssertTrue(WhisperEngine.speechSegments(phantoms).isEmpty)

        // Short real speech decodes far above the short-segment floor.
        let shortQuestion = TranscriptionSegment(text: " Why is that?", avgLogprob: -0.2, compressionRatio: 0.9)
        let yes = TranscriptionSegment(text: " Yes.", avgLogprob: -0.5, compressionRatio: 0.9)
        XCTAssertEqual(WhisperEngine.speechSegments([shortQuestion, yes]).count, 2)
    }

    func testEmptyFinalPromotesLatestLiveTranscript() {
        XCTAssertEqual(
            STTService.resolvedFinalTranscriptText(
                finalText: "  ",
                fallbackText: "  What are your strengths?  "
            ),
            "What are your strengths?"
        )
        XCTAssertEqual(
            STTService.resolvedFinalTranscriptText(
                finalText: "The final answer",
                fallbackText: "stale partial"
            ),
            "The final answer"
        )
        XCTAssertEqual(
            STTService.resolvedFinalTranscriptText(finalText: "", fallbackText: nil),
            ""
        )
    }

    func testAppleFinalTextWinsOverPartialHypothesis() {
        XCTAssertEqual(
            AppleSpeechEngine.resolvedFinalText(
                finalText: "What experience do you have?",
                latestPartialText: "What experience do you"
            ),
            "What experience do you have?"
        )
    }

    func testAppleEmptyFinalFallsBackToLatestPartialHypothesis() {
        XCTAssertEqual(
            AppleSpeechEngine.resolvedFinalText(
                finalText: "  ",
                latestPartialText: "  Tell me about your last role  "
            ),
            "Tell me about your last role"
        )
    }

    func testAppleEmptyFinalAndPartialStayEmpty() {
        XCTAssertEqual(
            AppleSpeechEngine.resolvedFinalText(finalText: "", latestPartialText: " \n "),
            ""
        )
    }

    func testAppleSpeechUsesIndependentMicrophoneAndSystemAudioActors() {
        let microphone = STTService.appleSpeechEngine(for: .microphone)
        let systemAudio = STTService.appleSpeechEngine(for: .systemAudio)

        XCTAssertTrue(microphone === AppleSpeechEngine.microphone)
        XCTAssertTrue(systemAudio === AppleSpeechEngine.systemAudio)
        XCTAssertFalse(microphone === systemAudio)
    }

    /// The continuous draft session (`beginStreamingSegment`/`appendStreamingAudio`/
    /// `endStreamingSegment`) is driven from VAD speech-start/chunk/speech-end,
    /// which never checks whether the engine is actually loaded or authorized
    /// first. Every entry point has to be a safe no-op without one — a crash or
    /// hang here would take the whole live caption down, not just the draft.
    func testStreamingSessionLifecycleIsSafeWithoutAnAuthorizedRecognizer() async {
        // No loadModel() call has been made in this offline test run — isLoaded
        // is false, mirroring a fresh engine that has never obtained Speech
        // Recognition authorization. `AppleSpeechEngine.init` is private, so
        // this exercises the same shared instance STTService drives.
        let engine = AppleSpeechEngine.microphone
        let wasLoaded = await engine.isLoaded
        try? XCTSkipIf(wasLoaded, "Speech Recognition already authorized in this environment")

        await engine.beginStreamingSegment()
        engine.appendStreamingAudio([Float](repeating: 0.01, count: 1_600))
        await engine.endStreamingSegment()

        // Ending twice, or appending after ending, must also stay inert.
        await engine.endStreamingSegment()
        engine.appendStreamingAudio([Float](repeating: 0.01, count: 1_600))
    }

    /// Appending an empty chunk (e.g. a dropped/zero-length audio buffer) must
    /// not be handed to the recognizer as a zero-length PCM buffer.
    func testAppendingEmptyAudioToAStreamingSessionIsANoOp() async {
        AppleSpeechEngine.systemAudio.appendStreamingAudio([])
    }

    func testSpeakerOverridePersistsThroughCommitRouting() {
        let speaker = STTService.inferredSpeaker(
            source: .microphone,
            speakerOverride: .interviewer
        )

        XCTAssertEqual(speaker, .interviewer)
    }

    @MainActor
    func testTurnFinalizationRollbackRemovesDuplicateMicSegment() {
        let turn = TurnFinalization(source: .microphone)
        turn.appendConfirmedText("Tell me about yourself")
        turn.appendConfirmedText("Tell me about yourself")

        turn.removeTrailingSegment("Tell me about yourself")

        XCTAssertEqual(turn.confirmedText, "Tell me about yourself")
    }

    @MainActor
    func testTurnFinalizationRollbackRemovesDuplicateSystemSegment() {
        let turn = TurnFinalization(source: .systemAudio)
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
        let delay = STTService.commitDelay(.init(engine: .nova3, hasConfirmedText: false))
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

    func testCandidateWhoSpeaksOverTheSpeakerKeepsTheirOwnWordsOnlyWithEvidence() {
        func resolves(dominant: Bool, distinct: Bool) -> Bool {
            STTService.shouldResolveCandidateAsInterviewerAfterDeferral(.init(
                systemAudioEnabled: true,
                hasSpeakerOverride: false,
                micClearlyDominant: dominant,
                systemSpeechActive: false,
                systemFinalPending: false,
                systemTranscribing: false,
                recentSystemActivity: true,
                elapsed: AppConfig.speakerAttributionResolutionWindow,
                startedDuringSystemAudioActivity: true,
                textDistinctFromSpeaker: distinct
            ))
        }
        XCTAssertFalse(resolves(dominant: true, distinct: true), "a clearly louder local voice saying something new is the candidate")
        XCTAssertTrue(resolves(dominant: true, distinct: false), "loudspeaker bleed repeats the speaker's words")
        XCTAssertFalse(resolves(dominant: false, distinct: true), "the speaker being louder does not make the candidate's own words theirs")
        XCTAssertTrue(resolves(dominant: false, distinct: false), "a quiet mic repeating the speaker is bleed")
    }

    /// The reported bug: the candidate says "Okay, thank you." while the speaker
    /// is still mid-sentence. Every energy signal points at the speaker, but the
    /// words are not theirs, so the turn stays the candidate's.
    func testCandidateReplyOverUnresolvedSpeakerSpeechStaysCandidate() {
        XCTAssertFalse(STTService.shouldResolveCandidateAsInterviewerAfterDeferral(.init(
            systemAudioEnabled: true,
            hasSpeakerOverride: false,
            micClearlyDominant: false,
            systemSpeechActive: true,
            systemFinalPending: true,
            systemTranscribing: true,
            recentSystemActivity: true,
            elapsed: AppConfig.speakerAttributionPendingFinalWindow,
            startedDuringSystemAudioActivity: true,
            textDistinctFromSpeaker: true
        )))
        XCTAssertFalse(
            STTService.shouldRelabelMicAsInterviewer(context: .init(
                systemAudioEnabled: true,
                recentSystemActivity: true,
                textSimilarity: STTService.textSimilarity(.init(
                    lhs: "Okay, thank you.",
                    rhs: "my strengths include my ability to learn things very quickly, the fact that."
                )),
                micRMS: 0.02,
                systemAudioLevel: 0.08,
                confidence: 0.40
            ))
        )
    }

    func testSpeakerOnlyTranscriptDropsTheMicrophoneOnlyWhenThereIsASpeakerLane() {
        XCTAssertTrue(STTService.shouldTranscribeMicrophone(userEnabled: true, systemAudioRunning: true))
        XCTAssertFalse(STTService.shouldTranscribeMicrophone(userEnabled: false, systemAudioRunning: true))
        XCTAssertTrue(
            STTService.shouldTranscribeMicrophone(userEnabled: false, systemAudioRunning: false),
            "without system audio the mic is the only lane, so turning it off would silence the meeting"
        )
    }

    func testCandidateTextIsDistinctFromSpeakerSentenceItInterrupted() {
        XCTAssertFalse(STTService.candidateTextMatchesSpeakerText(.init(
            candidateText: "Okay, thank you.",
            speakerTexts: ["In your interview, here's a great answer: my strengths include my ability to learn things very quickly, the fact that."]
        )))
        XCTAssertNil(STTService.textWithoutSpeakerBleed(
            "Okay, thank you.",
            speakerTexts: ["In your interview, here's a great answer: my strengths include my ability to learn things very quickly, the fact that."]
        ))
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
        // Shaped like syllables (100ms on, 100ms soft): a steady tone is hum.
        let amplitude: Float = 0.007
        let samples = (0..<Int(AppConfig.audioSampleRate * AppConfig.audioChunkDuration)).map { index in
            amplitude * (index % 3_200 < 1_600 ? 1 : 0.1) * sin(2 * .pi * 220 * Float(index) / Float(AppConfig.audioSampleRate))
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

    /// Nova finals are never drafted away — only the in-progress caption is.
    func testNovaDraftsLivePartialsOnDeviceButAlwaysCommitsNovaFinals() {
        XCTAssertEqual(
            STTService.executionEngine(
                selectedEngine: .nova3,
                isFinal: false,
                isLocalDraftLaneAvailable: true
            ),
            .appleDictation
        )
        XCTAssertEqual(
            STTService.executionEngine(
                selectedEngine: .nova3,
                isFinal: true,
                isLocalDraftLaneAvailable: true
            ),
            .nova3
        )
    }

    /// With no on-device recognizer for the meeting language, live captions fall
    /// back to Nova's own bounded cloud cadence rather than disappearing.
    func testNovaKeepsCloudPartialsWhenNoLocalDraftLaneExists() {
        XCTAssertEqual(
            STTService.executionEngine(
                selectedEngine: .nova3,
                isFinal: false,
                isLocalDraftLaneAvailable: false
            ),
            .nova3
        )
    }

    /// The draft lane must follow the meeting's language. Pinned to en-US it
    /// answered non-English speech with confident English nonsense, and the
    /// language policy had no reason to reject a real language code.
    func testDraftLaneResolvesARecognizerLocaleForTheMeetingLanguage() throws {
        try XCTSkipIf(
            SFSpeechRecognizer.supportedLocales().isEmpty,
            "No Speech locales available in this environment"
        )

        let english = try XCTUnwrap(AppleSpeechEngine.bestLocale(for: "en"))
        XCTAssertEqual(english.identifier.prefix(2), "en")

        // Locale tags normalize the same way transcript language codes do.
        XCTAssertEqual(
            AppleSpeechEngine.bestLocale(for: "en-GB")?.identifier.prefix(2),
            "en"
        )

        XCTAssertNil(AppleSpeechEngine.bestLocale(for: ""))
        XCTAssertNil(AppleSpeechEngine.bestLocale(for: "zz"))
    }

    /// A locally-selected engine is never rerouted.
    func testLocalEnginesAreUnaffectedByTheDraftLane() {
        for engine in [TranscriptionEngine.whisper, .appleDictation] {
            for isFinal in [true, false] {
                XCTAssertEqual(
                    STTService.executionEngine(
                        selectedEngine: engine,
                        isFinal: isFinal,
                        isLocalDraftLaneAvailable: true
                    ),
                    engine
                )
            }
        }
    }

    func testSystemAudioRecoveryUsesBoundedBackoff() {
        XCTAssertEqual(SystemAudioCaptureRetryPolicy.delaySeconds(forAttempt: 1), 0.5)
        XCTAssertEqual(SystemAudioCaptureRetryPolicy.delaySeconds(forAttempt: 2), 1.0)
        XCTAssertEqual(SystemAudioCaptureRetryPolicy.delaySeconds(forAttempt: 3), 2.0)
        XCTAssertEqual(SystemAudioCaptureRetryPolicy.delaySeconds(forAttempt: 4), 4.0)
        XCTAssertEqual(SystemAudioCaptureRetryPolicy.delaySeconds(forAttempt: 8), 15.0)
        XCTAssertNil(SystemAudioCaptureRetryPolicy.delaySeconds(forAttempt: 9))
        XCTAssertNil(SystemAudioCaptureRetryPolicy.delaySeconds(forAttempt: 0))
    }

    /// Downsampling now low-passes before it decimates, so the assertions here
    /// are on the interior of the buffer rather than its first and last samples.
    ///
    /// The anti-alias FIR is symmetric with unit DC gain, which means it passes
    /// a linear ramp through untouched — 3:1 decimation of `0…479` still lands
    /// exactly on 120, 240, 360. What it cannot reproduce is the ramp's *edges*:
    /// those sit inside the kernel's half-width, where the convolution is still
    /// reading zero padding, and every FIR settles there. The old assertions on
    /// `converted[0]`, `[1]` and `[159]` were pinning unfiltered interpolation,
    /// which is exactly the behaviour that aliased everything above 8 kHz back
    /// into the speech band.
    func testSystemAudioSampleConverterDownsamples48kTo16k() {
        let samples = (0..<480).map(Float.init)
        let converted = SystemAudioSampleConverter.normalizeTo16kMono(
            samples,
            sourceSampleRate: 48_000
        )

        XCTAssertEqual(converted.count, 160)
        XCTAssertEqual(converted[40], 120, accuracy: 0.01)
        XCTAssertEqual(converted[80], 240, accuracy: 0.01)
        XCTAssertEqual(converted[120], 360, accuracy: 0.01)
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
                textSimilarity: 0.45,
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

    @MainActor
    func testConfirmedMicDuplicateRollsBackWhenSpeakerLaterConfirmsIt() {
        let turn = TurnFinalization(source: .microphone)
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

    @MainActor
    func testSpeakerLiveBubbleHidesRetainedCommitDuplicate() {
        let presence = LiveTranscriptPresence()
        let sentence = "Thank you for giving me the opportunity to be interviewed today."

        presence.update(.speaker, hasActivity: true, text: sentence, turnStartedAt: Date())
        XCTAssertTrue(presence.speaker.isVisible)

        presence.commit(.speaker, committedText: sentence)
        XCTAssertFalse(presence.speaker.isVisible, "Live row must retire once history owns the sentence")
        XCTAssertEqual(presence.speaker.text, "")
    }

    @MainActor
    func testSpeakerLiveBubbleHandsOffWhenFinalCorrectsTheLastWords() {
        let presence = LiveTranscriptPresence()
        presence.update(
            .speaker,
            hasActivity: true,
            text: "Can you even take a look at this right here You've got shadows of the buildings in",
            turnStartedAt: Date(),
            usesStreamingHypothesis: true
        )

        presence.commit(
            .speaker,
            committedText: "Can you even take a look at this right here You've got shadows of the buildings right"
        )

        XCTAssertFalse(presence.speaker.isVisible, "Corrected final must replace the live row instead of duplicating it")
    }


    @MainActor
    func testSpeakerLiveBubbleSuppressesProcessingSpinnerImmediatelyAfterCommit() {
        let presence = LiveTranscriptPresence()
        let sentence = "Thank you for giving me the opportunity to be interviewed today."

        presence.update(.speaker, hasActivity: true, text: sentence, turnStartedAt: Date())
        presence.commit(.speaker, committedText: sentence)

        // A transcription round-trip starting right after the commit must not
        // re-open the row as an empty spinner.
        presence.update(.speaker, hasActivity: true, text: "", turnStartedAt: Date())
        XCTAssertFalse(presence.speaker.isVisible)
    }

    @MainActor
    func testSpeakerLiveBubbleNeverRendersAnEmptyProcessingPlaceholder() {
        let presence = LiveTranscriptPresence()

        // VAD open and cloud transcription in flight, but no words yet.
        presence.update(.speaker, hasActivity: true, text: "", turnStartedAt: Date())
        XCTAssertFalse(presence.speaker.isVisible)
        XCTAssertEqual(presence.speaker.text, "")
    }

    @MainActor
    func testSpeakerLiveBubbleSurvivesEmptyPartialBetweenChunks() {
        let presence = LiveTranscriptPresence()

        for _ in 0..<3 {
            presence.update(.speaker, hasActivity: true, text: "So tell me about", turnStartedAt: Date())
        }
        XCTAssertTrue(presence.speaker.isVisible)

        // The engine blanks the partial between chunks while the speaker is still
        // talking. This is the show → vanish → show flicker: the row must hold,
        // and must keep showing the words it already had.
        presence.update(.speaker, hasActivity: true, text: "", turnStartedAt: Date())
        XCTAssertTrue(presence.speaker.isVisible)
        XCTAssertEqual(presence.speaker.text, "So tell me")

        for _ in 0..<3 {
            presence.update(.speaker, hasActivity: true, text: "So tell me about yourself", turnStartedAt: Date())
        }
        XCTAssertTrue(presence.speaker.isVisible)
        XCTAssertEqual(presence.speaker.text, "So tell me about")
    }

    @MainActor
    func testLiveBubbleStartTimeIsStableAcrossPartialRevisions() {
        let presence = LiveTranscriptPresence()
        let started = Date(timeIntervalSince1970: 500)

        presence.update(.speaker, hasActivity: true, text: "First", turnStartedAt: started)
        let initial = presence.speaker.startedAt

        // Later partials must not re-stamp the turn, or the row would jump around
        // the chronological timeline while the speaker is mid-sentence.
        presence.update(.speaker, hasActivity: true, text: "First second", turnStartedAt: Date())
        XCTAssertEqual(presence.speaker.startedAt, initial)
    }

    @MainActor
    func testCandidateAndSpeakerLanesAreIndependent() {
        let presence = LiveTranscriptPresence()

        presence.update(.speaker, hasActivity: true, text: "Question?", turnStartedAt: Date())
        presence.update(.candidate, hasActivity: true, text: "Answer.", turnStartedAt: Date())
        XCTAssertTrue(presence.speaker.isVisible)
        XCTAssertTrue(presence.candidate.isVisible)

        presence.commit(.speaker, committedText: "Question?")
        XCTAssertFalse(presence.speaker.isVisible)
        XCTAssertTrue(presence.candidate.isVisible, "Committing one lane must not retire the other")
    }

    @MainActor
    func testNonMatchingCommitDoesNotRetireActiveLane() {
        let presence = LiveTranscriptPresence()
        for _ in 0..<3 {
            presence.update(.candidate, hasActivity: true, text: "I am still answering", turnStartedAt: Date())
        }

        // History changes replay the newest committed turn for both lanes, so the
        // candidate lane sees the speaker's sentence. It must ignore it rather
        // than begin retiring a bubble that is still being spoken into.
        presence.commit(.candidate, committedText: "An unrelated speaker question")

        XCTAssertTrue(presence.candidate.isVisible)
        XCTAssertEqual(presence.candidate.text, "I am still")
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

    @MainActor
    func testSpeakerLiveBubbleStaysMountedUntilHistoryAcceptsCommit() {
        let presence = LiveTranscriptPresence()

        presence.update(.speaker, hasActivity: false, text: "A stable speaker question", turnStartedAt: Date())
        XCTAssertTrue(presence.speaker.isVisible)

        // History has not accepted this turn yet (a different, older sentence is
        // the newest committed one) — the live row must stay put.
        presence.commit(.speaker, committedText: "An older, unrelated question")
        XCTAssertTrue(presence.speaker.isVisible)
    }

    func testSpeakerActivityIgnoresIdleEngine() {
        XCTAssertFalse(
            SpeakerLiveTranscriptPresentation.hasActivity(
                isListening: true,
                liveText: "",
                isCloudProcessing: false,
                isSpeechDetected: false,
                hasRecentEnergy: false
            )
        )
    }

    func testSpeakerActivityCoversMidTurnTranscriptionGap() {
        // No partial right now, but the engine is still resolving the chunk — this
        // is what keeps the bubble mounted instead of flickering out.
        XCTAssertTrue(
            SpeakerLiveTranscriptPresentation.hasActivity(
                isListening: true,
                liveText: "",
                isCloudProcessing: true,
                isSpeechDetected: false,
                hasRecentEnergy: false
            )
        )
    }

    func testSpeakerActivityIsFalseWhenNotListening() {
        XCTAssertFalse(
            SpeakerLiveTranscriptPresentation.hasActivity(
                isListening: false,
                liveText: "Leftover partial",
                isCloudProcessing: true,
                isSpeechDetected: true,
                hasRecentEnergy: true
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

    func testBatchSTTModelUsesJsonResponseFormat() {
        XCTAssertEqual(BatchTranscriptionEngine.transcriptionModel, "microsoft/mai-transcribe-2")
        XCTAssertEqual(BatchTranscriptionEngine.proxyRequestType, "openrouter_stt")
        XCTAssertEqual(
            BatchTranscriptionEngine.responseFormat(for: BatchTranscriptionEngine.transcriptionModel),
            "json"
        )
    }

    func testLegacyWhisperStyleModelsCanStillUseVerboseJson() {
        XCTAssertEqual(
            BatchTranscriptionEngine.responseFormat(for: "whisper-1"),
            "verbose_json"
        )
    }
}

extension STTHardeningTests {

    /// The cloud uploader keeps the *suffix* of the speech buffer, so any gap
    /// between these two bounds is silently discarded audio — the opening of a
    /// long question, which is exactly the part that says what is being asked.
    /// They were 15s and 30s, so every utterance over 15 seconds reached the
    /// provider truncated and the assistant answered a sentence fragment.
    func testCloudTranscriptionWindowMatchesSpeechBuffer() {
        XCTAssertEqual(
            AppConfig.cloudTranscriptionMaxAudioSeconds,
            AppConfig.maxWhisperContextSeconds,
            "Cloud upload window must match the retained speech buffer, or leading audio is dropped"
        )
    }

    /// The proxy rejects clips longer than 60s before reserving credits. The
    /// client window has to stay comfortably under that or ordinary long
    /// utterances would start failing in live meetings.
    func testCloudTranscriptionWindowFitsServerCeiling() {
        let serverCeilingSeconds: Double = 60
        XCTAssertLessThanOrEqual(
            AppConfig.cloudTranscriptionMaxAudioSeconds,
            serverCeilingSeconds / 2,
            "Client window should keep 2x headroom under the proxy's MAX_STT_AUDIO_SECONDS"
        )
    }

    /// The timeout scales with the clip so both ends of the range are served.
    ///
    /// A flat value cannot: sized for short clips it abandons long utterances
    /// mid-flight (and the proxy bills the reservation anyway); sized for long
    /// clips it makes every short utterance — the common case in a live meeting —
    /// stall twice as long before giving up.
    func testTranscriptionTimeoutScalesWithClipLength() {
        // Short utterances keep exactly the fast-failure they have always had.
        XCTAssertEqual(
            AppConfig.cloudTranscriptionTimeout(forAudioSeconds: 3),
            AppConfig.batchTranscriptionTimeoutFloor,
            "A short utterance must not stall a live meeting any longer than before"
        )

        // A full-length clip gets materially more room than a short one.
        let fullLength = AppConfig.cloudTranscriptionTimeout(
            forAudioSeconds: AppConfig.cloudTranscriptionMaxAudioSeconds
        )
        XCTAssertGreaterThan(
            fullLength,
            AppConfig.cloudTranscriptionTimeout(forAudioSeconds: 3),
            "A full-length clip needs more headroom than a short one"
        )

        // Monotonic: a longer clip never gets less time than a shorter one.
        var previous = 0.0
        for seconds in stride(from: 0.0, through: 40.0, by: 2.0) {
            let timeout = AppConfig.cloudTranscriptionTimeout(forAudioSeconds: seconds)
            XCTAssertGreaterThanOrEqual(timeout, previous, "timeout must be monotonic in clip length")
            previous = timeout
        }

        // Bounded at both ends, and always inside the proxy's 90s deadline so the
        // client decides when to give up rather than the server.
        for seconds in [-5.0, 0.0, 1.0, 30.0, 120.0, 10_000.0] {
            let timeout = AppConfig.cloudTranscriptionTimeout(forAudioSeconds: seconds)
            XCTAssertGreaterThanOrEqual(timeout, AppConfig.batchTranscriptionTimeoutFloor)
            XCTAssertLessThanOrEqual(timeout, AppConfig.batchTranscriptionTimeoutCeiling)
            XCTAssertLessThan(timeout, 90, "must expire before the proxy's transcription deadline")
        }
    }
}
