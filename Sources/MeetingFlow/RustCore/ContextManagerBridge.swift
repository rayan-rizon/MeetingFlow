import Foundation

// MARK: - RustCoreContextManager
//
// Phase 2: Swift bridge to the shared Rust ContextManager via UniFFI.
//
// Strategy: This thin wrapper preserves the EXACT same public API as the original
// ConversationContextManager.swift so no callers need to change. Internally it
// delegates history storage, token counting, and prompt building to the Rust core.
//
// The Rust ContextManager's `build_prompt` already produces the full
// system-instruction + history + question prompt using UserProfile data baked in.
// We keep the Swift-side prompt-cache logic removed since Rust handles it.

#if canImport(MeetingFlowCore)
import MeetingFlowCore   // UniFFI-generated Swift package from shared/crates/core

@MainActor
public final class ConversationContextManagerBridge: ObservableObject {

    // MARK: - Singleton (drop-in replacement for ConversationContextManager.shared)
    public static let shared = ConversationContextManagerBridge()
    private init() {}

    // MARK: - Rust Core Instance
    private let rustContext = ContextManager()   // From UniFFI bindings

    // MARK: - Published State (mirrors original API for SwiftUI bindings)
    @Published public private(set) var history: [ConversationTurn] = []
    @Published public private(set) var detectedLanguage: String = "en"
    @Published public private(set) var estimatedTokensUsed: Int = 0

    // MARK: - Public API (identical to original ConversationContextManager)

    /// Add a new turn to the shared Rust context.
    public func addTurn(_ turn: ConversationTurn) {
        // Convert Swift turn → Rust turn
        let rustTurn = turn.toRust()
        rustContext.addTurn(turn: rustTurn)

        // Mirror state locally for SwiftUI
        history.append(turn)
        if turn.confidence > 0.7 {
            detectedLanguage = turn.detectedLanguage
        }
        estimatedTokensUsed = history.reduce(0) { $0 + $1.estimatedTokens }
    }

    /// Clear all history — tells Rust core to clear as well.
    public func clear() {
        rustContext.clearHistory()
        history.removeAll()
        estimatedTokensUsed = 0
    }

    /// Build the complete Gemini prompt using the Rust core's context-aware builder.
    /// The Rust side has full access to UserProfile via the profile passed at session start.
    public func buildPrompt(for question: String) -> String {
        let profile = ProfileManager.shared.activeProfile.toRust()
        return rustContext.buildPrompt(question: question, profile: profile)
    }

    /// Classify question type using the Rust QuestionClassifier.
    public func classify(_ question: String) -> QuestionCategory {
        return rustContext.classify(text: question).toSwift()
    }

    /// Summarize history — delegates to Rust ContextManager.
    public func summarizeHistory() -> String {
        return rustContext.summarizeHistory()
    }

    /// Recent turns for UI display (last n entries from Rust-managed history).
    public func recentTurns(limit: Int = 10) -> [ConversationTurn] {
        // Rust side doesn't expose a direct `recentTurns` yet, so we use our mirrored history
        return Array(history.suffix(limit))
    }
}
#else
// Fallback: if UniFFI package is not available (e.g., before first cargo build),
// make this a no-op typealias so the project still compiles.
public typealias ConversationContextManagerBridge = ConversationContextManager
#endif
