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
    /// A Latin-script meeting rejects any mostly non-Latin text. A non-Latin
    /// meeting rejects text mostly in a *different* non-Latin script — the large
    /// local Whisper model wrote Bangla heard through the speakers in Devanagari
    /// ("आपी आज के बाचारे जाबो…"), which then also failed to match the speaker's
    /// Bengali transcript and stayed as a second copy. Latin text in a non-Latin
    /// meeting is still accepted: it is usually English said mid-sentence, and
    /// romanized output from the smaller models is readable.
    static func isScriptMismatch(configuredLanguage: String, text: String) -> Bool {
        let configured = normalize(configuredLanguage)
        guard !configured.isEmpty, configured != WhisperModelResolver.automaticLanguageCode else { return false }

        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return false }

        guard let expected = expectedScript[configured] else {
            let latin = letters.filter { $0.value < 0x0250 }  // Basic Latin + Latin Extended
            return Double(latin.count) / Double(letters.count) < minimumLatinRatio
        }
        let foreign = letters.filter { scalar in
            scalar.value >= 0x0250 && !expected.contains { $0.contains(scalar.value) }
        }
        return Double(foreign.count) / Double(letters.count) > 1 - minimumLatinRatio
    }

    /// Unicode blocks each non-Latin meeting language is written in.
    static let expectedScript: [String: [ClosedRange<UInt32>]] = [
        "bn": [0x0980...0x09FF],
        "hi": [0x0900...0x097F, 0xA8E0...0xA8FF],
        "ar": [0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF],
        "ru": [0x0400...0x052F],
        "ko": [0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF, 0x4E00...0x9FFF],
        "zh": [0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2A6DF],
        "ja": [0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF],
    ]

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
