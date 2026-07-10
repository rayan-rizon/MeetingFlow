import Foundation
#if canImport(MeetingFlowCore)
import MeetingFlowCore
#endif

extension ResponseQualityValidator {
    /// Public helper used by runtime and test harness to reject incomplete outputs.
    public static func isLikelyCutOff(
        _ responseText: String,
        minimumWordsForSignal: Int = 6,
        policy: AdaptiveResponsePolicy? = nil,
        isRolePlay: Bool = false
    ) -> Bool {
        #if canImport(MeetingFlowCore)
        return MeetingFlowCore.qualityIsLikelyCutOff(
            responseText: responseText,
            minimumWordsForSignal: Int32(minimumWordsForSignal),
            isBrief: policy?.isBrief ?? false,
            isRolePlay: isRolePlay,
            hasPolicy: policy != nil
        )
        #else
        return isLikelyCutOffNative(responseText, minimumWordsForSignal: minimumWordsForSignal, policy: policy, isRolePlay: isRolePlay)
        #endif
    }

    /// Native cut-off heuristic (source of truth for parity tests).
    static func isLikelyCutOffNative(
        _ responseText: String,
        minimumWordsForSignal: Int = 6,
        policy: AdaptiveResponsePolicy? = nil,
        isRolePlay: Bool = false
    ) -> Bool {
        let policy = CutOffPolicy(
            minimumWordsForSignal: minimumWordsForSignal,
            responsePolicy: policy,
            isRolePlay: isRolePlay
        )
        return CutOffEvaluation(responseText: responseText, policy: policy)?.isCutOff ?? false
    }

    fileprivate static func hasUnbalancedDelimiters(_ text: String) -> Bool {
        if count(of: "**", in: text) % 2 != 0 { return true }
        if count(of: "`", in: text) % 2 != 0 { return true }
        if text.filter({ $0 == "[" }).count > text.filter({ $0 == "]" }).count { return true }
        if text.filter({ $0 == "(" }).count > text.filter({ $0 == ")" }).count { return true }
        if text.filter({ $0 == "{" }).count > text.filter({ $0 == "}" }).count { return true }
        return false
    }

    fileprivate static func count(of token: String, in text: String) -> Int {
        guard !token.isEmpty else { return 0 }
        return text.components(separatedBy: token).count - 1
    }

    fileprivate static func hasSuspiciousEnding(_ character: Character) -> Bool {
        [",", ":", ";", "-", "(", "[", "{", "`", "/", "\\"].contains(character)
    }

    fileprivate static func hasHardStop(_ character: Character) -> Bool {
        [".", "!", "?", ")", "]", "}", "\"", "'"].contains(character)
    }

    fileprivate static func trailingWord(from words: [Substring]) -> String {
        words.last.map { String($0).lowercased().trimmingCharacters(in: .punctuationCharacters) } ?? ""
    }

    fileprivate static func containsSentenceEnding(_ text: String) -> Bool {
        text.contains(".") || text.contains("!") || text.contains("?")
    }

    fileprivate static func hasCompletedList(_ text: String) -> Bool {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let listLineCount = lines.filter { line in
            line.hasPrefix("- ") || line.hasPrefix("* ") || line.range(of: #"^[0-9]+\.\s"#, options: .regularExpression) != nil
        }.count
        return listLineCount >= 2
    }

    fileprivate static func hasTrailingFragmentAfterSentenceEnd(_ text: String) -> Bool {
        guard let lastSentenceEnd = text.lastIndex(where: { $0 == "." || $0 == "!" || $0 == "?" }) else {
            return false
        }

        let trailingStart = text.index(after: lastSentenceEnd)
        let trailingFragment = text[trailingStart...].trimmingCharacters(in: .whitespacesAndNewlines)
        return trailingFragment.split(whereSeparator: { $0.isWhitespace }).count >= 2
    }

    fileprivate static func allowsBriefUnpunctuatedEnding(
        policy: AdaptiveResponsePolicy?,
        isRolePlay: Bool,
        wordCount: Int
    ) -> Bool {
        if let policy, (policy.isBrief || isRolePlay), wordCount <= 12 {
            return true
        }
        return false
    }
}

private struct CutOffPolicy {
    let minimumWordsForSignal: Int
    let responsePolicy: AdaptiveResponsePolicy?
    let isRolePlay: Bool
}

private struct CutOffEvaluation {
    let text: String
    let words: [Substring]
    let wordCount: Int
    let lastCharacter: Character
    let policy: CutOffPolicy

    init?(responseText: String, policy: CutOffPolicy) {
        let trimmed = responseText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let lastCharacter = trimmed.last else { return nil }

        self.text = trimmed
        self.words = trimmed.split(whereSeparator: { $0.isWhitespace })
        self.wordCount = words.count
        self.lastCharacter = lastCharacter
        self.policy = policy
    }

    var isCutOff: Bool {
        if isErrorOrTooShort {
            return text.hasPrefix("ERROR:")
        }
        if hasDefiniteCutOffMarker {
            return true
        }
        if hasDefiniteCompletionMarker {
            return false
        }
        return hasIncompleteTail
    }

    private var isErrorOrTooShort: Bool {
        text.hasPrefix("ERROR:") || wordCount < policy.minimumWordsForSignal
    }

    private var hasDefiniteCutOffMarker: Bool {
        ResponseQualityValidator.hasUnbalancedDelimiters(text) ||
            ResponseQualityValidator.hasSuspiciousEnding(lastCharacter) ||
            ResponseQualityValidator.trailingConnectorWords.contains(ResponseQualityValidator.trailingWord(from: words))
    }

    private var hasDefiniteCompletionMarker: Bool {
        ResponseQualityValidator.hasHardStop(lastCharacter) ||
            ResponseQualityValidator.hasCompletedList(text)
    }

    private var hasIncompleteTail: Bool {
        let hasSentenceEnding = ResponseQualityValidator.containsSentenceEnding(text)
        if ResponseQualityValidator.hasTrailingFragmentAfterSentenceEnd(text) {
            return true
        }
        if !hasSentenceEnding && wordCount >= policy.minimumWordsForSignal + 8 {
            return true
        }
        if ResponseQualityValidator.allowsBriefUnpunctuatedEnding(
            policy: policy.responsePolicy,
            isRolePlay: policy.isRolePlay,
            wordCount: wordCount
        ) {
            return false
        }
        return CharacterSet.letters.contains(lastCharacter.unicodeScalars.first!) && !hasSentenceEnding
    }
}
