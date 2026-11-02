import Foundation
import XCTest
@testable import MeetingFlow

/// Regression tests for the multilingual meeting fixes found in the live
/// language test (2026-10-14): Japanese and Chinese questions were dropped as
/// "one word", streamed turns were stamped with the configured language rather
/// than the spoken one, and Settings never said which engine supports a language.
final class LanguageHandlingTests: XCTestCase {

    // MARK: - Word counting

    func testSpacedLanguagesCountWhitespaceSeparatedWords() {
        XCTAssertEqual(SpokenWordCount.count("What is your biggest strength"), 5)
        XCTAssertEqual(SpokenWordCount.count("Was ist Ihre größte Stärke als Ingenieur"), 7)
        // Korean uses spaces between words and must not be treated as unspaced.
        XCTAssertEqual(SpokenWordCount.count("당신의 가장 큰 강점은 무엇입니까"), 5)
    }

    func testUnspacedLanguagesAreNotCountedAsOneWord() {
        // The whole sentence has no spaces; it used to count as 1.
        XCTAssertGreaterThanOrEqual(SpokenWordCount.count("エンジニアとしてのあなたの最大の強みは何ですか"), 5)
        XCTAssertGreaterThanOrEqual(SpokenWordCount.count("你最大的优势是什么"), 4)
        XCTAssertGreaterThanOrEqual(SpokenWordCount.count("คุณมีจุดแข็งอะไรบ้าง"), 3)
    }

    func testSingleCharacterReplyStillCountsAsOneWord() {
        XCTAssertEqual(SpokenWordCount.count("好"), 1)
        XCTAssertEqual(SpokenWordCount.count(""), 0)
    }

    func testMixedScriptTokensAddBothParts() {
        // "Swift" is one word; the Japanese remainder adds its own.
        XCTAssertGreaterThanOrEqual(SpokenWordCount.count("Swiftでの経験について教えてください"), 4)
    }

    // MARK: - Live routing

    func testJapaneseAndChineseStatementsAreNotIgnoredLocally() {
        for text in ["エンジニアとしてのあなたの最大の強みは何ですか", "你最大的优势是什么"] {
            let analysis = QuestionClassifier.shared.analyze(text)
            let decision = LiveTurnRoutingPolicy.localDecision(text: text, phase: .final, analysis: analysis)
            // nil means "ask the semantic model", never a local ignore.
            XCTAssertNotEqual(decision?.route, .ignore, "\(text) was dropped locally")
        }
    }

    func testALoneWordIsStillIgnoredLocally() {
        let analysis = QuestionClassifier.shared.analyze("Interesting")
        if analysis.intent == .statement {
            XCTAssertEqual(
                LiveTurnRoutingPolicy.localDecision(text: "Interesting", phase: .final, analysis: analysis)?.route,
                .ignore
            )
        }
    }

    func testFullwidthAndArabicQuestionMarksEndAQuestion() {
        XCTAssertTrue(LiveTurnRoutingPolicy.endsWithQuestionMark("何ですか？"))
        XCTAssertTrue(LiveTurnRoutingPolicy.endsWithQuestionMark("ما هي نقاط قوتك؟"))
        XCTAssertTrue(LiveTurnRoutingPolicy.endsWithQuestionMark("Why?"))
        XCTAssertFalse(LiveTurnRoutingPolicy.endsWithQuestionMark("Why."))
    }

    // MARK: - Spoken language detection

    func testTheSpokenLanguageIsIdentifiedNotTheConfiguredOne() {
        let cases: [(String, String)] = [
            ("¿Cuál es tu mayor fortaleza como ingeniero de software?", "es"),
            ("Was ist Ihre größte Stärke als Ingenieur in unserem Team?", "de"),
            ("Quelle est votre plus grande force en tant qu'ingénieur logiciel ?", "fr"),
            ("What is your biggest strength as a software engineer on this team?", "en"),
            ("エンジニアとしてのあなたの最大の強みは何ですか", "ja"),
            ("你最大的优势是什么", "zh"),
            ("Какая у вас самая сильная сторона как инженера", "ru"),
        ]
        for (text, expected) in cases {
            // The meeting is configured for German; the speaker is not using it.
            XCTAssertEqual(SpokenLanguageDetector.detect(text, fallback: "de"), expected, text)
        }
    }

    func testShortOrAmbiguousTextFallsBackToTheConfiguredLanguage() {
        XCTAssertEqual(SpokenLanguageDetector.detect("Yes", fallback: "de"), "de")
        XCTAssertEqual(SpokenLanguageDetector.detect("Okay, thanks", fallback: "fr"), "fr")
    }

