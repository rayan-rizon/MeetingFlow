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
            return selected.runsOnDevice ? .soniox : selected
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

    /// The engine to point someone at when their current one can't stream a
    /// language. Named in one place so the wording can change in one place when
    /// engine names leave the UI.
    static func suggestedEngine(replacing engine: TranscriptionEngine) -> TranscriptionEngine {
        engine == .appleDictation ? .whisper : .soniox
    }

    /// `code` is a `SupportedLanguage` code or `auto`.
    static func level(
        for engine: TranscriptionEngine,
        languageCode code: String,
        hasAppleLocale: (String) -> Bool = { AppleSpeechEngine.bestLocale(for: $0) != nil }
    ) -> Level {
        let isAuto = code == WhisperModelResolver.automaticLanguageCode
        let name = SupportedLanguage.all.first { $0.code == code }?.displayName ?? code
        let better = suggestedEngine(replacing: engine).shortName

        switch engine {
        case .soniox:
            return .supported

        case .nova3, .deepgramFlux:
            if isAuto {
                return .supportedWithNote("Auto-detect follows 10 of the 20 languages with this setting. Choose \(better) to follow all of them.")
            }
            return deepgramLiveLanguages.contains(code)
                ? .supported
                : .unsupported("\(name) isn't available with this setting. Choose \(better) as the speech engine to use it.")

        case .whisper:
            if isAuto { return .supported }
            return WhisperModelResolver.nonLatinLanguageCodes.contains(code)
                ? .supportedWithNote("\(name) uses the larger on-device model, so it's slower and uses more memory.")
                : .supported

        case .appleDictation:
            if isAuto {
                return .unsupported("This setting stays on one language and can't follow a change. Pick a specific language, or choose \(better).")
            }
            return hasAppleLocale(code)
                ? .supported
                : .unsupported("\(name) isn't installed on this Mac's dictation. Choose \(better) to use it.")
        }
    }

    /// The row title for a language in the picker: unsupported rows say what
    /// to choose instead, so the grayed-out row explains itself.
    static func pickerTitle(
        _ displayName: String,
        level: Level,
        engine: TranscriptionEngine
    ) -> String {
        level.isSupported
            ? displayName
            : "\(displayName) · needs \(suggestedEngine(replacing: engine).shortName)"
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
            message = supportedMessage(for: engine, name: name, isAuto: code == WhisperModelResolver.automaticLanguageCode)
        case .supportedWithNote(let note):
            message = note
        case .unsupported(let reason):
            message = reason
        }
        return Summary(engine: engine, level: level, message: message)
    }

    private static func supportedMessage(for engine: TranscriptionEngine, name: String, isAuto: Bool) -> String {
        switch engine {
        case .soniox:
            return isAuto
                ? "Auto-detect follows every language on this list."
                : "Live captions work in \(name), and in every other language on this list."
        case .nova3, .deepgramFlux:
            return "Live captions work in \(name). Grayed-out languages need \(suggestedEngine(replacing: engine).shortName)."
        case .whisper:
            return isAuto
                ? "Auto-detect works on this Mac."
                : "Live captions work in \(name), processed on this Mac."
        case .appleDictation:
            return "Live captions work in \(name) with the macOS recognizer."
        }
    }
}

extension TranscriptionEngine {
    /// Short name for the one place a suggestion has to name an engine.
    var shortName: String {
        switch self {
        case .whisper: return "Local Whisper"
        case .appleDictation: return "Apple Dictation"
        case .nova3: return "Nova-3"
        case .deepgramFlux: return "Flux"
        case .soniox: return "Soniox"
        }
    }
}

// MARK: - Answer language support

/// Languages the AI writes answers in. Every language Meeting Flow lists is
/// supported, so the picker has nothing to gray out; the caption only says how
/// a question in another language is handled.
enum AnswerLanguageSupport {

    static func caption(outputLanguageName: String) -> String {
        "Answers are written in \(outputLanguageName)."
            + " If someone asks in another language, the answer follows it."
    }
}
