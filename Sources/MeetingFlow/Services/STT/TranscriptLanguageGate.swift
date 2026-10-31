import Foundation

/// Keeps a transcription in the configured meeting language, using
/// ``TranscriptLanguagePolicy`` to decide and a second recognizer pass to
/// translate foreign speech. The pass is injected, so every outcome can be
/// tested without a model.
@MainActor
struct TranscriptLanguageGate {
    struct Request {
        let envelope: TranscriptionEnvelope
        let samples: [Float]
        let isFinal: Bool
        let source: AudioSource
        let origin: TranscriptLanguagePolicy.Origin
        /// A result for the same audio already decoded in the configured
        /// language, when one exists.
        let pinnedFallback: TranscriptionEnvelope?
        var allowsLocalTranslation = true
    }

    /// Re-runs the recognizer on the audio in translate mode.
    let translate: (_ samples: [Float], _ isFinal: Bool, _ source: AudioSource) async throws -> TranscriptionResult
    let configuredLanguage: () -> String

    init(
        translate: @escaping (_ samples: [Float], _ isFinal: Bool, _ source: AudioSource) async throws -> TranscriptionResult,
        configuredLanguage: (() -> String)? = nil
    ) {
        self.translate = translate
        self.configuredLanguage = configuredLanguage ?? { WhisperModelResolver.currentLanguageCode() }
    }

    /// - Returns: the envelope to use, or `nil` when the text must not be shown
    ///   at all and there is no usable alternative.
    func reconcile(_ request: Request) async -> TranscriptionEnvelope? {
        let envelope = request.envelope
        let configured = configuredLanguage()
        let decision = TranscriptLanguagePolicy.decide(.init(
            configuredLanguage: configured,
            resultLanguage: envelope.detectedLanguage,
            resultText: envelope.normalizedText,
            origin: request.origin,
            hasPinnedAlternative: request.pinnedFallback?.isUsable == true
        ))

        switch decision {
        case .accept:
            return envelope

        case .reject:
            AppLogger.stt.info(
                "🌐 Dropped off-language result (reported=\(envelope.detectedLanguage, privacy: .public), meeting=\(configured, privacy: .public))"
            )
            return request.pinnedFallback

        case .translate:
            // Translation is a second full recognizer pass. Finals are worth it;
            // a partial is superseded within a fraction of a second, so dropping
            // it costs nothing visible.
            guard request.isFinal, request.allowsLocalTranslation else { return request.pinnedFallback }

            AppLogger.stt.info(
                "🌐 Translating \(envelope.detectedLanguage, privacy: .public) speech into \(configured, privacy: .public)"
            )
            let translated = await translatedEnvelope(request)
            // A translation that itself comes back off-script is another
            // hallucination — do not launder it through.
            if let translated,
               !TranscriptLanguagePolicy.isScriptMismatch(
                   configuredLanguage: configured,
                   text: translated.normalizedText
               ) {
                return translated
            }
            return request.pinnedFallback
        }
    }

    /// Foreign speech rendered in the configured language, so it reaches the
    /// transcript and the AI prompt that way.
    private func translatedEnvelope(_ request: Request) async -> TranscriptionEnvelope? {
        do {
            let result = try await translate(request.samples, request.isFinal, request.source)
            let envelope = TranscriptionEnvelope(
                result: result,
                engine: .whisper,
                failureReason: "translated_from_\(request.envelope.detectedLanguage)"
            )
            return envelope.isUsable ? envelope : nil
        } catch {
            AppLogger.stt.warning("🌐 Translation pass failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
