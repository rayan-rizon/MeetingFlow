import XCTest
@testable import MeetingFlow

/// "Meeting Audio Language" is supposed to pin the transcript, but nothing
/// enforced it past the local recognizer: a low-confidence English pass triggers
/// a cloud rescue, the cloud model auto-detects whatever was actually spoken, and
/// its foreign-language text was adopted verbatim into the transcript and the AI
/// prompt.
final class TranscriptLanguagePolicyTests: XCTestCase {

    func testFluxHintFallsBackToAutoDetectForUnsupportedLanguage() {
        XCTAssertEqual(
            TranscriptLanguagePolicy.fluxLanguageHint("filipino"),
            WhisperModelResolver.automaticLanguageCode
        )
    }

    private func decide(
        configured: String,
        result: String,
        text: String = "a plain latin sentence",
        origin: TranscriptLanguagePolicy.Origin = .autoDetecting,
        hasPinnedAlternative: Bool = true
    ) -> TranscriptLanguagePolicy.Decision {
        TranscriptLanguagePolicy.decide(.init(
            configuredLanguage: configured,
            resultLanguage: result,
            resultText: text,
            origin: origin,
            hasPinnedAlternative: hasPinnedAlternative
        ))
    }

    // MARK: - Matching language

    func testMatchingLanguageIsAccepted() {
        XCTAssertEqual(decide(configured: "en", result: "en"), .accept)
        XCTAssertEqual(decide(configured: "bn", result: "bn"), .accept)
    }

    func testAutoDetectKeepsTheLanguageThatWasActuallySpoken() {
        XCTAssertEqual(
            decide(configured: "auto", result: "es", text: "¿Puedes explicar la arquitectura?"),
            .accept
        )
    }

