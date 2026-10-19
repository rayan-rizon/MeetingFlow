import Combine
import Foundation

/// Gets the AI path ready the moment a meeting starts.
///
/// The first answer of a meeting used to pay for everything at once: the
/// server's account checks, a cold provider connection and an uncached system
/// instruction. Starting listening now runs the server's admission checks and
/// primes the model's prompt cache in the background, and says so — "AI ready",
/// or the account problem that would otherwise have surfaced as a failed first
/// answer.
@MainActor
final class MeetingWarmupService: ObservableObject {
    static let shared = MeetingWarmupService()

    enum State: Equatable {
        case idle
        case checking
        case ready
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    private var listeningObserver: AnyCancellable?
    private var task: Task<Void, Never>?

    private init() {
        listeningObserver = STTService.shared.$isListening
            .removeDuplicates()
            .sink { [weak self] isListening in
                if isListening {
                    self?.start()
                } else {
                    self?.reset()
                }
            }
    }

    /// Re-run after a failure the user may have fixed (for example, credits).
    func retry() {
        guard STTService.shared.isListening else { return }
        start()
    }

    private func start() {
        task?.cancel()
        state = .checking
        let systemInstruction = ConversationContextManager.shared.buildSystemInstruction()
        task = Task { [weak self] in
            do {
                let result = try await GeminiAPIClient.shared.warmUp(systemInstruction: systemInstruction)
                guard !Task.isCancelled else { return }
                self?.state = .ready
                if let used = result.creditsUsed, let limit = result.creditsLimit,
                   let message = Self.lowCreditWarning(used: used, limit: limit, packCredits: result.packCredits) {
                    STTService.shared.warningMessage = message
                }
                AppLogger.ai.info("Meeting warm-up ready — model primed=\(result.modelReady, privacy: .public) in \(result.modelMilliseconds ?? -1, privacy: .public)ms")
                // "AI ready" is good news worth a moment, not a permanent fixture.
                try? await Task.sleep(nanoseconds: Self.readyLingerNanoseconds)
                guard !Task.isCancelled else { return }
                self?.state = .idle
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                if Self.isActionable(error) {
                    let message = (error as? AppError)?.errorDescription ?? error.localizedDescription
                    self?.state = .failed(message)
                    AppLogger.ai.error("Meeting warm-up failed: \(message, privacy: .public)")
                } else {
                    // The warm-up only primes a cache; the meeting works without it. A
                    // slow or dropped request is not the user's problem, and an orange
                    // "The request timed out." over a healthy meeting reads as a broken
                    // one — so stand down quietly and let the first answer pay for it.
                    self?.state = .idle
                    AppLogger.ai.notice("Meeting warm-up skipped: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    nonisolated static let readyLingerNanoseconds: UInt64 = 4_000_000_000

    /// Only a problem the user can act on belongs on screen: sign-in, email
    /// verification, plan or credits. Timeouts, dropped connections, provider
    /// overload and pacing limits fix themselves and never block an answer.
    nonisolated static func isActionable(_ error: Error) -> Bool {
        switch error as? AppError {
        case .invalidAPIKey, .emailVerificationRequired, .planUpgradeRequired:
            return true
        default:
            return false
        }
    }

    /// Live transcription reserves about two minutes of credit per connection
    /// (11.5 for Nova-3, 15.6 for Flux). Below that the relay refuses the
    /// socket and the meeting silently drops to slow on-device transcription,
    /// so say so at the start instead.
    nonisolated static let lowCreditThreshold: Double = 16

    nonisolated static func lowCreditWarning(used: Double, limit: Double, packCredits: Double = 0) -> String? {
        guard limit > 0 else { return nil }
        let remaining = max(0, limit - used) + max(0, packCredits)
        guard remaining < lowCreditThreshold else { return nil }
        let shown = remaining < 10 ? String(format: "%.1f", remaining) : String(Int(remaining))
        return "Only \(shown) credits left — not enough to keep live transcription running. Upgrade to continue."
    }

    private func reset() {
        task?.cancel()
        task = nil
        state = .idle
    }
}