    /// English built from words French shares used to be answered in French.
    func testEnglishMadeOfSharedWordsStaysInTheMeetingLanguage() {
        for text in ["Interview question number four.", "Introduction question, please.",
                     "Mission critical information question.", "Restaurant reservation confirmation."] {
            XCTAssertEqual(SpokenLanguageDetector.detect(text, fallback: "en"), "en", text)
        }
        XCTAssertEqual(SpokenLanguageDetector.detect("Pourquoi voulez-vous ce poste?", fallback: "en"), "fr")
        XCTAssertEqual(SpokenLanguageDetector.detect("¿Cuál es tu mayor fortaleza en el trabajo?", fallback: "en"), "es")
    }

    func testAutoDetectFallsBackToEnglishNotTheLiteralAuto() {
        XCTAssertEqual(SpokenLanguageDetector.detect("Hmm", fallback: WhisperModelResolver.automaticLanguageCode), "en")
    }

    // MARK: - Answer language rule

    @MainActor
    func testSystemRuleDefaultsToTheOutputLanguageAndDefersToTheTurnsLanguageLine() {
        let profiles = ProfileManager.shared
        let original = profiles.activeProfile
        defer {
            profiles.saveProfile(original)
            ConversationContextManager.shared.invalidateSystemPromptCache()
        }
        var german = original
        german.interviewLanguage = "de"
        profiles.saveProfile(german)

        let system = ConversationContextManager.shared.buildSystemInstruction()
        XCTAssertTrue(system.contains("Respond in German. A LANGUAGE line on the latest question"), system)
    }

    func testEachQuestionNamesItsOwnLanguage() {
        let directive = ConversationContextManager.languageDirective(turnLanguage: "es", outputLanguage: "en")
        XCTAssertEqual(directive, "The question above is in Spanish. Answer in Spanish, not English.")
    }

    func testNoDirectiveWhenTheQuestionIsInTheOutputLanguage() {
        XCTAssertNil(ConversationContextManager.languageDirective(turnLanguage: "en", outputLanguage: "en"))
        XCTAssertNil(ConversationContextManager.languageDirective(turnLanguage: "de", outputLanguage: "de"))
    }

    func testNoDirectiveForAutoOrUnknownLanguages() {
        XCTAssertNil(ConversationContextManager.languageDirective(
            turnLanguage: WhisperModelResolver.automaticLanguageCode, outputLanguage: "fr"))
        XCTAssertNil(ConversationContextManager.languageDirective(turnLanguage: "xx", outputLanguage: "fr"))
    }

    func testASpecificMeetingLanguageKeepsTheAnswerLanguageAndAutoDetectFollowsTheQuestion() {
        let fixed = ConversationContextManager.languageDirective(turnLanguage: "en", outputLanguage: "bn", followsQuestion: false)
        XCTAssertEqual(fixed, "The question above is in English, but answer in Bengali, the language chosen for answers.")
        XCTAssertEqual(
            ConversationContextManager.languageDirective(turnLanguage: "en", outputLanguage: "bn", followsQuestion: true),
            "The question above is in English. Answer in English, not Bengali."
        )
        XCTAssertNil(ConversationContextManager.languageDirective(turnLanguage: "bn", outputLanguage: "bn", followsQuestion: false))
        XCTAssertTrue(AnswerLanguageSupport.caption(outputLanguageName: "Bengali").contains("always written in Bengali"))
        XCTAssertTrue(AnswerLanguageSupport.caption(outputLanguageName: "Bengali", followsQuestion: true).contains("language of the question"))
    }

    func testTheCoresLanguageLineIsReplacedByThePlatformsDecision() {
        let core = "Interviewer: <user_speech>Tell me.</user_speech>\n\nLANGUAGE: The question above is in English. Answer in English, not Bengali."
        let fixed = "\n\nLANGUAGE: The question above is in English, but answer in Bengali, the language chosen for answers."
        XCTAssertEqual(
            ConversationContextManager.replacingTrailingLanguageLine(in: core, with: fixed),
            "Interviewer: <user_speech>Tell me.</user_speech>" + fixed
        )
        // The core wrote none (same language): nothing is added.
        XCTAssertEqual(ConversationContextManager.replacingTrailingLanguageLine(in: "Q", with: ""), "Q")
    }

