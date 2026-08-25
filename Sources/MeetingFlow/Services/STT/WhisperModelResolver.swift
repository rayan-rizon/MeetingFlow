import Foundation

// MARK: - WhisperModelResolver

enum WhisperModelResolver {
    static let preferenceKey = "selectedWhisper"
    /// Stored UI value for a meeting where speakers may change languages.
    static let automaticLanguageCode = "auto"
    static let automaticLanguageDisplayName = "Auto-detect"

    /// Languages that use non-Latin scripts and require `distil-large-v3`
    /// for native script output. Smaller models romanize these languages.
    static let nonLatinLanguageCodes: Set<String> = [
        "bn", "hi", "ar", "zh", "ja", "ko", "ru"
    ]

    /// Display names corresponding to non-Latin languages (for matching UserDefaults values).
    static let nonLatinDisplayNames: Set<String> = [
        "Bengali", "Hindi", "Arabic", "Chinese", "Japanese", "Korean", "Russian"
    ]

    /// Returns the user's selected audio language code, or "en" by default.
    /// `auto` deliberately remains distinct from an unknown/legacy value: it
    /// means the recognizer may identify the language from the audio.
    static func currentLanguageCode(userDefaults: UserDefaults = .standard) -> String {
        let savedAudioLang = userDefaults.string(forKey: "onboardingMeetingAudioLanguage") ?? "English"
        if savedAudioLang == automaticLanguageDisplayName {
            return automaticLanguageCode
        }
        if let matched = SupportedLanguage.all.first(where: { savedAudioLang.contains($0.displayName) }) {
            return matched.code
        }
        return "en"
    }

    /// Whether the user's selected language uses a non-Latin script.
    static func isNonLatinLanguage(userDefaults: UserDefaults = .standard) -> Bool {
        let code = currentLanguageCode(userDefaults: userDefaults)
        return nonLatinLanguageCodes.contains(code)
    }

    static func resolvedModel(userDefaults: UserDefaults = .standard) -> WhisperModelSize {
        let langCode = currentLanguageCode(userDefaults: userDefaults)
        if langCode == automaticLanguageCode {
            // `.en` models cannot identify or transcribe another language.
            // Use Whisper's multilingual base model whenever the user opted
            // into auto-detection, even if an old English-only preference is
            // still stored.
            if let raw = userDefaults.string(forKey: preferenceKey),
               let model = WhisperModelSize(rawValue: raw),
               !model.rawValue.hasSuffix(".en") {
                return model
            }
            return .base
        }
        let isNonEnglish = langCode != "en"
        let isNonLatin = nonLatinLanguageCodes.contains(langCode)

        // Non-Latin scripts (Bengali, Hindi, Arabic, Chinese, Japanese, Korean, Russian)
        // REQUIRE distil-large-v3 for native script output.
        // Smaller models will always romanize these languages.
        if isNonLatin {
            return .distilLargeV3
        }

        if let raw = userDefaults.string(forKey: preferenceKey),
           let model = WhisperModelSize(rawValue: raw) {
            
            // Auto-upgrade if user has a .en model selected but their language is non-English
            if model.rawValue.hasSuffix(".en") && isNonEnglish {
                return model == .tinyEn ? .base : .small
            }
            return model
        }

        let recommended = HardwareInfo.current.recommendedWhisperModel
        // Auto-upgrade recommendation if needed
        if recommended.rawValue.hasSuffix(".en") && isNonEnglish {
            return recommended == .tinyEn ? .base : .small
        }
        return recommended
    }

    /// Settings can request an immediate model reload without going through
    /// `resolvedModel()`. Keep that shortcut from accidentally reloading an
    /// English-only model after the user opted into Auto-detect.
    static func compatibleModel(
        _ requested: WhisperModelSize,
        userDefaults: UserDefaults = .standard
    ) -> WhisperModelSize {
        currentLanguageCode(userDefaults: userDefaults) == automaticLanguageCode
            && requested.rawValue.hasSuffix(".en")
            ? .base
            : requested
    }
}
