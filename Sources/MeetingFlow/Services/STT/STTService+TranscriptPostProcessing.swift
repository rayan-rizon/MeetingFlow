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
        return processedText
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
        switch currentTranscriptionRoutingMode() {
        case .smartSaver:
            return .soniox
        case .cloudQuality:
            let selected = selectedTranscriptionEngine()
            return selected.runsOnDevice ? .nova3 : selected
        case .localPrivacy:
            let selected = selectedTranscriptionEngine()
            return selected.runsOnDevice ? selected : .whisper
        }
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
