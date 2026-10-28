import Foundation
import MeetingFlowCore   // Shared Rust core — transcript post-processing

extension STTService {
    /// Prefer the provider's final text, but retain a same-segment live
    /// hypothesis when a recognizer returns an empty final.
    nonisolated static func resolvedFinalTranscriptText(
        finalText: String,
        fallbackText: String?
    ) -> String {
        let final = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !final.isEmpty { return final }
        return fallbackText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func processedTranscriptionText(from envelope: TranscriptionEnvelope) -> String? {
        let userLangCode = WhisperModelResolver.currentLanguageCode()
        let processedText = userLangCode == "en"
            ? postProcessTranscript(envelope.asResult.normalized)
            : envelope.asResult.normalized.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !processedText.isEmpty else { return nil }
        guard !isBlockedWhisperHallucination(processedText, userLangCode: userLangCode) else { return nil }
        if envelope.engine == .whisper, Self.isWhisperStockPhrase(processedText) {
            AppLogger.stt.info("🚫 Filtered Whisper stock phrase (\(processedText.count, privacy: .public) chars)")
            return nil
        }
        // Every engine, streaming or batch: the free stand-in for provider
        // keyterms (STTVocabulary).
        return STTVocabulary.correct(processedText)
    }

    /// Lines the on-device Whisper model writes from the tail of speaker bleed or
    /// room noise, in any meeting language. The shared blocklist above runs only
    /// for English meetings, and lacks plain "Thank you." — which the large model
    /// committed as an extra "speaker" turn after Korean and Bangla questions
    /// played through the speakers ("Gracias.", "Let's see." likewise, as the
    /// candidate). None of these ever needs an answer, so dropping a real one
    /// costs nothing.
    nonisolated static let whisperStockPhrases: Set<String> = [
        "thank you", "thank you very much", "thank you so much", "thanks", "thanks a lot",
        "thank you for watching", "thanks for watching", "lets see", "bye", "bye bye", "see you",
        "gracias", "muchas gracias", "merci", "merci beaucoup", "danke", "danke schön", "vielen dank",
        "obrigado", "obrigada", "grazie", "grazie mille", "dank je", "dank je wel", "dank u",
        "teşekkürler", "teşekkür ederim", "dziękuję", "tack", "tack så mycket", "tak", "takk", "kiitos",
        "спасибо", "спасибо за просмотр", "شكرا", "شكرا لكم", "धन्यवाद", "ধন্যবাদ",
        "谢谢", "謝謝", "谢谢观看", "謝謝觀看", "ありがとう", "ありがとうございました", "ご視聴ありがとうございました",
        "감사합니다", "시청해주셔서 감사합니다",
    ]

    nonisolated static func isWhisperStockPhrase(_ text: String) -> Bool {
        let normalized = text.lowercased()
            .replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "'", with: "")
            .components(separatedBy: CharacterSet.letters.union(.whitespaces).union(.nonBaseCharacters).inverted)
            .joined()
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return whisperStockPhrases.contains(normalized)
    }

    // Hallucination filtering, lexicon casing, and technical-term detection
    // live in the shared Rust core (transcript_post_processing.rs).

    private func isBlockedWhisperHallucination(_ text: String, userLangCode: String) -> Bool {
        let blocked = MeetingFlowCore.isBlockedWhisperHallucination(
            text: text,
            userLangCode: userLangCode
        )
        if blocked {
            AppLogger.stt.info("🚫 Filtered Whisper hallucination (\(text.count, privacy: .public) chars)")
        }
        return blocked
    }

    func likelyTechnicalTranscript(_ text: String) -> Bool {
        let analysis = QuestionClassifier.shared.analyze(text)
        if isTechnicalQuestionCategory(analysis.category) {
            return true
        }
        return MeetingFlowCore.transcriptMentionsTechnicalTerms(text: text)
    }

    private func isTechnicalQuestionCategory(_ category: QuestionCategory) -> Bool {
        category == .technical || category == .systemDesign || category == .caseStudy
    }

    func postProcessTranscript(_ text: String) -> String {
        MeetingFlowCore.postProcessTranscript(
            text: text,
            profile: ProfileManager.shared.activeProfile.toRust()
        )
    }

    func currentTranscriptionEngine() -> TranscriptionEngine {
        TranscriptionRoutingMode.liveEngine(
            routing: currentTranscriptionRoutingMode(),
            selected: selectedTranscriptionEngine()
        )
    }

    func currentTranscriptionEngine(for source: AudioSource) -> TranscriptionEngine {
        switch currentTranscriptionRoutingMode() {
        case .smartSaver:
            return source == .microphone ? .whisper : .soniox
        case .cloudQuality, .localPrivacy:
            return currentTranscriptionEngine()
        }
    }

    func currentTranscriptionRoutingMode() -> TranscriptionRoutingMode {
        let raw = UserDefaults.standard.string(forKey: "transcriptionRoutingMode")
            ?? TranscriptionRoutingMode.smartSaver.rawValue
        return TranscriptionRoutingMode(rawValue: raw) ?? .smartSaver
    }

    private func selectedTranscriptionEngine() -> TranscriptionEngine {
        let raw = UserDefaults.standard.string(forKey: "transcriptionEngine")
            ?? TranscriptionEngine.whisper.rawValue
        return TranscriptionEngine(rawValue: raw) ?? .whisper
    }

    func logCommittedTurn(_ conversationTurn: ConversationTurn, source: AudioSource) {
        let speakerName = conversationTurn.speaker == .interviewer ? "SPEAKER" : "CANDIDATE"
        let srcName = source == .microphone ? "🎤" : "🔊"
        AppLogger.stt.info("📢 \(srcName) COMMITTED Turn: \(conversationTurn.text.count, privacy: .public) chars speaker=\(speakerName, privacy: .public)")
    }
}
