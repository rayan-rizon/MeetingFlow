import Foundation

// MARK: - WhisperModelResolver

enum WhisperModelResolver {
    static let preferenceKey = "selectedWhisper"
    /// Stored UI value for a meeting where speakers may change languages.
    static let automaticLanguageCode = "auto"
    static let automaticLanguageDisplayName = "Auto-detect"

    /// Languages that prefer the larger multilingual model for accuracy.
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
        let preferred = userDefaults.string(forKey: preferenceKey).flatMap(WhisperModelSize.init(rawValue:))
            ?? HardwareInfo.current.recommendedWhisperModel
        return model(preferred, forLanguage: currentLanguageCode(userDefaults: userDefaults))
    }

    /// The model a meeting in `languageCode` actually runs, given the one the
    /// user prefers.
    ///
    /// English keeps the preference. Non-Latin scripts need the multilingual
    /// Large v3 Turbo. Every other language — and Auto-detect, which must
    /// identify the language first — needs at least Small: `base` turned a
    /// spoken Spanish question into "Call us law differential on Trigon
    /// processor" (2026-10-23), and the `.en` models cannot transcribe it at
    /// all. Intel Macs stay on `base`; Small is too slow there on the CPU.
    static func model(
        _ preferred: WhisperModelSize,
        forLanguage languageCode: String,
        computeTier: HardwareInfo.ComputeTier = HardwareInfo.current.computeTier
    ) -> WhisperModelSize {
        if languageCode == "en" { return preferred }
        if nonLatinLanguageCodes.contains(languageCode) { return .distilLargeV3 }
        if preferred == .small || preferred == .distilLargeV3 { return preferred }
        return computeTier == .low ? .base : .small
    }

    /// Settings can request an immediate model reload without going through
    /// `resolvedModel()`. It follows the same language rule, so picking a
    /// model never loads one the meeting language cannot use.
    static func compatibleModel(
        _ requested: WhisperModelSize,
        userDefaults: UserDefaults = .standard
    ) -> WhisperModelSize {
        model(requested, forLanguage: currentLanguageCode(userDefaults: userDefaults))
    }
}
