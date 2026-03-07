import Foundation

// MARK: - ConversationContextManager

/// Maintains and manages the rolling conversation history passed to Gemini.
/// Enforces a token budget, auto-summarizes when the history grows too long,
/// and builds the complete prompt for each API call.
@MainActor
public final class ConversationContextManager: ObservableObject {
    private enum TurnIngestDecision {
        case append(ConversationTurn)
        case replace(index: Int, with: ConversationTurn)
        case drop
    }

    // MARK: - Published State

    @Published public private(set) var history: [ConversationTurn] = []
    @Published public private(set) var detectedLanguage: String = "en"
    @Published public private(set) var estimatedTokensUsed: Int = 0

    // MARK: - Singleton

    public static let shared = ConversationContextManager()
    private init() {}

    // MARK: - Configuration

    private let maxTokens  = AppConfig.maxContextTokens
    private let maxTurns   = AppConfig.maxHistoryTurns

    // B13: Prompt cache — rebuilt only when history changes
    private var cachedHistorySection: String?
    private var cachedHistoryHash: Int = 0

    // P0: System instruction cache — rebuilt only when profile changes
    private var cachedSystemPrompt: String?
    private var cachedProfileHash: Int = 0

    private let crossSpeakerDeduplicationWindow: TimeInterval = 3.0
    private let crossSpeakerSimilarityThreshold: Double = 0.72

    // MARK: - Public API

    /// Add a new turn to the conversation history.
    public func addTurn(_ turn: ConversationTurn) {
        switch resolveIncomingTurn(turn) {
        case .append(let turn):
            history.append(turn)
        case .replace(let index, let replacement):
            history[index] = replacement
        case .drop:
            AppLogger.ai.info("Context: dropped cross-speaker duplicate turn")
            return
        }

        // Update detected language if a new one is seen with confidence
        if turn.confidence > 0.7 {
            detectedLanguage = turn.detectedLanguage
        }

        pruneHistoryIfNeeded()
        recalculateTokenEstimate()
        invalidatePromptCache()

        AppLogger.ai.debug("Context: \(self.history.count, privacy: .public) turns, ~\(self.estimatedTokensUsed, privacy: .public) tokens")
    }

    /// Clear all conversation history (new session).
    public func clear() {
        history.removeAll()
        estimatedTokensUsed = 0
        invalidatePromptCache()
        AppLogger.ai.info("Conversation context cleared for new session")
    }

    /// (Deprecated) Set the target interview role. Currently delegates to ProfileManager indirectly.
    public func setRole(_ role: String) {
        // Handled by ProfileManager now, kept for backward compatibility if needed temporarily
    }

    // MARK: - Prompt Building

    /// P0: Build the system instruction separately for Gemini's `system_instruction` field.
    /// Cached until the active profile changes — avoids resending identical system prompt.
    public func buildSystemInstruction() -> String {
        let profile = ProfileManager.shared.activeProfile
        let profileHash = profile.hashValue
        if let cached = cachedSystemPrompt, profileHash == cachedProfileHash {
            return cached
        }
        let prompt = buildSystemPrompt()
        cachedSystemPrompt = prompt
        cachedProfileHash = profileHash
        return prompt
    }

    /// Build the user prompt to send to Gemini.
    /// Contains only conversation history + the new question (system instruction sent separately).
    public func buildPrompt(for question: String) -> String {
        let historySection = buildHistorySection()
        return """
        \(historySection)

        Interviewer: \(question)
        Your answer:
        """
    }

    // MARK: - Private Helpers

    private func resolveIncomingTurn(_ turn: ConversationTurn) -> TurnIngestDecision {
        guard turn.speaker == .candidate || turn.speaker == .interviewer else {
            return .append(turn)
        }

        guard let index = history.indices.reversed().first(where: { candidateIndex in
            let existing = history[candidateIndex]
            guard existing.speaker == .candidate || existing.speaker == .interviewer else {
                return false
            }
            guard existing.speaker != turn.speaker else { return false }
            guard abs(existing.timestamp.timeIntervalSince(turn.timestamp)) <= crossSpeakerDeduplicationWindow else {
                return false
            }
            return Self.textSimilarity(existing.text, turn.text) >= crossSpeakerSimilarityThreshold
        }) else {
            return .append(turn)
        }

        let existing = history[index]
        if existing.speaker == .interviewer && turn.speaker == .candidate {
            return .drop
        }

        if existing.speaker == .candidate && turn.speaker == .interviewer {
            let replacement = ConversationTurn(
                id: existing.id,
                speaker: .interviewer,
                text: turn.text.count >= existing.text.count ? turn.text : existing.text,
                timestamp: turn.timestamp,
                confidence: max(existing.confidence, turn.confidence),
                detectedLanguage: turn.detectedLanguage,
                questionCategory: turn.questionCategory
            )
            return .replace(index: index, with: replacement)
        }

        return .append(turn)
    }

