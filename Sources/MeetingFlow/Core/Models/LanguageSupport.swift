import Foundation

// MARK: - Effective engine

extension TranscriptionRoutingMode {
    /// The engine a meeting actually runs for a routing mode and the engine the
    /// user picked. One definition, shared by the transcription service and by
    /// Settings, so what Settings says about language support is about the
    /// engine that will really be used.
    static func liveEngine(
        routing: TranscriptionRoutingMode,
        selected: TranscriptionEngine
    ) -> TranscriptionEngine {
        switch routing {
        case .smartSaver:
            return .soniox
        case .cloudQuality:
            return selected.runsOnDevice ? .nova3 : selected
        case .localPrivacy:
            return selected.runsOnDevice ? selected : .whisper
        }
    }
}

// MARK: - Transcription language support

/// Which languages each transcription engine can handle, taken from the
/// providers' documentation (checked 2026-10-14) and not from guesswork.
///
/// Deepgram's streaming models (Nova-3 `multi` and Flux multilingual) cover ten
/// languages; Soniox covers sixty, which includes every language Meeting Flow
/// lists. Picking a language an engine does not stream used to fail silently
/// into slower fallback transcription.
enum TranscriptionLanguageSupport {

    /// Deepgram Nova-3 `language=multi` and `flux-general-multi`.
    static let deepgramLiveLanguages: Set<String> = [
        "en", "es", "fr", "de", "hi", "ru", "pt", "ja", "it", "nl"
    ]

    enum Level: Equatable {
        /// The engine transcribes this language as intended.
        case supported
        /// The engine works, with a caveat worth stating (heavier model, slower).
        case supportedWithNote(String)
        /// The engine does not handle this language well; say what to do.
        case unsupported(String)

        var isSupported: Bool {
            if case .unsupported = self { return false }
            return true
        }
    }

    struct Summary: Equatable {
        let engine: TranscriptionEngine
        let level: Level
        /// One sentence for Settings.
        let message: String
    }

    /// `code` is a `SupportedLanguage` code or `auto`.
    static func level(
        for engine: TranscriptionEngine,
        languageCode code: String,
        hasAppleLocale: (String) -> Bool = { AppleSpeechEngine.bestLocale(for: $0) != nil }
    ) -> Level {
        let isAuto = code == WhisperModelResolver.automaticLanguageCode
        let name = SupportedLanguage.all.first { $0.code == code }?.displayName ?? code

        switch engine {
        case .soniox:
            return .supported

        case .nova3, .deepgramFlux:
            if isAuto {
                return .supportedWithNote("Auto-detect on \(engine.shortName) works across 10 languages only.")
            }
            return deepgramLiveLanguages.contains(code)
                ? .supported
                : .unsupported("\(engine.shortName) can't stream \(name) live. Switch the engine to Soniox for live captions in \(name).")

        case .whisper:
            if isAuto { return .supported }
            return WhisperModelResolver.nonLatinLanguageCodes.contains(code)
                ? .supportedWithNote("\(name) uses the larger on-device model, so it's slower and uses more memory.")
                : .supported

        case .appleDictation:
            if isAuto {
                return .unsupported("Apple Dictation stays on one language and can't follow a change. Choose a specific language.")
            }
            return hasAppleLocale(code)
                ? .supported
                : .unsupported("Apple Dictation has no recognizer for \(name) on this Mac. Use Soniox or Whisper for this language.")
        }
    }

    static func summary(
        for engine: TranscriptionEngine,
        languageCode code: String,
        hasAppleLocale: (String) -> Bool = { AppleSpeechEngine.bestLocale(for: $0) != nil }
    ) -> Summary {
        let level = level(for: engine, languageCode: code, hasAppleLocale: hasAppleLocale)
        let name = code == WhisperModelResolver.automaticLanguageCode
            ? "any language"
            : (SupportedLanguage.all.first { $0.code == code }?.displayName ?? code)
        let message: String
        switch level {
        case .supported:
            message = "\(engine.shortName) transcribes \(name)\(engine.coverageSuffix)."
        case .supportedWithNote(let note):
            message = note
        case .unsupported(let reason):
            message = reason
        }
        return Summary(engine: engine, level: level, message: message)
    }
}

extension TranscriptionEngine {
    /// Short name for one-line captions.
    var shortName: String {
        switch self {
        case .whisper: return "On-device Whisper"
        case .appleDictation: return "Apple Dictation"
        case .nova3: return "Deepgram Nova-3"
        case .deepgramFlux: return "Deepgram Flux"
        case .soniox: return "Soniox"
        }
    }

    /// What the engine covers, appended to "X transcribes Y".
    var coverageSuffix: String {
        switch self {
        case .soniox: return " live, one of 60 supported languages"
        case .nova3, .deepgramFlux: return " live, one of 10 supported languages"
        case .whisper: return " on this Mac"
        case .appleDictation: return " with the macOS recognizer"
        }
    }
}

// MARK: - Answer language support

/// Languages the AI writes answers in. The answer model is one setting for the
/// whole app, so this names the model rather than rating each language.
enum AnswerLanguageSupport {

    static var primaryModelName: String { AppConfig.primaryGeminiModel.displayName }
    static var fallbackModelName: String { AppConfig.fallbackGeminiModel.displayName }

    /// Caption under the Output Language picker.
    static func caption(outputLanguageName: String) -> String {
        "\(primaryModelName) writes answers in \(outputLanguageName)"
            + " (\(fallbackModelName) only steps in if it is unavailable)."
            + " If a question is asked in another language, the answer follows it."
    }
}