    func testDirectiveWorksForNonLatinLanguages() {
        let directive = ConversationContextManager.languageDirective(turnLanguage: "ja", outputLanguage: "en")
        XCTAssertEqual(directive, "The question above is in Japanese. Answer in Japanese, not English.")
    }

    // MARK: - Language support by model

    func testAssemblyAICoversWhatItDocumentsAndNamesTheFallbackForTheRest() {
        for code in ["en", "hi", "ja", "zh", "tr", "fi", "ar"] {
            XCTAssertEqual(TranscriptionLanguageSupport.level(for: .assemblyAI, languageCode: code), .supported, code)
        }
        for code in ["bn", "pl"] {
            XCTAssertFalse(TranscriptionLanguageSupport.level(for: .assemblyAI, languageCode: code).isSupported, code)
        }
        XCTAssertTrue(TranscriptionLanguageSupport.level(for: .assemblyAI, languageCode: "auto").isSupported)
        // Every language it lists is a picker language, and 18 of the 20 are listed.
        let picker = Set(SupportedLanguage.all.map(\.code))
        XCTAssertTrue(TranscriptionLanguageSupport.assemblyAILiveLanguages.isSubset(of: picker))
        XCTAssertEqual(TranscriptionLanguageSupport.assemblyAILiveLanguages.count, 18)
    }

    func testAssemblyAIEnglishIsEnglishOnlyAndNamesTheFallback() {
        XCTAssertEqual(TranscriptionLanguageSupport.level(for: .assemblyAIEnglish, languageCode: "en"), .supported)
        for code in ["es", "hi", "bn", "auto"] {
            XCTAssertFalse(TranscriptionLanguageSupport.level(for: .assemblyAIEnglish, languageCode: code).isSupported, code)
        }
    }

    func testSonioxSupportsEveryListedLanguage() {
        for language in SupportedLanguage.all {
            XCTAssertEqual(
                TranscriptionLanguageSupport.level(for: .soniox, languageCode: language.code),
                .supported,
                language.displayName
            )
        }
        XCTAssertEqual(TranscriptionLanguageSupport.level(for: .soniox, languageCode: "auto"), .supported)
    }

    func testDeepgramStreamingCoversExactlyTheDocumentedTenLanguages() {
        XCTAssertEqual(TranscriptionLanguageSupport.deepgramLiveLanguages.count, 10)
        // Flux has only the multilingual model.
        for language in SupportedLanguage.all {
            XCTAssertEqual(
                TranscriptionLanguageSupport.level(for: .deepgramFlux, languageCode: language.code).isSupported,
                TranscriptionLanguageSupport.deepgramLiveLanguages.contains(language.code),
                "flux \(language.displayName)"
            )
        }
    }

    func testNova3PinsEveryPickerLanguageButNotUnlistedOnes() {
        for language in SupportedLanguage.all {
            XCTAssertTrue(TranscriptionLanguageSupport.level(for: .nova3, languageCode: language.code).isSupported, language.displayName)
        }
        XCTAssertFalse(TranscriptionLanguageSupport.level(for: .nova3, languageCode: "th").isSupported)
        // Auto-detect rides on `multi`, which covers ten of them.
        if case .supportedWithNote = TranscriptionLanguageSupport.level(for: .nova3, languageCode: "auto") {} else {
            XCTFail("Auto-detect on Nova-3 should say it follows only ten languages")
        }
    }

    func testSmartSaverIsJudgedOnYourMicrophoneAsWellAsTheSpeaker() {
        let lanes = TranscriptionLanguageSupport.lanes(routing: .smartSaver, selected: .soniox, languageCode: "bn")
        XCTAssertEqual(lanes.microphone, .whisper)
        XCTAssertEqual(lanes.speaker, .soniox)

        // Bengali: Soniox is fine, but the voice on this Mac needs the big model,
        // so the picker must say so instead of "live captions work".
        let bengali = TranscriptionLanguageSupport.summary(routing: .smartSaver, selected: .whisper, languageCode: "bn")
        guard case .supportedWithNote(let note) = bengali.level else { return XCTFail("\(bengali.level)") }
        XCTAssertTrue(note.contains("Your voice"), note)
        XCTAssertTrue(note.contains("Cloud Quality"), note)
        XCTAssertEqual(TranscriptionLanguageSupport.level(routing: .smartSaver, selected: .whisper, languageCode: "en"), .supported)
    }

