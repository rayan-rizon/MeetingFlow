import Foundation

/// Converts noisy speech-recognition hypotheses into an append-only draft for
/// display. Recognizers are still free to revise their raw result internally;
/// the transcript only reveals words after several consecutive hypotheses agree.
struct TranscriptDraftStabilizer {
    private let agreementCount: Int
    private let guardedTrailingWords: Int
    private var recentHypotheses: [[Word]] = []
    private var stableWords: [Word] = []

    init(agreementCount: Int = 3, guardedTrailingWords: Int = 1) {
        self.agreementCount = max(2, agreementCount)
        self.guardedTrailingWords = max(0, guardedTrailingWords)
    }

    var text: String {
        stableWords.map(\.display).joined(separator: " ")
    }

    /// Accepts the newest full hypothesis and returns the append-only text that
    /// is safe to show. The last word remains guarded because it is the word most
    /// likely to be incomplete or reinterpreted when more audio arrives.
    mutating func ingest(_ hypothesis: String) -> String {
        var words = Self.words(in: hypothesis)
        guard !words.isEmpty else { return text }

        // A rolling audio window drops a different set of opening words on
        // every pass. Align it to the accepted draft before comparing recent
        // hypotheses; comparing their raw prefixes never reaches agreement
        // once the window starts moving. Only an exact overlap of at least two
        // words can bridge the window, and new words still need consensus.
        if !stableWords.isEmpty, !Self.startsWith(words, prefix: stableWords) {
            let overlap = Self.longestOverlap(from: stableWords, to: words)
            if overlap >= 2 {
                words = stableWords + words.dropFirst(overlap)
            }
        }

        recentHypotheses.append(words)
        if recentHypotheses.count > agreementCount {
            recentHypotheses.removeFirst(recentHypotheses.count - agreementCount)
        }

        guard recentHypotheses.count == agreementCount else { return text }

        let agreed = Self.commonPrefix(recentHypotheses)
        let safeCount = max(0, agreed.count - guardedTrailingWords)
        let promotable = Array(agreed.prefix(safeCount))
        guard !promotable.isEmpty else { return text }

        if stableWords.isEmpty {
            stableWords = promotable
            return text
        }

        if Self.startsWith(promotable, prefix: stableWords) {
            stableWords.append(contentsOf: promotable.dropFirst(stableWords.count))
            return text
        }

        // Once the bounded audio window moves forward, a new hypothesis can begin
        // in the middle of the already displayed draft. Join only across a
        // two-word (or longer) verified overlap so the UI never splices fragments.
        let overlap = Self.longestOverlap(from: stableWords, to: promotable)
        if overlap >= 2 {
            stableWords.append(contentsOf: promotable.dropFirst(overlap))
        }

        return text
    }

    mutating func reset() {
        recentHypotheses.removeAll(keepingCapacity: true)
        stableWords.removeAll(keepingCapacity: true)
    }

    private struct Word: Equatable {
        let display: String
        let comparison: String
    }

    private static func words(in text: String) -> [Word] {
        text.split(whereSeparator: { $0.isWhitespace }).compactMap { raw in
            let display = String(raw)
            let comparison = display
                .trimmingCharacters(in: .punctuationCharacters)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            guard !comparison.isEmpty else { return nil }
            return Word(display: display, comparison: comparison)
        }
    }

    private static func commonPrefix(_ hypotheses: [[Word]]) -> [Word] {
        guard let shortest = hypotheses.min(by: { $0.count < $1.count }),
              let newest = hypotheses.last else { return [] }
        var result: [Word] = []

        for index in shortest.indices {
            let comparison = shortest[index].comparison
            guard hypotheses.allSatisfy({ $0[index].comparison == comparison }) else { break }
            // Keep the newest punctuation/casing while agreement is based on the
            // normalized token.
            result.append(newest[index])
        }

        return result
    }

    private static func startsWith(_ words: [Word], prefix: [Word]) -> Bool {
        guard words.count >= prefix.count else { return false }
        return zip(words, prefix).allSatisfy { $0.comparison == $1.comparison }
    }

    private static func longestOverlap(from stable: [Word], to incoming: [Word]) -> Int {
        let maximum = min(stable.count, incoming.count)
        guard maximum > 0 else { return 0 }

        for count in stride(from: maximum, through: 1, by: -1) {
            let stableSuffix = stable.suffix(count).map(\.comparison)
            let incomingPrefix = incoming.prefix(count).map(\.comparison)
            if stableSuffix.elementsEqual(incomingPrefix) { return count }
        }

        return 0
    }
}
