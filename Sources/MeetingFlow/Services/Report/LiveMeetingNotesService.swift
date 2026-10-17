import Foundation

/// Explicit updates keep meeting notes useful without paying for every transcript chunk.
@MainActor
public final class LiveMeetingNotesService: ObservableObject {
    public static let shared = LiveMeetingNotesService()
    @Published public private(set) var recap: MeetingRecap?
    @Published public private(set) var isUpdating = false
    @Published public private(set) var updatedAt: Date?
    @Published public private(set) var error: String?
    @Published public private(set) var capturedTurnCount = 0
    private var generation = UUID()
    private var task: Task<Void, Never>?
    private var fingerprint: [ConversationTurn] = []
    private var lastAttempt: Date = .distantPast
    private let generate: @MainActor (String) async throws -> String
    private let allowed: @MainActor () -> Bool
    private let accountID: @MainActor () -> String?
    private let snapshot: @MainActor () -> [ConversationTurn]
    private let now: @MainActor () -> Date
    private let beginUsage: @MainActor () -> UUID
    private let finishUsage: @MainActor (UUID) -> Void

    init(
        generate: @escaping @MainActor (String) async throws -> String = { prompt in
            try await GeminiAPIClient.shared.generateResponse(prompt: prompt,
                model: AppConfig.primaryGeminiModel, temperature: 0.1,
                maxOutputTokens: 2048, capability: "meeting_insights")
        },
        allowed: @escaping @MainActor () -> Bool = { SubscriptionService.shared.canUseAIInsights && SubscriptionService.shared.canStartBillableRequest },
        accountID: @escaping @MainActor () -> String? = { SupabaseService.shared.currentUser?.id },
        snapshot: @escaping @MainActor () -> [ConversationTurn] = { ConversationContextManager.shared.history },
        now: @escaping @MainActor () -> Date = { Date() },
        beginUsage: @escaping @MainActor () -> UUID = { SubscriptionService.shared.beginMeteredAIRequest() },
        finishUsage: @escaping @MainActor (UUID) -> Void = { SubscriptionService.shared.finishMeteredAIRequest($0) }
    ) {
        self.generate = generate; self.allowed = allowed; self.accountID = accountID
        self.snapshot = snapshot; self.now = now; self.beginUsage = beginUsage; self.finishUsage = finishUsage
    }

    func awaitUpdate() async { await task?.value }

    public var hasChanges: Bool { recap?.needsUpdate(for: snapshot()) ?? !snapshot().filter { $0.speaker != .ai }.isEmpty }
    public var newTurnCount: Int {
        let captured = Set(fingerprint.map(\.id))
        return snapshot().filter { $0.speaker != .ai && !captured.contains($0.id) }.count
    }

    public var waitSeconds: Int { max(0, Int(ceil(15 - now().timeIntervalSince(lastAttempt)))) }

    public var canUpdate: Bool {
        !isUpdating && now().timeIntervalSince(lastAttempt) >= 15 && allowed()
    }

    public func reset() {
        generation = UUID()
        task?.cancel()
        task = nil
        recap = nil
        isUpdating = false
        updatedAt = nil
        error = nil
        capturedTurnCount = 0
        fingerprint = []
        lastAttempt = .distantPast
    }

    public func edit(_ value: MeetingRecap) { recap = value }

    public func update() {
        guard canUpdate else { return }
        let turns = snapshot()
        let spoken = turns.filter { $0.speaker != .ai }
        guard !spoken.isEmpty else { error = "Capture some conversation first."; return }
        guard hasChanges else { error = "Notes are already up to date."; return }
        let account = accountID()
        guard account != nil else { return }
        let key = UUID()
        generation = key
        lastAttempt = now()
        isUpdating = true
        error = nil
        let prompt = MeetingRecapBuilder.prompt(turns: turns, language: ProfileManager.shared.activeProfile.interviewLanguage)
        let ticket = beginUsage()
        task = Task {
            defer { finishUsage(ticket) }
            do {
                let text = try await generate(prompt)
                guard !Task.isCancelled, generation == key,
                      accountID() == account else { return }
                let value = try MeetingRecapBuilder.parse(text, turns: turns, startedAt: turns.first?.timestamp ?? Date())
                    .preservingReviews(from: recap)
                recap = value
                fingerprint = spoken
                capturedTurnCount = spoken.count
                updatedAt = now()
            } catch {
                guard generation == key, accountID() == account else { return }
                self.error = "Couldn't update notes. Your previous notes are still available."
            }
            if generation == key { isUpdating = false }
        }
    }
}