    func testAutoDetectNeverReloadsAnEnglishOnlyWhisperModel() {
        let defaults = UserDefaults(suiteName: #function)!
        defer { defaults.removePersistentDomain(forName: #function) }
        defaults.set("Auto-detect", forKey: "onboardingMeetingAudioLanguage")

        XCTAssertFalse(WhisperModelResolver.resolvedModel(userDefaults: defaults).rawValue.hasSuffix(".en"))
        XCTAssertFalse(WhisperModelResolver.compatibleModel(.baseEn, userDefaults: defaults).rawValue.hasSuffix(".en"))
    }

    func testNonEnglishMeetingsUseAtLeastTheSmallWhisperModel() {
        let rule = WhisperModelResolver.model(_:forLanguage:computeTier:)
        // English keeps whatever the user prefers.
        XCTAssertEqual(rule(.baseEn, "en", .medium), .baseEn)
        XCTAssertEqual(rule(.tinyEn, "en", .low), .tinyEn)
        // Latin-script languages and Auto-detect: never below Small on Apple silicon.
        for preferred in [WhisperModelSize.tinyEn, .baseEn, .base, .distilSmallEn] {
            XCTAssertEqual(rule(preferred, "es", .medium), .small)
            XCTAssertEqual(rule(preferred, "auto", .high), .small)
        }
        // A stronger explicit choice is kept; Intel stays on base.
        XCTAssertEqual(rule(.distilLargeV3, "fr", .medium), .distilLargeV3)
        XCTAssertEqual(rule(.base, "de", .low), .base)
        // Non-Latin scripts keep the large multilingual model.
        XCTAssertEqual(rule(.small, "bn", .medium), .distilLargeV3)
    }

    func testSettingsReloadFollowsTheMeetingLanguage() {
        let defaults = UserDefaults(suiteName: #function)!
        defer { defaults.removePersistentDomain(forName: #function) }
        defaults.set("Spanish", forKey: "onboardingMeetingAudioLanguage")

        XCTAssertNotEqual(WhisperModelResolver.compatibleModel(.baseEn, userDefaults: defaults), .baseEn)
    }

    func testLocaleTagsAreTreatedAsTheirBaseLanguage() {
        XCTAssertEqual(decide(configured: "en", result: "en-US"), .accept)
        XCTAssertEqual(decide(configured: "en", result: "EN_gb"), .accept)
        XCTAssertEqual(decide(configured: "pt", result: "pt-BR"), .accept)
    }

    func testEngineReportingALanguageNameRatherThanACodeStillMatches() {
        XCTAssertEqual(decide(configured: "en", result: "English"), .accept)
        XCTAssertEqual(decide(configured: "bn", result: "Bengali"), .accept)
    }

    // MARK: - Missing metadata

    func testMissingLanguageMetadataNeverThrowsAwayATranscript() {
        XCTAssertEqual(decide(configured: "en", result: ""), .accept)
        XCTAssertEqual(decide(configured: "en", result: "   "), .accept)
        XCTAssertEqual(decide(configured: "", result: "bn"), .accept)
    }

    // MARK: - Foreign speech

    func testForeignSpeechInAnEnglishMeetingIsTranslated() {
        // Whisper's translate task targets English, so an English-configured
        // meeting can render the speech rather than drop it.
        XCTAssertEqual(decide(configured: "en", result: "bn"), .translate)
        XCTAssertEqual(decide(configured: "en", result: "es"), .translate)
    }

    func testForeignSpeechInANonEnglishMeetingFallsBackToThePinnedResult() {
        // No translation path to Bengali exists, so prefer the result that was
        // decoded in the configured language.
        XCTAssertEqual(decide(configured: "bn", result: "en"), .reject)
    }

    func testForeignSpeechIsKeptWhenThereIsNoPinnedAlternative() {
        // Dropping it would leave the turn empty — some transcript beats none.
        XCTAssertEqual(
            decide(configured: "bn", result: "en", hasPinnedAlternative: false),
            .accept
        )
    }

    // MARK: - Script mismatch (the hallucination case)

    /// "这是办法的。" is a stock Whisper hallucination on near-silence. It shows
    /// up in an English meeting while the engine still reports the language it
    /// was pinned to, so the reported code cannot gate it — only the script can.
    func testHallucinatedCJKInAnEnglishMeetingIsDropped() {
        XCTAssertEqual(
            decide(configured: "en", result: "en", text: "这是办法的。", origin: .pinnedLocal),
            .reject
        )
    }

    func testAPinnedDecoderReturningForeignScriptIsNeverTranslated() {
        // A pinned decoder was told which language to use. Foreign script back is
        // a hallucination, so re-running it in translate mode would just produce
        // another one.
        for script in ["これはペンです", "이것은 계획입니다", "这是办法的。"] {
            XCTAssertEqual(
                decide(configured: "en", result: "en", text: script, origin: .pinnedLocal),
                .reject,
                "\(script) must not reach an English transcript"
            )
        }
    }

    func testGenuineForeignSpeechFromTheCloudIsTranslatedNotDropped() {
        // The cloud engine detects language from the audio, so foreign script
        // from it usually means someone really did speak another language.
        XCTAssertEqual(
            decide(configured: "en", result: "zh", text: "这是办法的。", origin: .autoDetecting),
            .translate
        )
    }

    func testForeignScriptIsDroppedWhenThereIsNoTranslationPath() {
        XCTAssertEqual(
            decide(configured: "es", result: "zh", text: "这是办法的。", origin: .autoDetecting),
            .reject
        )
    }

    func testANonLatinMeetingKeepsItsOwnScript() {
        // A Bengali meeting receiving Bengali must not trip the Latin-script rule.
        XCTAssertFalse(TranscriptLanguagePolicy.isScriptMismatch(
            configuredLanguage: "bn",
            text: "আমি ভালো আছি"
        ))
        XCTAssertEqual(
            decide(configured: "bn", result: "bn", text: "আমি ভালো আছি", origin: .pinnedLocal),
            .accept
        )
    }

    func testANonLatinMeetingRejectsAnotherNonLatinScript() {
        // Bangla heard through the speakers, written by the local model in Devanagari.
        XCTAssertTrue(TranscriptLanguagePolicy.isScriptMismatch(configuredLanguage: "bn", text: "आपी आज के बाचारे जाबो तुम्ही की अमार शाथे आश्पे।"))
        XCTAssertEqual(
            decide(configured: "bn", result: "bn", text: "आपी आज के बाचारे जाबो", origin: .pinnedLocal),
            .reject
        )
        XCTAssertTrue(TranscriptLanguagePolicy.isScriptMismatch(configuredLanguage: "ko", text: "ほこりに思っているプロジェクト"))
        XCTAssertTrue(TranscriptLanguagePolicy.isScriptMismatch(configuredLanguage: "ru", text: "هل يمكنك أن تخبرني"))
        // Each language's own script, kanji in Japanese, and English mixed in all stay.
        let own = ["bn": "আপনি কি বলতে পারেন", "hi": "क्या आप बता सकते हैं", "ar": "هل يمكنك أن تخبرني",
                   "ru": "Расскажите о проекте", "ko": "프로젝트에 대해 말씀해 주시겠어요", "zh": "你能谈谈一个项目吗",
                   "ja": "誇りに思っているプロジェクト"]
        for (code, text) in own {
            XCTAssertFalse(TranscriptLanguagePolicy.isScriptMismatch(configuredLanguage: code, text: text), code)
            XCTAssertFalse(TranscriptLanguagePolicy.isScriptMismatch(configuredLanguage: code, text: "we used Kubernetes for the deploy"), code)
        }
    }

    func testPunctuationAndNumbersDoNotCountAsForeignScript() {
        // No letters at all must not be read as a script mismatch.
        XCTAssertFalse(TranscriptLanguagePolicy.isScriptMismatch(configuredLanguage: "en", text: "42 — 3.14 …"))
        XCTAssertFalse(TranscriptLanguagePolicy.isScriptMismatch(configuredLanguage: "en", text: ""))
    }

    func testAccentedLatinIsStillLatin() {
        for text in ["café über naïve", "señor Ångström", "Ćwiczenie ćma"] {
            XCTAssertFalse(
                TranscriptLanguagePolicy.isScriptMismatch(configuredLanguage: "en", text: text),
                "\(text) is Latin script"
            )
        }
    }

    func testAStrayForeignWordDoesNotDiscardAnEnglishSentence() {
        // Mostly-English text with one borrowed word stays above the threshold.
        XCTAssertFalse(TranscriptLanguagePolicy.isScriptMismatch(
            configuredLanguage: "en",
            text: "we shipped the 東京 release last week and it went fine"
        ))
    }

    // MARK: - Normalization

    func testNormalizationIsCaseAndSeparatorInsensitive() {
        XCTAssertEqual(TranscriptLanguagePolicy.normalize("EN"), "en")
        XCTAssertEqual(TranscriptLanguagePolicy.normalize("  zh-Hans  "), "zh")
        XCTAssertEqual(TranscriptLanguagePolicy.normalize("pt_BR"), "pt")
        XCTAssertEqual(TranscriptLanguagePolicy.normalize(""), "")
    }

    func testTranslationOnlyTargetsEnglish() {
        // Whisper cannot translate into anything else; the policy must not
        // promise a translation it can't deliver.
        XCTAssertEqual(TranscriptLanguagePolicy.translationTargetLanguage, "en")

        for language in SupportedLanguage.all where language.code != "en" {
            XCTAssertNotEqual(
                decide(configured: language.code, result: "en"),
                .translate,
                "\(language.displayName) has no translation path"
            )
        }
    }
}
