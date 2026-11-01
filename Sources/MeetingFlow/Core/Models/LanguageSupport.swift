import Foundation

// MARK: - Effective engine

extension TranscriptionRoutingMode {
    /// The engine a meeting actually runs for a routing mode and the engine the
    /// user picked. One definition, shared by the transcription service and by
    /// Settings, so what Settings says about language support is about the
    /// engine that will really be used.
    ///
    /// Local Privacy promises the audio stays on this Mac. Apple Dictation keeps
    /// that promise only where an on-device model exists, so elsewhere the
    /// meeting runs on Whisper rather than failing (or reaching Apple's servers).
    static func liveEngine(
        routing: TranscriptionRoutingMode,
        selected: TranscriptionEngine,
        languageCode: @autoclosure () -> String = WhisperModelResolver.currentLanguageCode(),
        hasOnDeviceApple: (String) -> Bool = { AppleSpeechEngine.hasOnDeviceRecognizer(for: $0) }
    ) -> TranscriptionEngine {
        switch routing {
        case .smartSaver:
            return .soniox
        case .cloudQuality:
            return selected.runsOnDevice ? .soniox : selected
        case .localPrivacy:
            guard selected.runsOnDevice else { return .whisper }
            if selected == .appleDictation, !hasOnDeviceApple(languageCode()) { return .whisper }
            return selected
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

    /// AssemblyAI Universal-3.6 Pro Realtime, restricted to the picker's
    /// languages (assemblyai.com/docs/streaming, checked 2026-11-01). Bengali,
    /// Polish and Simplified Chinese are not on its list; the relay moves such
    /// a lane to Soniox, and Settings says so.
    static let assemblyAILiveLanguages: Set<String> = [
        "en", "es", "fr", "de", "ja", "zh", "hi", "pt", "ar", "ko",
        "it", "nl", "ru", "tr", "sv", "da", "no", "fi"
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
        hasAppleLocale: (String) -> Bool = { AppleSpeechEngine.hasOnDeviceRecognizer(for: $0) }
    ) -> Level {
        let isAuto = code == WhisperModelResolver.automaticLanguageCode
        let name = SupportedLanguage.all.first { $0.code == code }?.displayName ?? code
        let better = suggestedEngine(replacing: engine).shortName

        switch engine {
        case .soniox:
            return .supported

        case .assemblyAIEnglish:
            // English only: the model has no language setting and mishears others.
            if code == "en" { return .supported }
            return .unsupported("\(isAuto ? "Auto-detect" : name) isn't available with this setting. Choose \(better) as the speech engine to use it.")

        case .assemblyAI:
            if isAuto { return .supported }
            return assemblyAILiveLanguages.contains(code)
                ? .supported
                : .unsupported("\(name) isn't available with this setting. Choose \(better) as the speech engine to use it.")

        case .nova3, .deepgramFlux:
            if isAuto {
                return .supportedWithNote("Auto-detect follows 10 of the 20 languages with this setting. Choose \(better) to follow all of them.")
            }
            // Nova-3 streams the ten multilingual languages on `multi` and pins
            // every other picker language to its own monolingual model (the
            // relay's `nova-language.ts`); Flux has no such fallback.
            let pinned = engine == .nova3 && SupportedLanguage.all.contains { $0.code == code }
            return deepgramLiveLanguages.contains(code) || pinned
                ? .supported
                : .unsupported("\(name) isn't available with this setting. Choose \(better) as the speech engine to use it.")

        case .whisper:
            if isAuto { return .supported }
            if WhisperEngine.lowAccuracyLanguages.contains(code) {
                return .supportedWithNote("\(name) is less accurate on this Mac than with Cloud Quality.")
            }
            if WhisperModelResolver.nonLatinLanguageCodes.contains(code) {
                return .supportedWithNote("\(name) uses the larger on-device model, so it's slower and uses more memory.")
            }
            return code == "en"
                ? .supported
                : .supportedWithNote("\(name) uses at least the Small on-device model for accuracy, so it may download once.")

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

    // MARK: Per routing mode

    /// The engines that carry each audio lane for a routing mode. Smart Saver is
    /// the one mode that splits them: the other side streams through Soniox
    /// while your own voice is transcribed on this Mac by Whisper, so a language
    /// has to work on both. Judging it by Soniox alone told Bengali users
    /// everything was supported while their microphone ran on local Whisper.
    static func lanes(
        routing: TranscriptionRoutingMode,
        selected: TranscriptionEngine,
        languageCode: String,
        hasAppleLocale: (String) -> Bool = { AppleSpeechEngine.hasOnDeviceRecognizer(for: $0) }
    ) -> (microphone: TranscriptionEngine, speaker: TranscriptionEngine) {
        if routing == .smartSaver { return (.whisper, .soniox) }
        let engine = TranscriptionRoutingMode.liveEngine(
            routing: routing,
            selected: selected,
            languageCode: languageCode,
            hasOnDeviceApple: hasAppleLocale
        )
        return (engine, engine)
    }

    /// The lane engines that are different, so a mode with one engine is judged
    /// once and Smart Saver is judged on both.
    private static func distinctEngines(
        routing: TranscriptionRoutingMode,
        selected: TranscriptionEngine,
        languageCode: String,
        hasAppleLocale: (String) -> Bool
    ) -> [TranscriptionEngine] {
        let pair = lanes(routing: routing, selected: selected, languageCode: languageCode, hasAppleLocale: hasAppleLocale)
        return pair.microphone == pair.speaker ? [pair.speaker] : [pair.microphone, pair.speaker]
    }

    /// The engine a picker row should name when it is not available: the lane
    /// that cannot handle the language, else the one that carries a caveat.
    static func blockingEngine(
        routing: TranscriptionRoutingMode,
        selected: TranscriptionEngine,
        languageCode: String,
        hasAppleLocale: (String) -> Bool = { AppleSpeechEngine.hasOnDeviceRecognizer(for: $0) }
    ) -> TranscriptionEngine {
        let engines = distinctEngines(routing: routing, selected: selected, languageCode: languageCode, hasAppleLocale: hasAppleLocale)
        return engines.first { !level(for: $0, languageCode: languageCode, hasAppleLocale: hasAppleLocale).isSupported }
            ?? engines[0]
    }

    /// One verdict for the whole meeting: unsupported if any lane cannot do it,
    /// else the first caveat, else supported.
    static func level(
        routing: TranscriptionRoutingMode,
        selected: TranscriptionEngine,
        languageCode: String,
        hasAppleLocale: (String) -> Bool = { AppleSpeechEngine.hasOnDeviceRecognizer(for: $0) }
    ) -> Level {
        summary(routing: routing, selected: selected, languageCode: languageCode, hasAppleLocale: hasAppleLocale).level
    }

    /// What a grayed-out row tells the user to switch to: a setting, not an
    /// engine, when the problem is that everything runs on this Mac.
    static func pickerSuggestion(
        routing: TranscriptionRoutingMode,
        selected: TranscriptionEngine,
        languageCode: String,
        hasAppleLocale: (String) -> Bool = { AppleSpeechEngine.hasOnDeviceRecognizer(for: $0) }
    ) -> String {
        if routing == .localPrivacy { return "Cloud Quality" }
        let blocking = blockingEngine(routing: routing, selected: selected, languageCode: languageCode, hasAppleLocale: hasAppleLocale)
        return suggestedEngine(replacing: blocking).shortName
    }

    static func pickerTitle(_ displayName: String, level: Level, needs suggestion: String) -> String {
        level.isSupported ? displayName : "\(displayName) · needs \(suggestion)"
    }

    static func summary(
        routing: TranscriptionRoutingMode,
        selected: TranscriptionEngine,
        languageCode code: String,
        hasAppleLocale: (String) -> Bool = { AppleSpeechEngine.hasOnDeviceRecognizer(for: $0) }
    ) -> Summary {
        let engines = distinctEngines(routing: routing, selected: selected, languageCode: code, hasAppleLocale: hasAppleLocale)
        let summaries = engines.map { summary(for: $0, languageCode: code, hasAppleLocale: hasAppleLocale) }

        // Everything stays on this Mac in Local Privacy, so a language Whisper
        // cannot transcribe accurately has no accurate option here at all.
        if routing == .localPrivacy, engines.contains(.whisper), WhisperEngine.lowAccuracyLanguages.contains(code) {
            let name = SupportedLanguage.all.first { $0.code == code }?.displayName ?? code
            let appleNote = selected == .appleDictation && engines == [.whisper] && !hasAppleLocale(code)
                ? "Apple Dictation has no \(name). " : ""
            let message = "\(appleNote)\(name) isn't accurate on this Mac. Use Cloud Quality for accurate \(name)."
            return Summary(engine: .whisper, level: .unsupported(message), message: message)
        }

        // Apple Dictation without an on-device model for this language: the
        // meeting runs on Whisper instead, and the picker says so.
        if routing == .localPrivacy, selected == .appleDictation, engines == [.whisper],
           let whisper = summaries.first {
            let name = SupportedLanguage.all.first { $0.code == code }?.displayName ?? "This language"
            let level: Level = whisper.level.isSupported ? .supportedWithNote(whisper.message) : whisper.level
            return Summary(
                engine: .whisper,
                level: level,
                message: "Apple Dictation has no on-device model for \(name), so this meeting uses Local Whisper on this Mac."
                    + (whisper.level == .supported ? "" : " " + whisper.message)
            )
        }

        if let blocked = summaries.first(where: { !$0.level.isSupported }) { return blocked }
        if routing == .smartSaver {
            // Your own voice is the lane with the caveat; say so plainly.
            let mic = summaries[0]
            if case .supportedWithNote(let note) = mic.level {
                let message = "Your voice runs on this Mac. " + note
                return Summary(engine: .whisper, level: .supportedWithNote(message), message: message)
            }
            let name = code == WhisperModelResolver.automaticLanguageCode
                ? "any language"
                : (SupportedLanguage.all.first { $0.code == code }?.displayName ?? code)
            return Summary(
                engine: .soniox,
                level: .supported,
                message: code == WhisperModelResolver.automaticLanguageCode
                    ? "Auto-detect follows every language on this list."
                    : "Live captions work in \(name), and in every other language on this list."
            )
        }
        return summaries.first(where: { if case .supportedWithNote = $0.level { return true } else { return false } })
            ?? summaries[0]
    }

    static func summary(
        for engine: TranscriptionEngine,
        languageCode code: String,
        hasAppleLocale: (String) -> Bool = { AppleSpeechEngine.hasOnDeviceRecognizer(for: $0) }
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
        case .assemblyAIEnglish:
            return "Live captions work in English. Every other language needs \(suggestedEngine(replacing: engine).shortName)."
        case .assemblyAI:
            return isAuto
                ? "Auto-detect follows the languages this setting supports."
                : "Live captions work in \(name). Grayed-out languages need \(suggestedEngine(replacing: engine).shortName)."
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
        case .assemblyAI: return "AssemblyAI Pro"
        case .assemblyAIEnglish: return "AssemblyAI English"
        }
    }
}

// MARK: - Answer language support

/// Languages the AI writes answers in. Every language Meeting Flow lists is
/// supported, so the picker has nothing to gray out; the caption only says how
/// a question in another language is handled.
enum AnswerLanguageSupport {

    static func caption(outputLanguageName: String, followsQuestion: Bool = false) -> String {
        followsQuestion
            ? "Answers are written in \(outputLanguageName), or in the language of the question when it differs."
            : "Answers are always written in \(outputLanguageName)."
    }
}
