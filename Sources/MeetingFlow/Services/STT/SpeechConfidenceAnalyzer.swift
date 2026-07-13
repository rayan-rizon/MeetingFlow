import Foundation
import Combine
#if canImport(MeetingFlowCore)
import MeetingFlowCore   // Shared Rust core — scoring math and rolling window
#endif

// MARK: - SpeechConfidenceAnalyzer
//
// Real-time speech quality coach that analyses completed transcript segments for:
// • Filler word density  (um, uh, like, you know, …)
// • Hedging language     (I think maybe, sort of, I guess, …)
// • Speaking pace        (words per minute via STTService.lastWPM)
//
// Runs entirely on already-transcribed text — zero extra API calls.
// Scores are updated after every committed candidate turn.

@MainActor
public final class SpeechConfidenceAnalyzer: ObservableObject {

    // MARK: - Singleton

    public static let shared = SpeechConfidenceAnalyzer()
    private init() {}

    // MARK: - Published State

    /// Overall delivery confidence: 0.0 (poor) → 1.0 (excellent).
    @Published public private(set) var confidenceLevel: Double = 1.0

    /// Filler words detected in the most-recent speaking window.
    @Published public private(set) var fillerWordsPerMinute: Double = 0.0

    /// Hedging phrases detected in the most-recent speaking window.
    @Published public private(set) var hedgingPhraseCount: Int = 0

    /// Whether enough words have been spoken to provide a meaningful coaching tip.
    @Published public private(set) var hasEnoughData: Bool = false

    /// The coaching status (excellent, confident, needs improvement)
    @Published public private(set) var confidenceScore: ConfidenceScore = .excellent

    /// Specifically actionable coaching tip, if any
    @Published public private(set) var actionableTip: CoachTip? = nil

    // MARK: - Types

    public enum ConfidenceScore: String, Equatable {
        case excellent = "Excellent"
        case confident = "Confident"
        case needsImprovement = "Needs Improvement"

        public var icon: String {
            switch self {
            case .excellent: return "star.fill"
            case .confident: return "checkmark.circle.fill"
            case .needsImprovement: return "exclamationmark.triangle.fill"
            }
        }
    }

    public enum CoachTip: String, Equatable {
        case fillerWords = "Fewer Filler Words"
        case hedging = "Speak Confidently"
        case tooFast = "Slow Down"
        case tooSlow = "Speak Faster"

        public var icon: String {
            switch self {
            case .fillerWords: return "textformat.abc.dottedunderline"
            case .hedging: return "bubble.left.and.exclamationmark.bubble.right.fill"
            case .tooFast: return "hare.fill"
            case .tooSlow: return "tortoise.fill"
            }
        }
    }

    #if canImport(MeetingFlowCore)

    // The lexicons, rolling window, and scoring live in the shared Rust core
    // (speech_confidence.rs); this class only publishes the returned snapshot.

    private let coach = MeetingFlowCore.SpeechConfidenceCoach()

    /// Feed a completed candidate transcript segment and update scores.
    public func analyze(segment: String, speakingDuration durationSeconds: Double? = nil) {
        guard !segment.isEmpty else { return }

        let snapshot = coach.analyze(segment: segment, durationSeconds: durationSeconds ?? 0)
        apply(snapshot)

        AppLogger.app.debug("""
            ConfidenceAnalyzer: level=\(String(format: "%.2f", snapshot.confidenceLevel)) score=\(self.confidenceScore.rawValue) \
            tip=\(self.actionableTip?.rawValue ?? "none")
            """)
    }

    /// Reset state at the start of a new session.
    public func reset() {
        apply(coach.reset())
    }

    private func apply(_ snapshot: MeetingFlowCore.ConfidenceSnapshot) {
        confidenceLevel = snapshot.confidenceLevel
        fillerWordsPerMinute = snapshot.fillerWordsPerMinute
        hedgingPhraseCount = Int(snapshot.hedgingPhraseCount)
        hasEnoughData = snapshot.hasEnoughData

        switch snapshot.score {
        case .excellent:        confidenceScore = .excellent
        case .confident:        confidenceScore = .confident
        case .needsImprovement: confidenceScore = .needsImprovement
        }

        switch snapshot.actionableTip {
        case .fillerWords: actionableTip = .fillerWords
        case .hedging:     actionableTip = .hedging
        case .tooFast:     actionableTip = .tooFast
        case .tooSlow:     actionableTip = .tooSlow
        case nil:          actionableTip = nil
        }
    }

    #else

    // MARK: - Rolling Window

    private struct Window {
        var wordCount: Double = 0
        var fillerCount: Double = 0
        var hedgingCount: Double = 0
        var durationSeconds: Double = 0
    }
    private var rolling = Window()

    // MARK: - Filler & Hedging Lexicons

    private let fillerWords: Set<String> = [
        "um", "uh", "umm", "uhh", "er", "hmm", "hm",
        "like", "basically", "literally", "actually", "honestly",
        "you know", "you know what i mean", "i mean", "kind of", "sort of"
    ]

    private let hedgingPhrases: [String] = [
        "i think maybe", "i'm not sure but", "might be", "could be",
        "possibly", "perhaps", "i guess", "i suppose", "it depends",
        "sort of", "kind of", "i believe", "i think", "i feel like",
        "not one hundred percent", "just", "a little bit"
    ]

