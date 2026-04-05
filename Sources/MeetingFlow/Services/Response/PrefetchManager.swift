import Foundation

private struct FollowUpGenerationEnvelope: Decodable {
    let suggestions: [FollowUpGenerationItem]
}

private struct FollowUpGenerationItem: Decodable {
    let question: String
    let answer: String
}

private struct SilenceSuggestionEnvelope: Decodable {
    let suggestions: [SilenceSuggestionItem]
}

private struct SilenceSuggestionItem: Decodable {
    let text: String
    let kind: SilenceSuggestion.Kind
}

private struct FollowUpSuggestionCacheEntry {
    let suggestions: [String]
    let createdAt: Date

    var isExpired: Bool {
        Date().timeIntervalSince(createdAt) > AppConfig.followUpSuggestionCacheTTLSeconds
    }
}

private struct SilenceSuggestionCacheEntry {
    let suggestions: [SilenceSuggestion]
    let createdAt: Date

    var isExpired: Bool {
        Date().timeIntervalSince(createdAt) > AppConfig.followUpSuggestionCacheTTLSeconds
    }
}

private enum SilenceSuggestionError: Error {
    case timeout
}

// MARK: - PrefetchManager

/// Orchestrates background pre-fetching of predicted follow-up answers.
/// After each response delivery, uses `FollowUpPredictor` to anticipate
/// the next questions and pre-populates the `ResponseCache`.
///
/// Respects memory pressure and cancels in-flight prefetches on new questions.
public actor PrefetchManager {

    // MARK: - Singleton

    public static let shared = PrefetchManager()

    // MARK: - State

    private var activeTasks: [String: Task<Void, Never>] = [:]
    private var isPaused: Bool = false
    private var latestSuggestions: [String] = []
    private var latestSilenceSuggestions: [SilenceSuggestion] = []
    private var latestFingerprint: String?
    private var suggestionCache: [String: FollowUpSuggestionCacheEntry] = [:]
    private var silenceSuggestionCache: [String: SilenceSuggestionCacheEntry] = [:]

    // Hit rate tracking
    private var totalPrefetched: Int = 0
    private var prefetchHits: Int = 0

    // MARK: - Dependencies

    private let predictor = FollowUpPredictor.shared
    private let cache = ResponseCache.shared
    private let apiClient = GeminiAPIClient.shared

    // MARK: - Init

    private init() {}

    // MARK: - Public API

    /// Prefetch likely follow-up answers after a question has been answered.
    /// P1: Uses batch API call to combine predictions into single request.
    public func prefetchFollowUps(
        for question: String,
        category: QuestionCategory,
        history: [ConversationTurn] = [],
        profile: UserProfile = .init()
    ) async {
        let fallbackSuggestions = predictor.predict(
            category: category,
            history: history,
            role: profile.role,
            meetingType: profile.meetingType,
            maxResults: AppConfig.prefetchMaxConcurrent
        )
        latestSuggestions = fallbackSuggestions

        guard !isPaused else {
            AppLogger.cache.debug("PrefetchManager: paused (memory pressure), skipping")
            return
        }

        guard HardwareInfo.current.canPrefetch else {
            AppLogger.cache.debug("PrefetchManager: device cannot prefetch, skipping")
            return
        }

        // Cancel any in-flight prefetches from previous question
        cancelAll()

        let predictions = predictor.predict(
            category: category,
            history: history,
            role: profile.role,
            meetingType: profile.meetingType,
            maxResults: AppConfig.prefetchMaxConcurrent
        )

        // P1: One cheap call generates grounded follow-up questions and their prefetched answers.
        let task = Task.detached(priority: .utility) {
            await self.executeBatchPrefetch(
                sourceQuestion: question,
                category: category,
                history: history,
                profile: profile,
                fallbackSuggestions: predictions
            )
        }
        activeTasks["batch"] = task
    }

    /// Latest generated follow-up questions for the active conversation.
    public func getLatestSuggestions() -> [String] {
        latestSuggestions
    }

    /// Clear any cached suggestions when a new session starts.
    public func clearSuggestions() {
        latestSuggestions.removeAll()
        latestSilenceSuggestions.removeAll()
        latestFingerprint = nil
        suggestionCache.removeAll()
        silenceSuggestionCache.removeAll()
        cancelAll()
    }

    public func invalidateCurrentSuggestions() {
        latestSuggestions.removeAll()
        latestSilenceSuggestions.removeAll()
        latestFingerprint = nil
        cancelAll()
    }

    public func suggestionsForSilence(
        snapshot: FollowUpContextSnapshot,
        profile: UserProfile,
        maxResults: Int = AppConfig.prefetchMaxConcurrent
    ) async -> [SilenceSuggestion] {
        pruneSuggestionCache()

        guard snapshot.hasCandidateParticipation else {
            latestSilenceSuggestions = []
            latestFingerprint = nil
            return []
        }

        let fingerprint = snapshot.fingerprint
        latestFingerprint = fingerprint

        if let cached = silenceSuggestionCache[fingerprint], !cached.isExpired {
            latestSilenceSuggestions = cached.suggestions
            return Array(cached.suggestions.prefix(maxResults))
        }

        let fallback = predictor.predictSilenceSuggestions(
            snapshot: snapshot,
            role: profile.role,
            meetingType: profile.meetingType,
            maxResults: maxResults
        )
        latestSilenceSuggestions = []

        guard !isPaused, HardwareInfo.current.canPrefetch else {
            latestSilenceSuggestions = fallback
            return fallback
        }

        do {
            let generated = try await generateSilenceSuggestionsWithTimeout(
                snapshot: snapshot,
                profile: profile,
                maxResults: maxResults
            )

            guard latestFingerprint == fingerprint else {
                return []
            }

            if !generated.isEmpty {
                let aiSuggestions = Array(generated.prefix(maxResults))
                latestSilenceSuggestions = aiSuggestions
                silenceSuggestionCache[fingerprint] = SilenceSuggestionCacheEntry(suggestions: aiSuggestions, createdAt: Date())
                return aiSuggestions
            }

            latestSilenceSuggestions = fallback
            return fallback
        } catch SilenceSuggestionError.timeout {
            guard latestFingerprint == fingerprint else {
                return []
            }

            latestSilenceSuggestions = fallback
            return fallback
        } catch is CancellationError {
            return []
        } catch {
            AppLogger.logError(error, context: "PrefetchManager.suggestionsForSilence", logger: AppLogger.cache)

            guard latestFingerprint == fingerprint else {
                return []
            }

            latestSilenceSuggestions = fallback
            return fallback
        }
    }

    /// Record a prefetch hit (the prefetched answer was actually used).
    public func recordHit(for key: String) {
        prefetchHits += 1
        EventBus.shared.publish(.prefetchCompleted(questionKey: key, hit: true))
        Task {
            await PerformanceProfiler.shared.recordPrefetchResult(hit: true)
        }
    }

    /// Cancel all in-flight prefetch tasks.
    public func cancelAll() {
        for (_, task) in activeTasks {
            task.cancel()
        }
        activeTasks.removeAll()
    }

    /// Pause prefetching (called during memory pressure).
    public func pause() {
        isPaused = true
        cancelAll()
        AppLogger.cache.info("PrefetchManager: paused")
    }

    /// Resume prefetching.
    public func resume() {
        isPaused = false
        AppLogger.cache.info("PrefetchManager: resumed")
    }

    /// Current prefetch hit rate as a percentage.
    public var hitRatePercent: Double {
        guard totalPrefetched > 0 else { return 0 }
        return Double(prefetchHits) / Double(totalPrefetched) * 100.0
    }

    // MARK: - Private

    /// P1: Batch prefetch — combines multiple predictions into a single API call.
    private func executeBatchPrefetch(
        sourceQuestion: String,
        category: QuestionCategory,
        history: [ConversationTurn],
        profile: UserProfile,
        fallbackSuggestions: [String]
    ) async {
        let start = Date()
        let snapshot = FollowUpContextAnalyzer.snapshot(from: history)

        do {
            let prompt = buildGenerationPrompt(
                snapshot: snapshot,
                profile: profile,
                maxResults: AppConfig.prefetchMaxConcurrent
            )

            let response = try await apiClient.generateResponse(
                prompt: prompt,
                systemInstruction: generationSystemInstruction(profile: profile),
                model: AppConfig.followUpGenerationModel,
                temperature: 0.2,
                maxOutputTokens: AppConfig.followUpGenerationMaxOutputTokens
            )

            try Task.checkCancellation()

            let generated = parseGeneratedFollowUps(response)
            let effectiveItems = generated.isEmpty
                ? fallbackSuggestions.map { FollowUpGenerationItem(question: $0, answer: "") }
                : Array(generated.prefix(AppConfig.prefetchMaxConcurrent))
            latestSuggestions = effectiveItems.map(\.question)

            var storedCount = 0
            for prediction in effectiveItems {
                guard !prediction.answer.isEmpty else { continue }

                let predictedTurn = ConversationTurn(
                    speaker: .interviewer,
                    text: prediction.question,
                    confidence: 1.0,
                    detectedLanguage: profile.interviewLanguage,
                    questionCategory: category,
                    utteranceIntent: .question
                )
                let policy = AdaptiveResponsePolicy.resolve(for: predictedTurn, profile: profile)

                await cache.set(
                    question: prediction.question,
                    profile: profile,
                    category: category,
                    policy: policy,
                    answer: prediction.answer,
                    model: AppConfig.followUpGenerationModel,
                    confidence: 0.7,
                    storedCategory: category
                )
                totalPrefetched += 1
                storedCount += 1
            }

            if storedCount > 0 {
                await PerformanceProfiler.shared.recordPrefetchResult(hit: false, count: storedCount)
            }

            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            await PerformanceProfiler.shared.record(.prefetchLatency, valueMs: Double(elapsed))
            AppLogger.cache.info("PrefetchManager: refreshed \(effectiveItems.count, privacy: .public) follow-ups in \(elapsed, privacy: .public)ms")

        } catch is CancellationError {
            // Normal: cancelled because a new question arrived
        } catch {
            AppLogger.logError(error, context: "PrefetchManager.batchPrefetch", logger: AppLogger.cache)
        }

        activeTasks.removeValue(forKey: "batch")
    }

    private func generateSilenceSuggestions(
        snapshot: FollowUpContextSnapshot,
        profile: UserProfile,
        maxResults: Int
    ) async throws -> [SilenceSuggestion] {
        let start = Date()
        let prompt = buildSilenceGenerationPrompt(
            snapshot: snapshot,
            profile: profile,
            maxResults: maxResults
        )

        let response = try await apiClient.generateResponse(
            prompt: prompt,
            systemInstruction: generationSystemInstruction(profile: profile),
            model: AppConfig.followUpGenerationModel,
            temperature: 0.2,
            maxOutputTokens: AppConfig.followUpGenerationMaxOutputTokens
        )

        let generated = parseGeneratedSilenceSuggestions(response)
            .filter { !$0.text.isEmpty }

        let elapsed = Int(Date().timeIntervalSince(start) * 1000)
        await PerformanceProfiler.shared.record(.prefetchLatency, valueMs: Double(elapsed))
        AppLogger.cache.info("PrefetchManager: generated \(generated.count, privacy: .public) silence-time follow-ups in \(elapsed, privacy: .public)ms")
        return Array(generated.prefix(maxResults))
    }

    private func generateSilenceSuggestionsWithTimeout(
        snapshot: FollowUpContextSnapshot,
        profile: UserProfile,
        maxResults: Int
    ) async throws -> [SilenceSuggestion] {
        try await withThrowingTaskGroup(of: [SilenceSuggestion].self) { group in
            group.addTask {
                try await self.generateSilenceSuggestions(
                    snapshot: snapshot,
                    profile: profile,
                    maxResults: maxResults
                )
            }
            group.addTask {
                let timeout = UInt64(AppConfig.followUpSuggestionAITimeoutSeconds * 1_000_000_000)
                try await Task.sleep(nanoseconds: timeout)
                throw SilenceSuggestionError.timeout
            }

            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                return []
            }
            return first
        }
    }

    private func buildSilenceGenerationPrompt(
        snapshot: FollowUpContextSnapshot,
        profile: UserProfile,
        maxResults: Int
    ) -> String {
        let recentHistory = snapshot.recentTurns
            .map(\.promptRepresentation)
            .joined(separator: "\n")

        var profileLines = [
            "Meeting Type: \(profile.meetingType.displayName)",
            "Role: \(profile.role)",
            "Industry: \(profile.industry)",
            "Experience Level: \(profile.experienceLevel)",
            "CandidateHasSpoken: \(snapshot.hasCandidateParticipation ? "yes" : "no")"
        ]

        if !profile.companyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            profileLines.append("Company: \(profile.companyName)")
        }
        if !snapshot.anchorTerms.isEmpty {
            profileLines.append("Current Topic Hints: \(snapshot.anchorTerms.prefix(4).joined(separator: ", "))")
        }

        let directive = profile.meetingType == .interview
            ? "Generate exactly \(maxResults) short candidate questions the user could naturally ask next."
            : "Generate up to \(maxResults) natural next utterances for the user. Each suggestion may be a reply, clarification, or question."

        let kindRule = profile.meetingType == .interview
            ? "- Every suggestion kind must be `question`."
            : "- Pick the most natural kind for the moment: `reply`, `clarification`, or `question`."

        return """
        \(directive)

        Requirements:
        - Base every suggestion on the actual conversation context below.
        - Use the latest meaningful turn as the main anchor.
        - If the candidate has not spoken yet, return an empty array.
        - If the context is too thin, return fewer suggestions or an empty array instead of generic filler.
        - Only include details that are present in the conversation or profile.
        - Keep each suggestion short, natural, and specific.
        \(kindRule)

        Return strict JSON only:
        {"suggestions":[{"text":"...","kind":"reply|clarification|question"}]}

        Active Profile:
        \(profileLines.joined(separator: "\n"))

        Focus Turn Speaker: \(snapshot.focusTurn?.speaker.rawValue ?? "unknown")
        Focus Turn Category: \(snapshot.categoryHint.rawValue)
        Focus Turn: \(snapshot.focusTurn?.text ?? "No focus turn.")

        Recent Conversation:
        \(recentHistory.isEmpty ? "No recent history." : recentHistory)
        """
    }

    private func buildGenerationPrompt(
        snapshot: FollowUpContextSnapshot,
        profile: UserProfile,
        maxResults: Int
    ) -> String {
        let recentHistory = snapshot.recentTurns
            .map(\.promptRepresentation)
            .joined(separator: "\n")

        var profileLines = [
            "Meeting Type: \(profile.meetingType.displayName)",
            "Role: \(profile.role)",
            "Industry: \(profile.industry)",
            "Experience Level: \(profile.experienceLevel)",
        ]

        if !profile.companyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            profileLines.append("Company: \(profile.companyName)")
        }
        if !profile.extraContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            profileLines.append("Extra Context: \(condensed(profile.extraContext, limit: 220))")
        }
        if !profile.jobDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            profileLines.append("Job Context: \(condensed(profile.jobDescription, limit: 260))")
        }
        if !snapshot.anchorTerms.isEmpty {
            profileLines.append("Current Topic Hints: \(snapshot.anchorTerms.prefix(4).joined(separator: ", "))")
        }

        return """
        Generate exactly \(maxResults) follow-up questions the user could naturally ask next in this real conversation.

        Requirements:
        - Base every question on the actual conversation context below.
        - Do not use random generic question-bank items unless the context is genuinely thin.
        - Questions must be short, natural, and specific.
        - Fit the active meeting type.
        - Avoid repeating the same topic.
        - Only include details that are present in the conversation or profile.
        - Use the latest meaningful turn as the main anchor.
        - If the context is too thin, return fewer questions instead of generic filler.

        Return strict JSON only:
        {"suggestions":[{"question":"...","answer":""}]}

        Active Profile:
        \(profileLines.joined(separator: "\n"))

        Focus Turn Speaker: \(snapshot.focusTurn?.speaker.rawValue ?? "unknown")
        Focus Turn Category: \(snapshot.categoryHint.rawValue)
        Focus Turn: \(snapshot.focusTurn?.text ?? "No focus turn.")

        Recent Conversation:
        \(recentHistory.isEmpty ? "No recent history." : recentHistory)
        """
    }

    private func generationSystemInstruction(profile: UserProfile) -> String {
        let brevityHint: String
        switch profile.length {
        case .concise:
            brevityHint = "Keep suggested answers compact and easy to say aloud. Default to 1-2 short sentences unless the prompt clearly needs more."
        case .detailed:
            brevityHint = "Keep suggested answers focused and natural. Give enough context to be useful, but avoid long paragraphs."
        case .comprehensive:
            brevityHint = "Stay complete when needed, but do not over-answer short or social prompts."
        }

        return """
        You generate grounded follow-up questions for a live \(profile.meetingType.displayName.lowercased()) conversation.
        Prefer the most recent discussion topic, constraints, decisions, tools, goals, blockers, and metrics.
        Match a \(profile.tone.displayName.lowercased()) speaking style.
        \(brevityHint)
        Keep output compact and return valid JSON only.
        """
    }

    private func parseGeneratedFollowUps(_ response: String) -> [FollowUpGenerationItem] {
        guard let jsonData = extractJSONObject(from: response) else { return [] }

        do {
            let envelope = try JSONDecoder().decode(FollowUpGenerationEnvelope.self, from: jsonData)
            return envelope.suggestions.compactMap { item in
                let question = sanitize(item.question, maxLength: 140)
                let answer = sanitize(item.answer, maxLength: 280)
                guard !question.isEmpty else { return nil }
                return FollowUpGenerationItem(question: question, answer: answer)
            }
        } catch {
            AppLogger.logError(error, context: "PrefetchManager.parseGeneratedFollowUps", logger: AppLogger.cache)
            return []
        }
    }

    private func parseGeneratedSilenceSuggestions(_ response: String) -> [SilenceSuggestion] {
        guard let jsonData = extractJSONObject(from: response) else { return [] }

        do {
            let envelope = try JSONDecoder().decode(SilenceSuggestionEnvelope.self, from: jsonData)
            return envelope.suggestions.compactMap { item in
                let text = sanitize(item.text, maxLength: 140)
                guard !text.isEmpty else { return nil }
                return SilenceSuggestion(text: text, kind: item.kind)
            }
        } catch {
            AppLogger.logError(error, context: "PrefetchManager.parseGeneratedSilenceSuggestions", logger: AppLogger.cache)
            return []
        }
    }

    private func extractJSONObject(from text: String) -> Data? {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}")
        else {
            return nil
        }

        let jsonText = String(text[start...end])
        return jsonText.data(using: .utf8)
    }

    private func sanitize(_ text: String, maxLength: Int) -> String {
        let cleaned = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        guard cleaned.count > maxLength else { return cleaned }
        return String(cleaned.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func condensed(_ text: String, limit: Int) -> String {
        let flattened = text
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard flattened.count > limit else { return flattened }
        return String(flattened.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func pruneSuggestionCache() {
        suggestionCache = suggestionCache.filter { !$0.value.isExpired }
        silenceSuggestionCache = silenceSuggestionCache.filter { !$0.value.isExpired }
    }
}
