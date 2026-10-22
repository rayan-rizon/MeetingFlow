import Foundation

// MARK: - TranscriptionEnvelope

/// Internal adapter payload so routing logic does not depend on shared globals.
struct TranscriptionEnvelope: Sendable {
    let text: String
    let confidence: Float
    let detectedLanguage: String
    let engine: TranscriptionEngine
    let isFinal: Bool
    let failureReason: String?

    init(
        text: String,
        confidence: Float,
        detectedLanguage: String,
        engine: TranscriptionEngine,
        isFinal: Bool,
        failureReason: String? = nil
    ) {
        self.text = text
        self.confidence = confidence
        self.detectedLanguage = detectedLanguage
        self.engine = engine
        self.isFinal = isFinal
        self.failureReason = failureReason
    }

    /// `failureReason` of a pass whose recognizer judged the audio non-speech.
    static let rejectedAsNonSpeechReason = "rejected_as_non_speech"

    init(result: TranscriptionResult, engine: TranscriptionEngine, failureReason: String? = nil) {
        self.init(
            text: result.text,
            confidence: result.confidence,
            detectedLanguage: result.detectedLanguage,
            engine: engine,
            isFinal: result.isFinal,
            failureReason: failureReason ?? (result.rejectedAsNonSpeech ? Self.rejectedAsNonSpeechReason : nil)
        )
    }

    var wasRejectedAsNonSpeech: Bool {
        failureReason == Self.rejectedAsNonSpeechReason
    }

    var normalizedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isUsable: Bool {
        !normalizedText.isEmpty
    }

    var asResult: TranscriptionResult {
        TranscriptionResult(
            text: text,
            confidence: confidence,
            detectedLanguage: detectedLanguage,
            isFinal: isFinal
        )
    }
}
