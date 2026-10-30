import Foundation
import Combine
import MeetingFlowCore   // Shared Rust core — scoring math and rolling window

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

}
