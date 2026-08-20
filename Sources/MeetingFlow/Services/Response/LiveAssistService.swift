import Combine
import Foundation
#if canImport(MeetingFlowCore)
import MeetingFlowCore   // Shared Rust core (UniFFI) — glance bullets + live facts
#endif

// MARK: - LiveAssistService

/// In-meeting assistance that doesn't require another model call: the
/// answer-ready signal, glance-mode bullets, and the live facts strip.
///
/// These share a service because they share a purpose — reducing what the user
/// has to do *while they are talking* — and the same lifecycle: all three reset
/// with the session and go quiet when no meeting is running.
@MainActor
public final class LiveAssistService: ObservableObject {

    public static let shared = LiveAssistService()

    // MARK: - Answer Ready (OPP-01)

    /// An answer finished while the user wasn't looking at the overlay.
    ///
    /// First answers take on the order of ten to twenty seconds. That is
    /// survivable as a number and unpleasant as an interaction, because the user
    /// spends it watching a blank panel instead of listening. With this the
    /// overlay can stay collapsed and simply signal when there is something
    /// worth opening — the wait stops being something they have to sit through.
    @Published public private(set) var hasUnseenAnswer: Bool = false

    /// Fragments of the current answer, for reading while speaking.
    @Published public private(set) var glanceBullets: [String] = []

    /// Numbers, names, dates and terms from recent conversation.
    @Published public private(set) var liveFacts: [LiveFactItem] = []

    // MARK: - Types

    public struct LiveFactItem: Identifiable, Hashable, Sendable {
        public enum Kind: String, Sendable {
            case figure, date, name, term

            public var iconName: String {
                switch self {
                case .figure: return "number"
                case .date:   return "calendar"
                case .name:   return "person"
                case .term:   return "textformat.abc"
                }
            }
        }

        public let id = UUID()
        public let kind: Kind
        public let text: String
    }

    // MARK: - Configuration

    /// How many bullets glance mode shows. Beyond about five the list stops
    /// being glanceable and becomes something you read.
    private static let maxGlanceBullets: UInt32 = 5

    /// Facts strip capacity. Sized to one row that never wraps.
    private static let maxLiveFacts: UInt32 = 6

    /// How much recent transcript the facts strip considers. Recall is a
    /// short-term problem — what someone needs is what was said a moment ago.
    private static let factsWindowTurns = 6

    private var cancellables = Set<AnyCancellable>()

    private init() {
        bind()
    }

    // MARK: - Wiring

    private func bind() {
        // Answer-ready fires on the generating → not-generating edge, and only
        // when there is actually a response to show.
        ResponseManager.shared.$isGenerating
            .removeDuplicates()
            .dropFirst()
            .filter { !$0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.handleGenerationFinished()
            }
            .store(in: &cancellables)

        // `displayedResponse` is derived, not published — observe the stored
        // property it falls back through.
        ResponseManager.shared.$currentResponse
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.rebuildGlanceBullets(from: ResponseManager.shared.displayedResponse?.text ?? "")
            }
            .store(in: &cancellables)

        ConversationContextManager.shared.$history
            .receive(on: DispatchQueue.main)
            .sink { [weak self] history in
                self?.rebuildLiveFacts(from: history)
            }
            .store(in: &cancellables)

        // Opening the overlay is what "seeing" the answer means.
        NotificationCenter.default.publisher(for: .showTranscript)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.markAnswerSeen() }
            .store(in: &cancellables)

        STTService.shared.$isListening
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] listening in
                if !listening { self?.reset() }
            }
            .store(in: &cancellables)
    }

    // MARK: - Answer Ready

    private func handleGenerationFinished() {
        guard ResponseManager.shared.displayedResponse != nil
                || !ResponseManager.shared.streamingText.isEmpty else { return }

        // Nothing to signal if they're already looking at it.
        guard !OverlayPresentationState.shared.isTranscriptVisible else {
            hasUnseenAnswer = false
            return
        }

        hasUnseenAnswer = true

        if UserDefaults.standard.bool(forKey: "answerReadyChime") {
            AnswerReadyChime.play()
        }
    }

    public func markAnswerSeen() {
        guard hasUnseenAnswer else { return }
        hasUnseenAnswer = false
    }

    // MARK: - Glance Mode

    private func rebuildGlanceBullets(from text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            glanceBullets = []
            return
        }
        #if canImport(MeetingFlowCore)
        glanceBullets = MeetingFlowCore.glanceBullets(
            text: trimmed,
            maxBullets: Self.maxGlanceBullets
        )
        #else
        glanceBullets = []
        #endif
    }

    // MARK: - Live Facts

    private func rebuildLiveFacts(from history: [ConversationTurn]) {
        let recent = history.suffix(Self.factsWindowTurns)
            .filter { $0.speaker != .ai }
            .map(\.text)
            .joined(separator: " ")

        let trimmed = recent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            liveFacts = []
            return
        }

        #if canImport(MeetingFlowCore)
        liveFacts = MeetingFlowCore.extractLiveFacts(
            text: trimmed,
            maxFacts: Self.maxLiveFacts
        ).map { fact in
            LiveFactItem(kind: Self.kind(from: fact.kind), text: fact.text)
        }
        #else
        liveFacts = []
        #endif
    }

    #if canImport(MeetingFlowCore)
    private static func kind(from core: MeetingFlowCore.LiveFactKind) -> LiveFactItem.Kind {
        switch core {
        case .figure: return .figure
        case .date:   return .date
        case .name:   return .name
        case .term:   return .term
        }
    }
    #endif

    // MARK: - Lifecycle

    public func reset() {
        hasUnseenAnswer = false
        glanceBullets = []
        liveFacts = []
    }
}
