import Foundation
import Combine

/// The alternative answers offered beside the one on screen, which of them is showing, and the
/// life of the request that fills the carousel.
///
/// Position 0 is always the primary answer, so a carousel of two alternatives has three stops.
/// A request is tied to the answer it was made for: starting a new question, or resetting, makes
/// anything still in flight stale, and a stale request can neither fill the carousel nor change
/// its message.
@MainActor
final class AlternativesCarousel: ObservableObject {
    @Published private(set) var alternatives: [AIResponse] = []
    @Published private(set) var isGenerating = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var requestsThisSession = 0
    /// 0 is the primary answer; n is `alternatives[n - 1]`.
    @Published private(set) var selectedIndex = 0

    /// The request in flight, exposed so a caller can wait for it.
    private(set) var currentRequest: Task<Void, Never>?
    private var requestID = 0

    // MARK: - Requests

    /// Produces the alternatives for the answer on screen. It runs the billing gate and the
    /// model call, and calls `noteRequest()` once the request is allowed to leave.
    typealias Writer = @MainActor () async throws -> [AIResponse]

    /// Asks `writer` for alternatives. Does nothing when the carousel already has some.
    /// `onLoaded` runs once, only when alternatives arrive for the answer still on screen.
    func request(writer: @escaping Writer, onLoaded: @escaping @MainActor () -> Void) {
        guard alternatives.isEmpty else { return }

        requestID += 1
        let id = requestID
        currentRequest?.cancel()
        errorMessage = nil
        isGenerating = true

        currentRequest = Task { [weak self] in
            let outcome: Result<[AIResponse], Error>
            do { outcome = .success(try await writer()) } catch { outcome = .failure(error) }
            guard let self, !Task.isCancelled, self.requestID == id else { return }
            self.finish(outcome, onLoaded: onLoaded)
        }
    }

    private func finish(_ outcome: Result<[AIResponse], Error>, onLoaded: @MainActor () -> Void) {
        currentRequest = nil
        isGenerating = false
        switch outcome {
        case .success(let generated) where generated.isEmpty:
            errorMessage = "No distinct alternatives available."
        case .success(let generated):
            alternatives = generated
            selectedIndex = 0
            errorMessage = nil
            onLoaded()
        case .failure(let error) where error is CancellationError:
            break
        case .failure(let error):
            // The same resolver every other surface uses, so a plan gate, an unverified email or
            // a rate limit each says what it is, and the user knows whether to wait or upgrade.
            errorMessage = ErrorPresentation.message(for: error, fallback: "Couldn't load variants right now.")
            AppLogger.ai.error("Alternates failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Counts a request that was allowed to leave, for the session's cost summary.
    func noteRequest() { requestsThisSession += 1 }

    /// A new answer is on screen: forget the old alternatives and discard any request still out.
    func reset() {
        requestID += 1
        currentRequest?.cancel()
        currentRequest = nil
        alternatives = []
        selectedIndex = 0
        isGenerating = false
        errorMessage = nil
    }

    /// A new session: as `reset()`, and the request count starts over.
    func resetSession() {
        reset()
        requestsThisSession = 0
    }

    // MARK: - Navigation

    /// Moves to the next stop, wrapping to the primary. `false` when there is nowhere to go.
    @discardableResult
    func cycleNext() -> Bool {
        guard !alternatives.isEmpty else { return false }
        selectedIndex = (selectedIndex + 1) % (alternatives.count + 1)
        return true
    }

    @discardableResult
    func cyclePrevious() -> Bool {
        guard !alternatives.isEmpty else { return false }
        let stops = alternatives.count + 1
        selectedIndex = (selectedIndex - 1 + stops) % stops
        return true
    }

    func showPrimary() { selectedIndex = 0 }

    /// The answer at the selected stop; `nil` when the selection points past the alternatives.
    func selectedResponse(primary: AIResponse?) -> AIResponse? {
        guard selectedIndex > 0 else { return primary }
        let index = selectedIndex - 1
        return alternatives.indices.contains(index) ? alternatives[index] : nil
    }

    // MARK: - Tests

    func restore(alternatives: [AIResponse] = [], selectedIndex: Int = 0, error: String? = nil, isGenerating: Bool = false) {
        self.alternatives = alternatives
        self.selectedIndex = selectedIndex
        self.errorMessage = error
        self.isGenerating = isGenerating
    }
}

/// What the model is asked for, and how its reply becomes alternatives.
enum AlternativeBatch {
    /// Two responses in one request, split on a line of dashes. Prose rather than rigid format
    /// tags, which leaked their structure into the generated text.
    static func prompt(base: String) -> String {
        """
        \(base)

        Write two different responses to the above — each taking a slightly different angle, emphasis, or approach, but both equally genuine and strong. Separate them with exactly three dashes on their own line: ---
        Do not number them, label them, or add any preamble. Just the two responses separated by ---.
        """
    }

    /// The reply's answers, without any that repeat each other or the answer on screen.
    ///
    /// The core parser drops an alternative that overlaps an earlier one, but it only compares
    /// alternatives with each other. Seeding the parse with the primary applies the same rule to
    /// it, so a variant that merely rewords the answer is not offered — the user would otherwise
    /// spend a credit to be shown their own answer back.
    static func distinct(in reply: String, comparedWith primary: String) -> [String] {
        let primaryTrimmed = primary.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSeed = primaryTrimmed.count >= ResponseAlternativeParser.defaultMinimumLength
        let parsed = canSeed
            ? ResponseAlternativeParser(response: "\(primaryTrimmed)\n---\n\(reply)").validated()
            : ResponseAlternativeParser(response: reply).validated()
        return parsed.filter { $0 != primaryTrimmed && !$0.isEmpty }
    }
}
