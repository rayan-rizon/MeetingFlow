import Foundation

extension STTService {
    func processedTranscriptionText(from envelope: TranscriptionEnvelope) -> String? {
        let userLangCode = WhisperModelResolver.currentLanguageCode()
        let processedText = userLangCode == "en"
            ? postProcessTranscript(envelope.asResult.normalized)
            : envelope.asResult.normalized.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !processedText.isEmpty else { return nil }
        guard !isBlockedWhisperHallucination(processedText, userLangCode: userLangCode) else { return nil }
        return processedText
    }

    private func isBlockedWhisperHallucination(_ text: String, userLangCode: String) -> Bool {
        guard userLangCode == "en" else { return false }

        let hallucinationBlocklist: Set<String> = [
            "thanks for watching", "thanks for listening",
            "please subscribe", "subtitles by", "subscribe",
            "the end", "silence",
            "thank you for watching", "see you next time",
            "like and subscribe", "music", "applause",
            "subtitles by the amara.org community"
        ]
        let stripped = text
            .lowercased()
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)

        if hallucinationBlocklist.contains(stripped) {
            AppLogger.stt.info("🚫 Filtered Whisper hallucination (\(text.count, privacy: .public) chars)")
            return true
        }

        return false
    }

    func likelyTechnicalTranscript(_ text: String) -> Bool {
        let analysis = QuestionClassifier.shared.analyze(text)
        let category = analysis.category
        if isTechnicalQuestionCategory(category) {
            return true
        }

        let lower = text.lowercased()
        let keywords = [
            "api", "sdk", "algorithm", "latency", "database", "swiftui",
            "whisper", "openai", "gemini", "screencapturekit", "xcode",
            "architecture", "microservice", "cache", "protocol"
        ]
        return keywords.contains(where: lower.contains)
    }

    private func isTechnicalQuestionCategory(_ category: QuestionCategory) -> Bool {
        category == .technical || category == .systemDesign || category == .caseStudy
    }

    func postProcessTranscript(_ text: String) -> String {
        var output = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !output.isEmpty else { return output }

        for (needle, replacement) in transcriptionLexicon().sorted(by: { $0.key.count > $1.key.count }) {
            let escaped = NSRegularExpression.escapedPattern(for: needle)
            let pattern = "(?i)\\b\(escaped)\\b"
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }

            let range = NSRange(output.startIndex..<output.endIndex, in: output)
            output = regex.stringByReplacingMatches(in: output, range: range, withTemplate: replacement)
        }

        return output
    }

    private func transcriptionLexicon() -> [String: String] {
        var lexicon: [String: String] = [
            "api": "API",
            "sdk": "SDK",
            "ui": "UI",
            "ux": "UX",
            "ios": "iOS",
            "ipados": "iPadOS",
            "macos": "macOS",
            "swift": "Swift",
            "swift ui": "SwiftUI",
            "swiftui": "SwiftUI",
            "uikit": "UIKit",
            "appkit": "AppKit",
            "open ai": "OpenAI",
            "openai": "OpenAI",
            "gpt": "GPT",
            "gemini": "Gemini",
            "whisper": "Whisper",
            "whisper kit": "WhisperKit",
            "whisperkit": "WhisperKit",
            "screen capture kit": "ScreenCaptureKit",
            "screencapturekit": "ScreenCaptureKit",
            "xcode": "Xcode",
            "json": "JSON",
            "http": "HTTP",
            "https": "HTTPS",
            "tcp": "TCP",
            "udp": "UDP",
            "grpc": "gRPC",
            "sql": "SQL",
            "aws": "AWS",
            "gcp": "GCP",
        ]

        let profile = ProfileManager.shared.activeProfile
        let profileTerms = [
            profile.companyName,
            profile.role,
            profile.industry,
            profile.profileName,
        ]

        for term in profileTerms where !term.isEmpty {
            lexicon[term.lowercased()] = term
        }

        for token in extractSpecialTerms(from: profile.extraContext + " " + profile.jobDescription + " " + profile.jobPostURL) {
            lexicon[token.lowercased()] = token
        }

        return lexicon
    }

    private func extractSpecialTerms(from text: String) -> Set<String> {
        let separators = CharacterSet.alphanumerics.inverted.subtracting(CharacterSet(charactersIn: "+#.-_/"))
        let tokens = text.components(separatedBy: separators)

        return Set(tokens.filter { token in
            guard token.count >= 2 else { return false }
            return token.contains(where: \.isUppercase) ||
                token.contains(where: \.isNumber) ||
                token.contains("+") ||
                token.contains("#")
        })
    }

    func shouldRequestCloudTranscription(samples: [Float], durationSeconds: Double) -> Bool {
        guard durationSeconds >= AppConfig.cloudMinAudioDurationSeconds else {
            AppLogger.stt.debug("⏭ Skipping cloud API — audio too short (\(String(format: "%.2f", durationSeconds))s < \(AppConfig.cloudMinAudioDurationSeconds)s)")
            return false
        }

        let audioRMS = Self.computeRMS(.init(samples: samples))
        guard audioRMS >= AppConfig.cloudMinRMSThreshold else {
            AppLogger.stt.debug("⏭ Skipping cloud API — low energy (RMS=\(String(format: "%.4f", audioRMS)))")
            return false
        }

        return true
    }

    func currentTranscriptionEngine() -> TranscriptionEngine {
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