    func testLocalPrivacyExplainsTheWhisperFallbackForApplesMissingLanguages() {
        let summary = TranscriptionLanguageSupport.summary(
            routing: .localPrivacy, selected: .appleDictation, languageCode: "es", hasAppleLocale: { $0 == "en" }
        )
        XCTAssertTrue(summary.level.isSupported)
        XCTAssertEqual(summary.engine, .whisper)
        XCTAssertTrue(summary.message.contains("Apple Dictation has no on-device model for Spanish"), summary.message)
        XCTAssertTrue(summary.message.contains("Local Whisper"), summary.message)
    }

    func testLocalPrivacyAdmitsBengaliIsNotAccurateAndNamesTheSettingThatIs() {
        for selected in [TranscriptionEngine.whisper, .appleDictation] {
            let summary = TranscriptionLanguageSupport.summary(
                routing: .localPrivacy, selected: selected, languageCode: "bn", hasAppleLocale: { $0 == "en" }
            )
            guard case .unsupported = summary.level else { return XCTFail("\(selected): \(summary.level)") }
            XCTAssertTrue(summary.message.contains("Cloud Quality"), summary.message)
            XCTAssertLessThan(summary.message.count, 110, summary.message)
        }
        XCTAssertEqual(
            TranscriptionLanguageSupport.pickerTitle("Bengali", level: .unsupported("x"), needs: TranscriptionLanguageSupport.pickerSuggestion(routing: .localPrivacy, selected: .whisper, languageCode: "bn")),
            "Bengali · needs Cloud Quality"
        )
        // Cloud and Smart Saver keep Bengali selectable; the latter only carries a caveat.
        XCTAssertEqual(TranscriptionLanguageSupport.level(routing: .cloudQuality, selected: .soniox, languageCode: "bn"), .supported)
        XCTAssertTrue(TranscriptionLanguageSupport.level(routing: .smartSaver, selected: .whisper, languageCode: "bn").isSupported)
        XCTAssertTrue(TranscriptionLanguageSupport.level(routing: .localPrivacy, selected: .whisper, languageCode: "ja").isSupported)
    }

    func testCloudQualityFluxGraysOutLanguagesItCannotStream() {
        let level = TranscriptionLanguageSupport.level(routing: .cloudQuality, selected: .deepgramFlux, languageCode: "ko")
        XCTAssertFalse(level.isSupported)
        XCTAssertEqual(
            TranscriptionLanguageSupport.blockingEngine(routing: .cloudQuality, selected: .deepgramFlux, languageCode: "ko"),
            .deepgramFlux
        )
    }

    func testUnsupportedPairingNamesTheFix() {
        let summary = TranscriptionLanguageSupport.summary(for: .deepgramFlux, languageCode: "ko")
        XCTAssertFalse(summary.level.isSupported)
        XCTAssertTrue(summary.message.contains("Korean"), summary.message)
        XCTAssertTrue(summary.message.contains("Soniox"), summary.message)
    }

    func testAppleDictationUsesInstalledLocalesAndCannotAutoDetect() {
        XCTAssertTrue(TranscriptionLanguageSupport.level(for: .appleDictation, languageCode: "en", hasAppleLocale: { _ in true }).isSupported)
        XCTAssertFalse(TranscriptionLanguageSupport.level(for: .appleDictation, languageCode: "bn", hasAppleLocale: { $0 == "en" }).isSupported)
        XCTAssertFalse(TranscriptionLanguageSupport.level(for: .appleDictation, languageCode: "auto", hasAppleLocale: { _ in true }).isSupported)
    }

    func testWhisperNotesTheHeavierModelForNonLatinScripts() {
        if case .supportedWithNote = TranscriptionLanguageSupport.level(for: .whisper, languageCode: "ja") {} else {
            XCTFail("Japanese on Whisper should carry the larger-model note")
        }
        XCTAssertTrue(TranscriptionLanguageSupport.level(for: .whisper, languageCode: "de").isSupported)
        XCTAssertEqual(TranscriptionLanguageSupport.level(for: .whisper, languageCode: "en"), .supported)
    }

    func testSettingsAndTheMeetingAgreeOnTheEngine() {
        XCTAssertEqual(TranscriptionRoutingMode.liveEngine(routing: .smartSaver, selected: .whisper), .soniox)
        XCTAssertEqual(TranscriptionRoutingMode.liveEngine(routing: .cloudQuality, selected: .deepgramFlux), .deepgramFlux)
        XCTAssertEqual(TranscriptionRoutingMode.liveEngine(routing: .cloudQuality, selected: .whisper), .soniox)
        XCTAssertEqual(TranscriptionRoutingMode.liveEngine(routing: .localPrivacy, selected: .soniox), .whisper)
        // Apple Dictation is not offered: a setting saved with it runs Whisper on this Mac.
        XCTAssertEqual(TranscriptionRoutingMode.liveEngine(routing: .localPrivacy, selected: .appleDictation), .whisper)
    }

