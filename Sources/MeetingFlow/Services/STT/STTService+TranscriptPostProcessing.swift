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

    /// Whether a microphone final that Whisper rejected as non-speech may keep
    /// the live caption's words instead.
    ///
    /// Whisper holds short finals to a stricter confidence floor than live
    /// captions, so a real one-word reply in a noisy room ("Friday.", "Yes.")
    /// was shown live and then dropped: first stuck on the live row, then
    /// vanishing, never committed (live test, 2026-10-29). The floor exists for
    /// phantom words over steady noise, and the audio tells the two apart: a
    /// spoken word stands well clear of the level around it, while noise is
    /// flat.
    ///
    /// This is Whisper's own silence rule (drop only when no-speech is likely
    /// AND log-prob is low), with the audio standing in for the no-speech
    /// probability WhisperKit never computes. So it holds for a hypothesis of
    /// any length: the live caption already passed the -1.0 floor, and a
    /// clear voice says the final's doubt is about the words, not the speech.
    nonisolated static func rejectedFinalMayKeepHypothesis(
        hypothesis: String?,
        samples: [Float]
    ) -> Bool {
        guard let hypothesis, !hypothesis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return audioHasVoicedPeak(samples)
    }

    /// Whether a Whisper stock phrase ("Thank you.", "Thanks.", "Bye.") on the
    /// microphone is the candidate saying it, not the decoder filling silence.
    ///
    /// The filter is for text invented over near silence, room noise or the
    /// tail of loudspeaker bleed. It also dropped every real "Thank you." the
    /// candidate said, the commonest way to end an answer or a call (replay,
    /// 2026-10-29: "Thank you.", "Bye." and "Thanks." all vanished in a quiet
    /// room). A clear voice while the other side was silent is the candidate.
    nonisolated static func micStockPhraseIsSpoken(samples: [Float], couldBeSpeakerBleed: Bool) -> Bool {
        !couldBeSpeakerBleed && audioHasVoicedPeak(samples)
    }

    /// The loudest 0.1s of `samples` is at least `voicedPeakRatio` times its
    /// quiet level, and above the voice detector's floor. Measured in short
    /// windows: a one-syllable reply averaged over a 0.3s chunk blurred into
    /// the noise around it. Steady noise varies by 5–15% window to window.
    ///
    /// The quiet level is the 10th percentile, not the median: in a quiet room
    /// a short segment is mostly voice, so its median *is* the voice and real
    /// four-word replies were still dropped (live test, 2026-10-29). The
    /// quietest windows are the room in both cases: near silence in a quiet
    /// room, the noise itself in a loud one.
    nonisolated static func audioHasVoicedPeak(_ samples: [Float]) -> Bool {
        let frame = Int(AppConfig.audioSampleRate * 0.1)
        guard frame > 0, samples.count >= frame * 6 else { return false }
        let levels: [Float] = stride(from: 0, to: samples.count - frame + 1, by: frame).map { start in
            let slice = samples[start..<(start + frame)]
            return (slice.reduce(0) { $0 + $1 * $1 } / Float(frame)).squareRoot()
        }
        let sorted = levels.sorted()
        let quiet = sorted[sorted.count / 10]
        let peak = sorted[sorted.count - 1]
        return peak >= AppConfig.vadThreshold && peak >= quiet * voicedPeakRatio
    }

    nonisolated static let voicedPeakRatio: Float = 2.5

    func processedTranscriptionText(from envelope: TranscriptionEnvelope, keepsStockPhrase: Bool = false) -> String? {
        let userLangCode = WhisperModelResolver.currentLanguageCode()
        let processedText = userLangCode == "en"
            ? postProcessTranscript(envelope.asResult.normalized)
            : envelope.asResult.normalized.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !processedText.isEmpty else { return nil }
        guard !isBlockedWhisperHallucination(processedText, userLangCode: userLangCode) else { return nil }
        if envelope.engine == .whisper, !keepsStockPhrase, Self.isWhisperStockPhrase(processedText) {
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
            ?? TranscriptionRoutingMode.defaultMode.rawValue
        return TranscriptionRoutingMode(rawValue: raw) ?? TranscriptionRoutingMode.defaultMode
    }

    private func selectedTranscriptionEngine() -> TranscriptionEngine {
        let raw = UserDefaults.standard.string(forKey: "transcriptionEngine")
            ?? TranscriptionEngine.defaultEngine.rawValue
        return TranscriptionEngine(rawValue: raw) ?? TranscriptionEngine.defaultEngine
    }

    func logCommittedTurn(_ conversationTurn: ConversationTurn, source: AudioSource) {
        let speakerName = conversationTurn.speaker == .interviewer ? "SPEAKER" : "CANDIDATE"
        let srcName = source == .microphone ? "🎤" : "🔊"
        AppLogger.stt.info("📢 \(srcName) COMMITTED Turn: \(conversationTurn.text.count, privacy: .public) chars speaker=\(speakerName, privacy: .public)")
    }
}