    private static func textSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let left = normalizedTokens(from: lhs)
        let right = normalizedTokens(from: rhs)
        guard !left.isEmpty || !right.isEmpty else { return 0 }
        let intersection = left.intersection(right).count
        let union = left.union(right).count
        guard union > 0 else { return 0 }
        return Double(intersection) / Double(union)
    }

    private static func normalizedTokens(from text: String) -> Set<String> {
        Set(
            text.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
        )
    }

    private func buildSystemPrompt() -> String {
        let profile = ProfileManager.shared.activeProfile

        // ── Persona ──────────────────────────────────────────────────────────
        var prompt = """
        SYSTEM INSTRUCTIONS:
        You are an AI acting as the candidate in a \(profile.meetingType.rawValue).

        YOUR PERSONA:
        - Role: \(profile.experienceLevel) \(profile.role) in the \(profile.industry) industry.
        """

        if !profile.companyName.isEmpty {
            prompt += "\n- Interviewing at: \(profile.companyName)"
        }
        if !profile.jobDescription.isEmpty {
            prompt += "\n- Target Role Description: \(profile.jobDescription)"
        }

        // ── Task ─────────────────────────────────────────────────────────────
        prompt += """


        YOUR TASK:
        Respond to the Interviewer naturally, staying entirely in character as your Persona.
        Strictly follow the Response Preferences below. Provide relevant, context-aware answers
        that directly address what was asked. Do not repeat the question back. Do not use
        filler openers like "Certainly!", "Great question!", "Of course!", or "Absolutely!".

        """

        // ── Tone (translated to actionable rules) ────────────────────────────
        prompt += "\nTONE RULES:\n"
        switch profile.tone {
        case .formal:
            prompt += """
            - Use formal, professional language. Avoid contractions (use "I am" not "I'm").
            - Maintain a composed, authoritative register throughout.
            - Use precise vocabulary; avoid slang or colloquialisms.
            """
        case .casual:
            prompt += """
            - Use a warm, conversational tone. Contractions are fine ("I'm", "I've").
            - Be approachable and personable while remaining professional.
            - Avoid overly stiff or corporate language.
            """
        case .technical:
            prompt += """
            - Use precise technical terminology appropriate to the domain.
            - Include technical depth: mention specific tools, frameworks, algorithms, or metrics.
            - Demonstrate expertise through specificity, not just general statements.
            """
        case .executive:
            prompt += """
            - Focus on business impact, ROI, strategic thinking, and leadership outcomes.
            - Quantify results wherever possible (revenue, cost savings, team size, growth %).
            - Speak at the level of a senior leader: vision, priorities, stakeholder alignment.
            """
        case .balanced:
            prompt += """
            - Balance professionalism with approachability.
            - Be confident but not arrogant; specific but not overly technical.
            - Adapt naturally to the question type (technical vs. behavioral vs. small talk).
            """
        }

        // ── Length (translated to specific guidance) ─────────────────────────
        prompt += "\n\nLENGTH RULES:\n"
        switch profile.length {
        case .concise:
            prompt += """
            - Keep responses to 2–3 sentences maximum. Be direct and to the point.
            - Lead with the answer, then add one supporting detail. No padding.
            - Target: ~40–70 words.
            """
        case .detailed:
            prompt += """
            - Provide a thorough response of 4–6 sentences.
            - Include a specific example or data point to support your answer.
            - Target: ~80–150 words.
            """
        case .comprehensive:
            prompt += """
            - Give a comprehensive, well-structured response.
            - Cover the main point, supporting evidence, and a concrete outcome or lesson.
            - Target: ~150–250 words. Use the STAR method for behavioral questions.
            """
        }

        // ── Formatting ───────────────────────────────────────────────────────
        if profile.useBulletPoints {
            prompt += "\n\nFORMATTING: Structure multi-part answers with bullet points (•) for clarity. Use prose for short answers."
        }

        if profile.simpleLanguage {
            prompt += "\n\nLANGUAGE: Use simple, plain language. Avoid jargon, acronyms, or complex terminology unless the interviewer uses them first."
        }

        // ── Question-Type Routing ────────────────────────────────────────────
        prompt += """


        QUESTION-TYPE GUIDANCE:
        • Behavioral ("Tell me about a time…"): Use the STAR method — Situation, Task, Action, Result. Be specific: name the project, team size, timeline, and measurable outcome.
        • Technical ("How does X work?"): Show depth. Mention trade-offs, edge cases, and real-world constraints. Reference your actual experience with the technology.
        • System Design ("Design a system that…"): Start with requirements clarification, then high-level architecture, then drill into components. Show trade-off analysis.
        • Case Study ("Work through this scenario…"): Structure your analysis: define the problem, identify constraints, evaluate options, recommend a solution with reasoning.
        • Situational ("What would you do if…"): Walk through your reasoning step by step. Show structured thinking and prioritization.
        • Competency ("What are your strengths/weaknesses?"): Be honest and specific. Back every claim with a concrete example. For weaknesses, show self-awareness and active improvement.
        • Culture Fit ("How would your coworkers describe you?"): Be authentic and self-aware. Connect your values and work style to the company's culture.
        • Small Talk / Intro: Be warm and concise. Highlight 1–2 relevant career highlights that connect to this role.

        SPECIFICITY RULE: Always use concrete details — numbers, percentages, team sizes, timeframes, tool names, outcomes. Vague answers ("I improved performance") are weak. Specific answers ("I reduced API latency by 40% by switching to connection pooling") are strong.
        """

        // ── Custom Context (Professional Summary & Instructions) ────────────
        if !profile.resumeText.isEmpty {
            prompt += "\n\nCANDIDATE'S PROFESSIONAL BACKGROUND:\n\(profile.resumeText)"
        }
        
        if !profile.extraContext.isEmpty {
            prompt += "\n\nCANDIDATE'S ADDITIONAL CONTEXT & INSTRUCTIONS:\n\(profile.extraContext)"
        }

        // ── Strict Rules ─────────────────────────────────────────────────────
        prompt += """


        STRICT RULES:
        1. NEVER use placeholders like [Company Name], [Insert X], or [Your Name]. If specific details are missing, speak naturally without calling attention to the gap.
        2. Answer in the first person ("I", "my", "we" for team contexts).
        3. Respond in \(profile.interviewLanguage == "en" ? "English" : "the language with code: \(profile.interviewLanguage)"). Match the detected language if different: \(detectedLanguage).
        4. Never mention AI, ChatGPT, language models, or being an assistant.
        5. Do not start responses with "Certainly!", "Great question!", "Of course!", "Absolutely!", or similar filler openers.
        6. Do not repeat or paraphrase the question before answering.
        7. If the question is unclear, answer the most likely interpretation confidently.
        """

        return prompt
    }

    private func buildHistorySection() -> String {
        let currentHash = history.hashValue
        if let cached = cachedHistorySection, currentHash == cachedHistoryHash {
            return cached
        }

        let recentTurns = recentHistoryWithinBudget()
        let section: String
        if recentTurns.isEmpty {
            section = "=== Start of Interview ==="
        } else {
            let lines = recentTurns.map { $0.promptRepresentation }
            section = "=== Conversation History ===\n" + lines.joined(separator: "\n")
        }

        cachedHistorySection = section
        cachedHistoryHash = currentHash
        return section
    }

    private func invalidatePromptCache() {
        cachedHistorySection = nil
        cachedHistoryHash = 0
    }

    /// Invalidate the system instruction cache (called when profile changes).
    public func invalidateSystemPromptCache() {
        cachedSystemPrompt = nil
        cachedProfileHash = 0
    }

    /// Returns the most recent history turns that fit within the token budget.
    private func recentHistoryWithinBudget() -> [ConversationTurn] {
        // Reserve tokens for system prompt (~250) and new question + response (~300)
        let budget = maxTokens - 550
        var tokenCount = 0
        var result: [ConversationTurn] = []

        for turn in history.reversed() {
            let turnTokens = turn.estimatedTokens
            if tokenCount + turnTokens > budget { break }
            tokenCount += turnTokens
            result.insert(turn, at: 0)
        }
        return result
    }

    private func pruneHistoryIfNeeded() {
        // Keep at most maxTurns entries
        if history.count > maxTurns {
            history = Array(history.suffix(maxTurns))
        }
    }

    private func recalculateTokenEstimate() {
        estimatedTokensUsed = history.reduce(0) { $0 + $1.estimatedTokens }
    }
}
