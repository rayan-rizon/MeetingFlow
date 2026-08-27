import Foundation

// MARK: - TranscriptLanguagePolicy

/// Keeps the transcript in the language the meeting is configured for.
///
/// Two separate things break this, and they need different handling:
///
/// 1. **The cloud engines auto-detect.** A low-confidence local pass triggers a
///    cloud rescue, the cloud model transcribes whatever was actually spoken,
///    and its foreign-language text is adopted verbatim — into the transcript
///    and into the prompt sent to the AI.
///
/// 2. **Whisper hallucinates in another script.** On near-silence a multilingual
///    Whisper model emits stock phrases in Chinese, Japanese or Korean while
///    still reporting the language it was pinned to. The reported language code
///    therefore cannot gate this on its own — the script of the text itself is
///    the reliable signal.
enum TranscriptLanguagePolicy {

    enum Decision: Equatable {
        /// The result belongs in the transcript as-is.
        case accept
        /// Foreign speech that can be rendered in the configured language by
        /// re-running the recognizer in translate mode.
        case translate
        /// Do not show this text. Use the pinned alternative if one exists.
        case reject
    }

    /// Where the result came from, which decides how much to trust it.
    enum Origin: Equatable {
        /// A local pass that was explicitly pinned to the configured language.
        /// Foreign script from a pinned decoder is a hallucination, not speech.
        case pinnedLocal
        /// A cloud pass that detects the language from the audio. Foreign script
        /// here usually means someone genuinely spoke another language.
        case autoDetecting
    }

    struct Context: Equatable {
        /// Language the meeting is configured for, e.g. "en".
        let configuredLanguage: String
        /// Language the engine reports for this result.
        let resultLanguage: String
        /// The transcribed text, used for the script check.
        let resultText: String
        let origin: Origin
        /// Whether a same-audio result decoded in the configured language exists
        /// as a fallback.
        let hasPinnedAlternative: Bool

        init(
            configuredLanguage: String,
            resultLanguage: String,
            resultText: String,
            origin: Origin,
            hasPinnedAlternative: Bool
        ) {
            self.configuredLanguage = configuredLanguage
            self.resultLanguage = resultLanguage
            self.resultText = resultText
            self.origin = origin
            self.hasPinnedAlternative = hasPinnedAlternative
        }
    }

    /// Whisper's translate task only ever produces English, so translation is
    /// only an option for an English-configured meeting.
    static let translationTargetLanguage = "en"

    /// Languages in `SupportedLanguage` written in a non-Latin script.
    static let nonLatinScriptLanguages: Set<String> = ["zh", "ja", "ko", "ru", "ar", "hi", "bn"]

    /// Below this share of Latin letters, text in a Latin-script meeting is not
    /// the configured language — whatever the engine claims.
    static let minimumLatinRatio: Double = 0.5

    static func decide(_ context: Context) -> Decision {
        let configured = normalize(context.configuredLanguage)
        let reported = normalize(context.resultLanguage)

        // Auto-detect is an explicit user choice: preserve what was actually
        // said rather than trying to translate or force it back into English.
        // This is particularly important for live captions, where an invented
        // English approximation is worse than waiting for the real words.
        if configured == WhisperModelResolver.automaticLanguageCode {
            return .accept
        }

        // Script first: a pinned decoder that emits another script is wrong even
        // when it reports the right language code.
        if isScriptMismatch(configuredLanguage: configured, text: context.resultText) {
            switch context.origin {
            case .pinnedLocal:
                // We told it exactly which language to decode. Foreign script
                // back is the hallucination, so never show it.
                return .reject
            case .autoDetecting:
                return configured == translationTargetLanguage ? .translate : .reject
            }
        }

        // An engine that reports nothing tells us nothing — do not throw away a
        // usable transcript on missing metadata.
        guard !reported.isEmpty, !configured.isEmpty else { return .accept }
        guard reported != configured else { return .accept }

        if configured == translationTargetLanguage {
            return .translate
        }

        return context.hasPinnedAlternative ? .reject : .accept
    }

    /// True when `text` is written in a different script family than the
    /// configured language expects.
    ///
    /// Only the Latin-configured direction is enforced. The reverse (a
    /// non-Latin meeting receiving romanized output) is a known limitation of
    /// the smaller Whisper models that the cloud-rescue path already handles,
    /// and romanized text is still readable — dropping it would lose real
    /// speech.
    static func isScriptMismatch(configuredLanguage: String, text: String) -> Bool {
        let configured = normalize(configuredLanguage)
        guard !configured.isEmpty, !nonLatinScriptLanguages.contains(configured) else { return false }

        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return false }

        let latin = letters.filter { $0.value < 0x0250 }  // Basic Latin + Latin Extended
        let ratio = Double(latin.count) / Double(letters.count)
        return ratio < minimumLatinRatio
    }

    /// Normalizes locale-ish tags ("en-US", "EN_gb") to a bare language code.
    static func normalize(_ language: String) -> String {
        let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return "" }

        let separators = CharacterSet(charactersIn: "-_")
        let base = trimmed.components(separatedBy: separators).first ?? trimmed

        // Whisper reports some languages by English name rather than code.
        if base.count > 3, let matched = SupportedLanguage.all.first(where: {
            $0.displayName.lowercased() == base
        }) {
            return matched.code
        }

        return base
    }

    /// Flux accepts only its documented language codes. Preserve the explicit
    /// auto-detect choice, but never forward an arbitrary settings string as a
    /// provider URL parameter.
    static func fluxLanguageHint(_ language: String) -> String {
        let normalized = normalize(language)
        guard normalized != WhisperModelResolver.automaticLanguageCode else {
            return normalized
        }
        return SupportedLanguage.all.contains(where: { $0.code == normalized })
            ? normalized
            : WhisperModelResolver.automaticLanguageCode
    }
}
