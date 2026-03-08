import Foundation

// MARK: - WhisperModelResolver

enum WhisperModelResolver {
    static let preferenceKey = "selectedWhisper"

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
    static func currentLanguageCode(userDefaults: UserDefaults = .standard) -> String {
        let savedAudioLang = userDefaults.string(forKey: "onboardingMeetingAudioLanguage") ?? "English"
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
}
