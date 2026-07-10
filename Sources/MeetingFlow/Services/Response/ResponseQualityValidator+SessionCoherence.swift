import Foundation
#if canImport(MeetingFlowCore)
import MeetingFlowCore
#endif

extension ResponseQualityValidator {
    /// Check if a new response is too similar to recent previous responses in the session.
    public static func checkSessionCoherence(
        newResponse: String,
        previousResponses: [String]
    ) -> Float {
        #if canImport(MeetingFlowCore)
        return MeetingFlowCore.qualityCheckSessionCoherence(
            newResponse: newResponse,
            previousResponses: previousResponses
        )
        #else
        return checkSessionCoherenceNative(newResponse: newResponse, previousResponses: previousResponses)
        #endif
    }

    /// Native session-coherence heuristic (source of truth for parity tests).
    static func checkSessionCoherenceNative(
        newResponse: String,
        previousResponses: [String]
    ) -> Float {
        guard !previousResponses.isEmpty else { return 0.0 }

        let newWords = meaningfulCoherenceWords(newResponse)
        guard newWords.count >= 8 else { return 0.0 }

        for previous in previousResponses {
            let prevWords = meaningfulCoherenceWords(previous)
            guard prevWords.count >= 8 else { continue }
            if jaccardWordSimilarity(newWords, prevWords) > 0.82 {
                return 0.05
            }
        }
        return 0.0
    }

    private static func meaningfulCoherenceWords(_ text: String) -> Set<String> {
        let stopWords: Set<String> = [
            "the", "a", "an", "and", "or", "but", "in", "on", "at", "to", "for",
            "of", "with", "it", "is", "i", "my", "was", "are", "be", "have",
            "had", "do", "did", "that", "this", "we", "you", "they", "me",
            "he", "she", "from", "by", "as", "not", "so", "if", "can"
        ]

        return Set(
            text.lowercased()
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
                .filter { $0.count >= 4 && !stopWords.contains($0) }
        )
    }

    private static func jaccardWordSimilarity(_ lhs: Set<String>, _ rhs: Set<String>) -> Double {
        let union = lhs.union(rhs).count
        guard union > 0 else { return 0 }
        return Double(lhs.intersection(rhs).count) / Double(union)
    }
}
