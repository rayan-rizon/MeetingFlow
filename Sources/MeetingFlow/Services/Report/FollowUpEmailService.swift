import Foundation
import MeetingFlowCore

/// The user's own writing, kept on this Mac so follow-ups can sound like them.
///
/// Samples are emails the user pasted as examples and follow-ups they rewrote
/// before sending. They are sealed with the same per-account protection as
/// saved meetings and never uploaded except inside a draft request.
@MainActor
final class WritingStyleStore: ObservableObject {
    static let shared = WritingStyleStore()

    @Published private(set) var samples: [String] = []
    private var scopeID: String?
    private let directory: (String) -> URL

    init(directory: @escaping (String) -> URL = { LocalDataScope.scopedDirectory(scopeID: $0) }) {
        self.directory = directory
    }

    var profile: WritingStyleProfile { learnWritingStyle(samples: samples) }

    private static func context(_ scope: String) -> String { "writing-style:\(scope)" }
    private func fileURL(_ scope: String) -> URL { directory(scope).appendingPathComponent("writing_style.json") }

    /// Point the store at the signed-in account.
    func load(scopeID: String) {
        guard scopeID != self.scopeID else { return }
        self.scopeID = scopeID
        guard let payload = try? Data(contentsOf: fileURL(scopeID)),
              let opened = try? LocalDataProtection.open(payload, context: Self.context(scopeID)),
              let decoded = try? JSONDecoder().decode([String].self, from: opened.data) else {
            samples = []
            return
        }
        samples = decoded
    }

    /// Re-point the store when the signed-in account changed since it was last
    /// loaded, so one account's writing samples never reach another's drafts.
    func syncToCurrentAccount() {
        load(scopeID: LocalDataScope.scopeID(for: SupabaseService.shared.currentUser?.id))
    }

    private func currentScope() -> String {
        if let scopeID { return scopeID }
        let scope = LocalDataScope.scopeID(for: SupabaseService.shared.currentUser?.id)
        load(scopeID: scope)
        return scope
    }

    /// Learn from text the user wrote. Too-short text is ignored.
    func add(_ sample: String) {
        let scope = currentScope()
        let next = addWritingSample(samples: samples, sample: sample)
        guard next != samples else { return }
        samples = next
        persist(scope)
    }

    func remove(at index: Int) {
        let scope = currentScope()
        guard samples.indices.contains(index) else { return }
        samples.remove(at: index)
        persist(scope)
    }

    func clear() {
        let scope = currentScope()
        samples = []
        try? FileManager.default.removeItem(at: fileURL(scope))
    }

    private func persist(_ scope: String) {
        guard let data = try? JSONEncoder().encode(samples) else { return }
        try? FileManager.default.createDirectory(at: directory(scope), withIntermediateDirectories: true)
        do {
            try LocalDataProtection.write(data, to: fileURL(scope), context: Self.context(scope))
        } catch {
            AppLogger.app.error("Writing style save failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Drafts a follow-up email in the user's voice from the reviewed meeting notes.
///
/// One metered `openrouter_generate` request through ai-proxy, under the same
/// plan gate and credit hold as the notes themselves (`meeting_insights`).
/// The prompt is built in the shared core so Windows writes the same email.
@MainActor
final class FollowUpEmailService: ObservableObject {
    static let shared = FollowUpEmailService()

    @Published private(set) var isDrafting = false
    @Published private(set) var error: String?

    private let generate: @MainActor (String) async throws -> String
    private let allowed: @MainActor () -> Bool
    private let beginUsage: @MainActor () -> UUID
    private let finishUsage: @MainActor (UUID) -> Void

    init(
        generate: @escaping @MainActor (String) async throws -> String = { prompt in
            try await AIProxyClient.shared.generateResponse(prompt: prompt, model: AppConfig.primaryAIModel,
                temperature: 0.4, maxOutputTokens: 900, capability: "meeting_insights")
        },
        allowed: @escaping @MainActor () -> Bool = { SubscriptionService.shared.canUseAIInsights && SubscriptionService.shared.canStartBillableRequest },
        beginUsage: @escaping @MainActor () -> UUID = { SubscriptionService.shared.beginMeteredAIRequest() },
        finishUsage: @escaping @MainActor (UUID) -> Void = { SubscriptionService.shared.finishMeteredAIRequest($0) }
    ) {
        self.generate = generate; self.allowed = allowed
        self.beginUsage = beginUsage; self.finishUsage = finishUsage
    }

    var canDraft: Bool { allowed() }

    /// The writing style of the account that is signed in now.
    @MainActor
    private static func styleForCurrentAccount() -> WritingStyleProfile {
        WritingStyleStore.shared.syncToCurrentAccount()
        return WritingStyleStore.shared.profile
    }

    nonisolated static func input(
        recap: MeetingRecap,
        title: String,
        language: String,
        senderName: String,
        style: WritingStyleProfile
    ) -> FollowUpEmailInput {
        // Only confirmed actions: the local draft has the same rule, and an
        // unconfirmed one may be the model's misreading.
        let actions = recap.actions.filter { $0.review != nil }.map {
            FollowUpActionLine(
                text: $0.reviewedText,
                owner: $0.review?.owner ?? $0.owner ?? "",
                due: $0.review?.due ?? $0.due ?? ""
            )
        }
        return FollowUpEmailInput(
            meetingTitle: title,
            summary: recap.summary.map(\.reviewedText),
            decisions: recap.decisions.map(\.reviewedText),
            actions: actions,
            openQuestions: recap.openQuestions.map(\.reviewedText),
            language: language,
            senderName: senderName,
            style: style
        )
    }

    /// Returns the stored draft form: "Subject: …", a blank line, the body.
    func draft(recap: MeetingRecap, title: String) async -> String? {
        guard !isDrafting else { return nil }
        guard allowed() else {
            error = "Drafting in your style uses AI credits on a plan with meeting notes."
            return nil
        }
        isDrafting = true
        error = nil
        let usage = beginUsage()
        defer {
            finishUsage(usage)
            isDrafting = false
        }
        let profile = ProfileManager.shared.activeProfile
        let prompt = buildFollowUpEmailPrompt(input: Self.input(
            recap: recap,
            title: title,
            language: profile.interviewLanguage,
            senderName: "",
            style: Self.styleForCurrentAccount()
        ))
        do {
            let raw = try await generate(prompt)
            let parsed = parseFollowUpEmail(raw: raw, fallbackSubject: title.isEmpty ? FollowUpEmail.defaultSubject : "Follow-up: \(title)")
            guard !parsed.body.isEmpty else {
                error = "The draft came back empty. Try again."
                return nil
            }
            return "Subject: \(parsed.subject)\n\n\(parsed.body)"
        } catch {
            self.error = "Couldn't draft the email. Your notes are unchanged. Try again."
            return nil
        }
    }

    /// Called when the user saves a draft: a real rewrite of whatever they
    /// started from (the local template or an AI draft) teaches the style; an
    /// untouched draft does not.
    func learnFromEdit(original: String, saved: String) {
        let body = FollowUpEmail.compose(saved).body
        if isMeaningfulEdit(generated: FollowUpEmail.compose(original).body, edited: body) {
            WritingStyleStore.shared.add(body)
        }
    }
}
