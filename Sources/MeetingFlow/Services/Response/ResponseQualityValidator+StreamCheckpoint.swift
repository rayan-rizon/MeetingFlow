import Foundation
import NaturalLanguage
#if canImport(MeetingFlowCore)
import MeetingFlowCore
#endif

extension ResponseQualityValidator {
    /// Lightweight checkpoint called during streaming to detect degenerate output early.
    public static func streamCheckpoint(
        _ partialText: String,
        question: String,
        expectedLanguage: String?
    ) -> StreamHealth {
        #if canImport(MeetingFlowCore)
        let detectedLanguage = detectDominantPartialLanguage(partialText, expectedLanguage: expectedLanguage)
        return MeetingFlowCore.qualityStreamCheckpoint(
            partialText: partialText,
            question: question,
            expectedLanguage: expectedLanguage,
            detectedPartialLanguage: detectedLanguage
        ).toSwift()
        #else
        return streamCheckpointNative(partialText, question: question, expectedLanguage: expectedLanguage)
        #endif
    }

    static func streamCheckpointNative(
        _ partialText: String,
        question: String,
        expectedLanguage: String?
    ) -> StreamHealth {
        let length = partialText.count
        guard length >= 100 else { return .healthy }

        let repetitionHealth = checkpointRepetition(partialText, length: length)
        if repetitionHealth != .healthy {
            return repetitionHealth
        }
        if hasPartialLanguageMismatch(partialText, expectedLanguage: expectedLanguage) {
            return .degenerate
        }
        if length >= 150 && hasNoQuestionGrounding(partialText, question: question) {
            return .warning
        }

        return .healthy
    }

    private static func detectDominantPartialLanguage(_ partialText: String, expectedLanguage: String?) -> String? {
        guard let expected = expectedLanguage, !expected.isEmpty, expected != "en" else {
            return nil
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(partialText.prefix(300)))
        return recognizer.dominantLanguage?.rawValue
    }

    private static func checkpointRepetition(_ partialText: String, length: Int) -> StreamHealth {
        let threshold = AppConfig.streamRepetitionThreshold
        let windowSize = 50
        let windows = trailingWindows(in: partialText, windowSize: windowSize, count: 3)
        guard windows.count >= 2 else { return .healthy }

        let similarity = jaccardCharSimilarity(windows[1], windows[0])
        guard similarity > threshold else { return .healthy }

        if length >= 150,
           windows.count >= 3,
           jaccardCharSimilarity(windows[2], windows[0]) > threshold {
            return .degenerate
        }
        return .warning
    }

    private static func trailingWindows(in text: String, windowSize: Int, count: Int) -> [String] {
        var windows: [String] = []
        var endIndex = text.endIndex

        while windows.count < count && endIndex > text.startIndex {
            let startIndex = text.index(endIndex, offsetBy: -windowSize, limitedBy: text.startIndex) ?? text.startIndex
            let window = String(text[startIndex..<endIndex])
            if !window.isEmpty {
                windows.append(window)
            }
            endIndex = startIndex
        }

        return windows
    }

    private static func hasPartialLanguageMismatch(_ partialText: String, expectedLanguage: String?) -> Bool {
        guard let expected = expectedLanguage, !expected.isEmpty, expected != "en" else {
            return false
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(partialText.prefix(300)))
        guard let detected = recognizer.dominantLanguage else { return false }

        let detectedCode = detected.rawValue.prefix(2).lowercased()
        let expectedCode = expected.prefix(2).lowercased()
        return detectedCode != expectedCode
    }

    private static func hasNoQuestionGrounding(_ partialText: String, question: String) -> Bool {
        let questionWords = Set(
            question.lowercased()
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
                .filter { $0.count > 3 }
        )
        guard questionWords.count >= 3 else { return false }

        let responseLower = partialText.lowercased()
        return questionWords.filter { responseLower.contains($0) }.isEmpty
    }

    private static func jaccardCharSimilarity(_ a: String, _ b: String) -> Double {
        let aChars = Set(a.lowercased())
        let bChars = Set(b.lowercased())
        guard !aChars.isEmpty || !bChars.isEmpty else { return 0 }
        let intersection = aChars.intersection(bChars).count
        let union = aChars.union(bChars).count
        guard union > 0 else { return 0 }
        return Double(intersection) / Double(union)
    }
}