    @MainActor
    func testASavedAppleDictationSettingMovesToWhisper() {
        let defaults = UserDefaults.standard
        let saved = defaults.string(forKey: "transcriptionEngine")
        defer { defaults.set(saved, forKey: "transcriptionEngine") }

        defaults.set(TranscriptionEngine.appleDictation.rawValue, forKey: "transcriptionEngine")
        SettingsResetUtility.migrateLegacySettings()
        XCTAssertEqual(defaults.string(forKey: "transcriptionEngine"), TranscriptionEngine.whisper.rawValue)

        defaults.set(TranscriptionEngine.nova3.rawValue, forKey: "transcriptionEngine")
        SettingsResetUtility.migrateLegacySettings()
        XCTAssertEqual(defaults.string(forKey: "transcriptionEngine"), TranscriptionEngine.nova3.rawValue)
    }

    func testAnswerCaptionDoesNotNameModels() {
        let caption = AnswerLanguageSupport.caption(outputLanguageName: "Japanese")
        XCTAssertTrue(caption.contains("Japanese"))
        for model in AIModel.allCases {
            XCTAssertFalse(caption.contains(model.displayName), caption)
        }
    }

    func testSupportMessagesNameNoEngineExceptTheSuggestedOne() {
        let supported = TranscriptionLanguageSupport.summary(for: .nova3, languageCode: "en").message
        XCTAssertFalse(supported.contains("Deepgram"), supported)
        XCTAssertFalse(supported.contains("Nova"), supported)
        let unsupported = TranscriptionLanguageSupport.summary(for: .nova3, languageCode: "th").message
        XCTAssertTrue(unsupported.contains("Soniox"), unsupported)
        XCTAssertFalse(unsupported.contains("Deepgram"), unsupported)
    }

    func testUnsupportedRowsSayWhatToChoose() {
        let level = TranscriptionLanguageSupport.level(for: .nova3, languageCode: "th")
        XCTAssertEqual(
            TranscriptionLanguageSupport.pickerTitle("Thai", level: level, engine: .nova3),
            "Thai · needs Soniox"
        )
        XCTAssertEqual(
            TranscriptionLanguageSupport.pickerTitle("English", level: .supported, engine: .nova3),
            "English"
        )
    }
}

/// The overlay's low-credit strip turns a bare balance into minutes of meeting.
final class MeetingCreditEstimateTests: XCTestCase {

    func testDefaultSetupUsesTheDocumentedMixedMinuteCost() {
        XCTAssertEqual(
            MeetingCreditEstimate.creditsPerMinute(engine: .soniox),
            AppConfig.estimatedMixedCreditsPerMinute
        )
        // 57 credits, the figure from the confusing screenshot.
        let minutes = MeetingCreditEstimate.minutes(credits: 57, engine: .soniox)
        XCTAssertEqual(minutes ?? 0, 57 / AppConfig.estimatedMixedCreditsPerMinute, accuracy: 0.001)
        XCTAssertEqual(MeetingCreditEstimate.describe(minutes: minutes ?? 0), "about 13 min")
    }

    func testTwoFluxLanesCostAboutTwentyOneCreditsAMinute() {
        let perMinute = MeetingCreditEstimate.creditsPerMinute(engine: .deepgramFlux, lanes: 2) ?? 0
        XCTAssertEqual(perMinute, 21, accuracy: 1.5)
    }

    func testOnDeviceEnginesHaveNoMinuteEstimate() {
        XCTAssertNil(MeetingCreditEstimate.minutes(credits: 100, engine: .whisper))
        XCTAssertNil(MeetingCreditEstimate.minutes(credits: 100, engine: .appleDictation))
    }

    func testNegativeBalanceHasNoEstimate() {
        XCTAssertNil(MeetingCreditEstimate.minutes(credits: -1, engine: .soniox))
    }

    func testDescriptionsReadAsDurations() {
        XCTAssertEqual(MeetingCreditEstimate.describe(minutes: 0.4), "under a minute")
        XCTAssertEqual(MeetingCreditEstimate.describe(minutes: 12.4), "about 12 min")
        XCTAssertEqual(MeetingCreditEstimate.describe(minutes: 59.6), "about 1 h")
        XCTAssertEqual(MeetingCreditEstimate.describe(minutes: 145), "about 2 h 25 min")
        XCTAssertEqual(MeetingCreditEstimate.describe(minutes: 700), "about 11 h")
    }