    // WPM thresholds
    private let tooFastWPM: Double = 180
    private let tooSlowWPM: Double = 90

    // MARK: - Public API

    /// Feed a completed candidate transcript segment and update scores.
    /// Called from `STTService` after a turn is committed.
    public func analyze(segment: String, speakingDuration durationSeconds: Double? = nil) {
        guard !segment.isEmpty else { return }

        let lower = segment.lowercased()
        let tokens = lower.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }

        let wordCount = tokens.count
        guard wordCount > 0 else { return }

        // --- Filler word count ---
        var fillerCount = 0
        for token in tokens {
            let cleaned = token.trimmingCharacters(in: .punctuationCharacters)
            if fillerWords.contains(cleaned) { fillerCount += 1 }
        }
        // Catch multi-word fillers (e.g. "you know", "kind of")
        for phrase in fillerWords where phrase.contains(" ") {
            var searchRange = lower.startIndex..<lower.endIndex
            while let r = lower.range(of: phrase, options: [], range: searchRange) {
                fillerCount += 1
                searchRange = r.upperBound..<lower.endIndex
            }
        }

        // --- Hedging phrase count ---
        var hedgingCount = 0
        for phrase in hedgingPhrases {
            if lower.contains(phrase) { hedgingCount += 1 }
        }

        // --- Pace (WPM) ---
        let estDuration = durationSeconds ?? max(Double(wordCount) / 2.5, 1.0) // fallback: avg 150wpm
        let wpm = Double(wordCount) / estDuration * 60.0

        // --- Update rolling window with exponential decay ---
        // A decay factor of 0.65 means old segments gradually lose influence, allowing the user to "recover" context.
        let decay = 0.65
        rolling.wordCount       = (rolling.wordCount * decay) + Double(wordCount)
        rolling.fillerCount     = (rolling.fillerCount * decay) + Double(fillerCount)
        rolling.hedgingCount    = (rolling.hedgingCount * decay) + Double(hedgingCount)
        rolling.durationSeconds = (rolling.durationSeconds * decay) + max(estDuration, 1.0)

        // --- Compute scores ---
        let totalWords = max(rolling.wordCount, 1.0)
        let fillerRatio  = rolling.fillerCount / totalWords
        let hedgingRatio = rolling.hedgingCount / totalWords

        // Per-minute rate based on estimated duration
        let estimatedMinutes = rolling.durationSeconds / 60.0
        fillerWordsPerMinute = rolling.fillerCount / max(estimatedMinutes, 0.1)
        hedgingPhraseCount   = Int(rolling.hedgingCount)

        // Score: start at 1.0, deduct for issues
        var score = 1.0
        score -= min(fillerRatio  * 4.0, 0.40)  // max -0.40 for fillers
        score -= min(hedgingRatio * 3.0, 0.25)  // max -0.25 for hedging
        if totalWords >= 20.0 {
            score -= (wpm > tooFastWPM) ? min((wpm - tooFastWPM) / 100, 0.20) : 0 // max -0.20 for fast
            score -= (wpm < tooSlowWPM) ? min((tooSlowWPM - wpm) / 100, 0.20) : 0 // max -0.20 for slow
        }
        score  = max(score, 0.0)

        confidenceLevel = score
        hasEnoughData = totalWords >= 15.0

        // Map score to ConfidenceScore Enum
        if score >= 0.85 {
            confidenceScore = .excellent
        } else if score >= 0.65 {
            confidenceScore = .confident
        } else {
            confidenceScore = .needsImprovement
        }

        actionableTip = computeActionableTip(fillerRatio: fillerRatio, hedgingRatio: hedgingRatio, wpm: wpm, totalWords: totalWords)

        AppLogger.app.debug("""
            ConfidenceAnalyzer: level=\(String(format: "%.2f", score)) score=\(self.confidenceScore.rawValue) \
            tip=\(self.actionableTip?.rawValue ?? "none") \
            fillers=\(fillerCount) hedges=\(hedgingCount) wpm=\(String(format: "%.0f", wpm))
            """)
    }

    private func computeActionableTip(fillerRatio: Double, hedgingRatio: Double, wpm: Double, totalWords: Double) -> CoachTip? {
        guard totalWords >= 12.0 else { return nil }

        var candidates: [(tip: CoachTip, score: Double)] = []

        if fillerRatio > 0.06 { candidates.append((.fillerWords, fillerRatio * 4)) }
        if hedgingRatio > 0.05 { candidates.append((.hedging, hedgingRatio * 3)) }
        
        if totalWords >= 20.0 {
            if wpm > tooFastWPM { candidates.append((.tooFast, (wpm - tooFastWPM) / 50)) }
            if wpm < tooSlowWPM && wpm > 20 { candidates.append((.tooSlow, (tooSlowWPM - wpm) / 50)) }
        }

        return candidates.max(by: { $0.score < $1.score })?.tip
    }

    /// Reset state at the start of a new session.
    public func reset() {
        rolling = Window()
        confidenceLevel    = 1.0
        fillerWordsPerMinute = 0.0
        hedgingPhraseCount = 0
        confidenceScore    = .excellent
        hasEnoughData      = false
        actionableTip      = nil
    }

    #endif
}
