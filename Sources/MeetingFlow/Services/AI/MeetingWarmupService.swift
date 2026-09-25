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
                AppLogger.ai.info("Meeting warm-up ready — model primed=\(result.modelReady, privacy: .public) in \(result.modelMilliseconds ?? -1, privacy: .public)ms")
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let message = (error as? AppError)?.errorDescription ?? error.localizedDescription
                self?.state = .failed(message)
                AppLogger.ai.error("Meeting warm-up failed: \(message, privacy: .public)")
            }
        }
    }

    private func reset() {
        task?.cancel()
        task = nil
        state = .idle
    }
}