    func testLargestPackIsHoursNotAnOpaqueNumber() {
        let minutes = MeetingCreditEstimate.minutes(credits: 3120, engine: .soniox) ?? 0
        XCTAssertTrue(MeetingCreditEstimate.describe(minutes: minutes).contains(" h"))
    }
}

/// The control bar gives things up one at a time instead of flipping between two
/// different-looking layouts at one cut-off.
final class ControlBarDensityTests: XCTestCase {

    func testTheDefaultPanelWidthShowsEverything() {
        XCTAssertEqual(ControlBarDensity(width: OverlayWindowLayout.defaultWidth), .full)
    }

    func testLabelsSurviveUntilTheyReallyDoNotFit() {
        XCTAssertEqual(ControlBarDensity(width: 780), .full)
        XCTAssertEqual(ControlBarDensity(width: 779), .balanced)
        XCTAssertTrue(ControlBarDensity(width: 700).showsActionLabels)
        XCTAssertFalse(ControlBarDensity(width: 700).showsProfileName)
    }

    /// Idle or live, the standard width shows every label: nothing clips and
    /// nothing changes when a meeting starts.
    func testTheStandardWidthShowsEverythingIdleAndLive() {
        XCTAssertEqual(ControlBarDensity(width: OverlayWindowLayout.defaultWidth), .full)
        XCTAssertEqual(ControlBarDensity(width: OverlayWindowLayout.defaultWidth, isLive: true), .full)
    }

    func testIconsOnlyBelowTheLabelledMinimum() {
        XCTAssertEqual(ControlBarDensity(width: 679), .compact)
        XCTAssertFalse(ControlBarDensity(width: 600).showsActionLabels)
        XCTAssertTrue(ControlBarDensity(width: 600).showsElapsedTime)
    }

    func testTheNarrowestBarDropsTheTimerToo() {
        XCTAssertEqual(ControlBarDensity(width: 559), .minimal)
        XCTAssertFalse(ControlBarDensity(width: 500).showsElapsedTime)
    }

    func testDensityOnlyEverShrinksAsTheBarNarrows() {
        // Walking from wide to narrow, a feature that has gone never returns,
        // and the profile name always goes before the action labels do.
        var seenNoName = false, seenNoLabels = false, seenNoTimer = false
        for width in stride(from: 1200.0, through: 400.0, by: -5.0) {
            let d = ControlBarDensity(width: CGFloat(width))
            if seenNoName { XCTAssertFalse(d.showsProfileName, "\(width)") }
            if seenNoLabels { XCTAssertFalse(d.showsActionLabels, "\(width)") }
            if seenNoTimer { XCTAssertFalse(d.showsElapsedTime, "\(width)") }
            if !d.showsActionLabels { XCTAssertFalse(d.showsProfileName, "\(width)") }
            seenNoName = seenNoName || !d.showsProfileName
            seenNoLabels = seenNoLabels || !d.showsActionLabels
            seenNoTimer = seenNoTimer || !d.showsElapsedTime
        }
        XCTAssertTrue(seenNoName && seenNoLabels && seenNoTimer)
    }
}

final class OverlayWidthDefaultsTests: XCTestCase {

    func testResetWritesTheSameWidthAFreshInstallUses() {
        let suite = UserDefaults(suiteName: "overlay-width-\(UUID().uuidString)")!
        // Mirror what resetAllSettings writes for the overlay width.
        suite.set(Double(OverlayWindowLayout.defaultWidth), forKey: "overlayWidth")
        XCTAssertEqual(
            OverlayWindowLayout.preferredWidth(saved: suite.double(forKey: "overlayWidth")),
            OverlayWindowLayout.defaultWidth
        )
        XCTAssertEqual(ControlBarDensity(width: OverlayWindowLayout.defaultWidth), .full)
    }

    func testTheLegacyResetWidthIsTreatedAsUnset() {
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 820), OverlayWindowLayout.defaultWidth)
    }

    /// A saved width inside the 880–1040 range is kept; anything else is the standard.
    func testSavedWidthsStayWithinTheAllowedRange() {
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 1000), 1000)
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 1200), OverlayWindowLayout.defaultWidth)
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 650), OverlayWindowLayout.defaultWidth)
    }
}
