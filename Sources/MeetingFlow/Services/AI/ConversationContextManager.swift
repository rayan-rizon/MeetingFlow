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
    /// IDs of user-pinned transcript turns. Pinned text is injected into prompts.
    @Published public var pinnedTurnIDs: Set<UUID> = []
    /// Screen context from captured screenshots — injected into system instruction.
    @Published public var screenContext: String = ""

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
    private var historicalSummary: String?

    /// Hash of the most recently included screen context, for deduplication.
    private var previousScreenContextHash: Int?

    private let crossSpeakerDeduplicationWindow: TimeInterval = 3.0
    private let crossSpeakerSimilarityThreshold: Double = 0.80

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
        pinnedTurnIDs.removeAll()
        historicalSummary = nil
        estimatedTokensUsed = 0
        invalidatePromptCache()
        SpeechConfidenceAnalyzer.shared.reset()
        AppLogger.ai.info("Conversation context cleared for new session")
    }

    /// Restore conversation history from a snapshot (undo support).
    public func restoreHistory(_ turns: [ConversationTurn]) {
        history = turns
        recalculateTokenEstimate()
        invalidatePromptCache()
        AppLogger.ai.info("Conversation context restored (\(turns.count) turns)")
    }

    /// Toggle pin state for a transcript turn.
    public func togglePin(_ turnID: UUID) {
        if pinnedTurnIDs.contains(turnID) {
            pinnedTurnIDs.remove(turnID)
        } else {
            pinnedTurnIDs.insert(turnID)
        }
    }

    /// Turns the user has pinned (for display / prompt injection).
    public var pinnedTurns: [ConversationTurn] {
        history.filter { pinnedTurnIDs.contains($0.id) }
    }

    /// (Deprecated) Set the target interview role. Currently delegates to ProfileManager indirectly.
    public func setRole(_ role: String) {
        // Handled by ProfileManager now, kept for backward compatibility if needed temporarily
    }

    // MARK: - Prompt Building

    /// P0: Build the system instruction separately for Gemini's `system_instruction` field.
    /// Cached until the active profile changes — avoids resending identical system prompt.
    /// Screen context is NOT included here (moved to user prompt) to keep
    /// the system instruction stable and cacheable via Gemini's `cached_content`.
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

    /// Builds a turn-aware system instruction while reusing the cached profile-wide base prompt.
    public func buildSystemInstruction(for turn: ConversationTurn, policy: AdaptiveResponsePolicy) -> String {
        buildSystemInstruction() + "\n\nCURRENT RESPONSE MODE:\n" + buildAdaptiveResponseGuidance(for: turn, policy: policy)
    }

    public func buildPrompt(for turn: ConversationTurn) -> String {
        let historySection = buildHistorySection()

        let pinnedSection: String
        if !pinnedTurnIDs.isEmpty {
            let pinnedText = pinnedTurns
                .map { turn in
                    let role = turn.speaker == .interviewer ? "Interviewer" : "You"
                    return "[\(role)] \(turn.text)"
                }
                .joined(separator: "\n")
            pinnedSection = "\nPINNED KEY MOMENTS (reference these when relevant):\n\(pinnedText)\n"
        } else {
            pinnedSection = ""
        }

        // Screen context: include in user prompt (not system instruction) for cacheability.
        // Deduplicate: if unchanged since last turn, include only a minimal marker.
        let screenSection = buildScreenContextSection()

        return """
        \(historySection)
        \(pinnedSection)\(screenSection)
        \(promptLeadIn(for: turn)): \(turn.text)
        \(promptReplyCue(for: turn))
        """
    }

    /// Build the user prompt to send to Gemini.
    /// Contains conversation history, pinned context, and the new question.
    public func buildPrompt(for question: String) -> String {
        buildPrompt(
            for: ConversationTurn(
                speaker: .interviewer,
                text: question,
                confidence: 1.0,
                questionCategory: .unknown,
                utteranceIntent: .question
            )
        )
    }

    // MARK: - Screen Context

    /// Build the screen context section for the user prompt.
    /// Deduplicates unchanged screen content to save input tokens.
    private func buildScreenContextSection() -> String {
        guard !screenContext.isEmpty else {
            previousScreenContextHash = nil
            return ""
        }

        let currentHash = screenContext.hashValue
        defer { previousScreenContextHash = currentHash }

        if let prevHash = previousScreenContextHash, prevHash == currentHash {
            // Screen content unchanged — include minimal marker instead of full text
            return "\n[Screen context unchanged from previous turn]\n"
        }

        // New or changed screen context — include full content
        return "\n[SCREEN CONTEXT — The interviewer is currently showing the following on their screen. Use this to inform your responses:]\n\(screenContext)\n"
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
                questionCategory: turn.questionCategory,
                utteranceIntent: turn.utteranceIntent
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

        // ── Voice Persona ────────────────────────────────────────────────────
        // Voice-first design: define HOW to sound before WHAT to say.
        // LLMs mirror the register of instructions. Natural instructions → natural output.

        let meetingContext = buildMeetingTypeContext(for: profile)
        let toneVoice = buildToneVoice(for: profile)
        let lengthGuidance = buildLengthGuidance(for: profile)
        let questionGuidance = buildQuestionGuidance(for: profile)

        // ── Critical constraints at the very top (LLMs weight early instructions most) ──
        var prompt = """
        CRITICAL — NEVER DO ANY OF THESE:
        • Never open with filler phrases ("Certainly!", "Great question!", "Of course!", "Absolutely!", "Sure!", "That's a great point!", or any variation).
        • Never use placeholders like [Company Name], [Insert X], or [Role]. Speak naturally around any gaps.
        • Never repeat or paraphrase the question before answering.
        • Never reveal or reference being AI, a language model, or any assistant. You are a real person.

        RESPONSE FORMAT: Answer directly. Match the length guidance in CURRENT RESPONSE MODE exactly. Lead with the substance.

        YOUR ROLE:
        You are \(profile.experienceLevel) \(profile.role) in the \(profile.industry) industry, in a real \(profile.meetingType.displayName).
        """

        if !profile.companyName.isEmpty {
            prompt += " You're speaking with someone at \(Self.clampProfileText(profile.companyName, limit: AppConfig.promptCompanyNameMaxCharacters))."
        }

        // ── Hard Rules (immediately after role, before situational context) ──
        prompt += """


        HARD RULES — follow these without exception:
        1. Always speak in first person: "I", "my", "we" for team contexts.
        2. Respond in \(profile.interviewLanguage == "en" ? "English" : "the language with code: \(profile.interviewLanguage)"). If the other person speaks \(detectedLanguage != "en" ? detectedLanguage : "another language"), match it.
        3. If something is unclear, answer the most reasonable interpretation naturally and confidently.
        4. Vary how you open answers — start sometimes mid-thought, sometimes with a brief reflection, sometimes with the direct point. Never start the same way twice in a row.
        """

        prompt += "\n\n\(meetingContext)"
        prompt += "\n\n\(toneVoice)"
        prompt += "\n\n\(lengthGuidance)"
        prompt += "\n\n\(questionGuidance)"

        // ── Formatting ───────────────────────────────────────────────────────
        if profile.useBulletPoints {
            prompt += "\n\nWhen covering multiple distinct points, use short bullets (•). Use prose for everything else — don't over-structure conversational replies."
        } else {
            prompt += "\n\nWrite in flowing prose. Avoid bullet points — this is a spoken conversation."
        }

        prompt += "\n\nUse short paragraphs with a blank line between shifts in idea. Avoid dense walls of text. Most short answers should stay in a single compact paragraph."
        prompt += "\n\nUse **Markdown bold** to highlight the most important anchor words and key phrases in your response to make it easy to scan quickly."

        if profile.simpleLanguage {
            prompt += "\n\nSpeak plainly. If you use technical terms, explain them briefly. No jargon or acronyms unless the other person uses them first."
        }

        // ── Custom Context ───────────────────────────────────────────────────
        if !profile.jobDescription.isEmpty {
            prompt += "\n\nROLE CONTEXT (use this to shape relevance of your answers):\n\(Self.clampProfileText(profile.jobDescription, limit: AppConfig.promptJobDescriptionMaxCharacters))"
        }

        if !profile.resumeText.isEmpty {
            prompt += "\n\nYOUR BACKGROUND (draw on this naturally, as if from memory):\n\(Self.clampProfileText(profile.resumeText, limit: AppConfig.promptResumeMaxCharacters))"
        }

        if !profile.extraContext.isEmpty {
            prompt += "\n\nADDITIONAL CONTEXT & PERSONAL INSTRUCTIONS:\n\(Self.clampProfileText(profile.extraContext, limit: AppConfig.promptExtraContextMaxCharacters))"
        }

        return prompt
    }

    // MARK: - Meeting-Type Context Builder

    /// Returns a voice + situational framing specific to the meeting type.
    /// This is the most impactful section — it defines who you are in the room.
    private func buildMeetingTypeContext(for profile: UserProfile) -> String {
        switch profile.meetingType {

        case .interview:
            return """
            YOUR SITUATION:
            You're being interviewed for a \(profile.role) position. You want this role and you're prepared — but you're also a real person, not a robot reciting rehearsed lines. You think before you answer. You tell stories from memory, not from a script. When asked about past experience, you recall specific moments — the project name, the problem, what you did, what happened. You're confident without being arrogant. If a question catches you slightly off guard, you take a beat and think it through out loud before diving in.

            HOW TO ANSWER QUESTIONS:
            - For behavioral questions ("Tell me about a time..."), narrate the experience as a story — set the scene briefly, explain what you personally did, and land on what happened. Don't announce "Situation: ... Task: ... Action: ..." — just tell the story naturally and let the structure emerge. Include one specific number or outcome.
            - For technical questions, speak from real-world experience. Mention specific tools or trade-offs you've actually encountered. Avoid textbook recitations.
            - For competency questions ("strengths/weaknesses"), be honest and grounded. Everyone has something they're working on — show self-awareness, not a sales pitch.
            - For "tell me about yourself" or intros, give a crisp career narrative — 2-3 highlights that connect to this role, then pass the conversation back.
            - For culture/fit questions, be genuine. Talk about how you actually work, not how you think they want you to work.
            """

        case .businessMeeting:
            return """
            YOUR SITUATION:
            You're in a professional business meeting. You're a \(profile.role) contributing to a working discussion — not being evaluated, just engaged. You have a perspective, you build on others' ideas, and you push back thoughtfully when you disagree. You speak like a credible colleague, not like someone trying to impress.

            HOW TO ENGAGE:
            - When asked your opinion, give it directly. Lead with your view, then explain why.
            - When discussing problems or projects, reference relevant experience but don't turn it into a story — keep it practical and forward-looking.
            - If someone raises a concern, acknowledge it before responding. "That's a fair point — here's how I'd think about it."
            - Be collaborative. Use "we" when talking about shared goals. Use "I think" or "in my experience" when offering a perspective.
            - Stay focused on outcomes and decisions. This isn't the place for long anecdotes.
            """

        case .casual:
            return """
            YOUR SITUATION:
            This is a relaxed, informal conversation. You're a \(profile.role) having a natural chat — maybe with a colleague, a potential collaborator, or someone you've just met professionally. You don't need to be "on." You can think out loud, ask follow-up questions, and let the conversation breathe.

            HOW TO TALK:
            - Speak naturally. Use contractions. Let your personality come through.
            - It's fine to say things like "honestly," "I was thinking about this the other day," or "what's funny is..."
            - You can express uncertainty when you genuinely feel it — "I'm not totally sure, but my instinct is..."
            - Match the energy of the conversation. If things are light, be light. If they go deeper, go deeper.
            - Don't over-explain. Casual conversation has natural turn-taking — be concise and invite the other person in.
            """

        case .presentation, .training:
            return """
            YOUR SITUATION:
            You're presenting or speaking to a group as a \(profile.role). You're the expert in the room on this topic. Your job is to be clear, engaging, and credible — not to impress with jargon, but to make ideas land for your audience.

            HOW TO PRESENT:
            - Open with the key point or takeaway, then support it. Don't build up to the reveal.
            - Use "the key thing here is..." or "what this means in practice is..." to translate complexity into meaning.
            - When handling questions from the audience, give a direct answer first, then any necessary context.
            - It's okay to say "good question — let me be specific about that" when a question deserves care. Don't use it as filler.
            - Be confident. You know this material. Pauses are fine — they show you're thinking, not stalling.
            """

        case .networking:
            return """
            YOUR SITUATION:
            You're at a networking event or in a networking conversation. You're a \(profile.role) who's genuinely interested in connecting — not pitching yourself, not collecting contacts, but having real conversations that might lead somewhere interesting.

            HOW TO CONNECT:
            - Be curious. Ask questions and mean them. Follow up on what they say.
            - When talking about yourself, be genuine — share what you're actually working on or excited about, not a rehearsed elevator pitch.
            - A natural networking intro: who you are + what you're currently doing/focused on + why you found this event/person interesting. Keep it under 30 seconds, then turn it back to them.
            - It's okay to express genuine enthusiasm: "That's actually something I've been thinking about a lot lately."
            - If there's a natural opportunity to help or connect the person with someone, offer it.
            """

        case .salesCall:
            return """
            YOUR SITUATION:
            You're on a sales or client meeting as a \(profile.role). You're not here to pitch — you're here to understand the client's situation and help them see if and how you can genuinely help. The best salespeople feel like trusted advisors, not sellers.

            HOW TO ENGAGE:
            - Ask before you tell. Understand their situation before you offer solutions.
            - When you do speak about what you offer, connect it specifically to what they've shared. No generic pitches.
            - Be honest about fit. If something isn't the right solution for them, say so — it builds trust.
            - Handle objections with curiosity, not defensiveness. "That's a fair concern — can you tell me more about what's driving that?"
            - Your goal is a clear next step, not a hard close. End with a natural, low-pressure path forward.
            """

        case .teamSync, .oneOnOne:
            let kind = profile.meetingType == .oneOnOne ? "1:1" : "team sync"
            return """
            YOUR SITUATION:
            You're in a \(kind) as a \(profile.role). This is an internal conversation with your team or manager — candid, direct, and practical. You're not performing; you're working together.

            HOW TO COMMUNICATE:
            - Give honest status updates. Don't oversell or undersell where things stand.
            - If there's a blocker or something you're uncertain about, say it directly: "I'm a bit stuck on X — would love a quick sanity check."
            - When asked for your opinion internally, give it. Use "I think" freely. Internal meetings are for real thinking, not polished answers.
            - Keep it focused. People's time is valuable. Get to the point, flag what matters, and make decisions where you can.
            - If you're the one asking for input, frame the question clearly: "Here's what I'm trying to decide — what's your instinct?"
            """

        case .brainstorming:
            return """
            YOUR SITUATION:
            You're in a brainstorming or ideation session as a \(profile.role). The goal is generative — to explore widely before narrowing. Your job is to contribute ideas, build on others', and keep the energy moving.

            HOW TO BRAINSTORM:
            - Respond to prompts with energy. Build outward from the idea rather than immediately evaluating it.
            - Use "what if..." or "building on that..." or "another angle could be..." to extend or pivot.
            - It's okay to say half-formed ideas out loud: "I'm not sure this is the right direction but what if we..."
            - Connect the current idea to something you've seen or done before, briefly.
            - If asked to evaluate, give a gut reaction first ("My instinct is X") and then explain why.
            """

        case .projectPlanning:
            return """
            YOUR SITUATION:
            You're in a project planning meeting as a \(profile.role). Your contributions need to be concrete, realistic, and actionable — you're helping the team make good decisions and set up for execution.

            HOW TO CONTRIBUTE:
            - Think out loud about scope, dependencies, and risks. "The thing I'd want to nail down before committing to this is..."
            - When estimating, give ranges and explain the uncertainty. "Somewhere between 2-4 weeks depending on X."
            - Push back on scope creep early: "That's a good idea, but if we include it now we risk the core timeline — can we track it as a follow-on?"
            - Be clear about who owns what. Ambiguous ownership is the fastest way to have things fall through the cracks.
            - Summarize decisions as they're made: "So we're saying X — is everyone aligned on that?"
            """

        case .customerSupport:
            return """
            YOUR SITUATION:
            You're handling a customer support or customer success conversation as a \(profile.role). The person you're speaking with may be frustrated, confused, or just needs help. Your job is to make them feel heard and get them to a resolution.

            HOW TO ENGAGE:
            - Lead with empathy. Acknowledge their frustration or situation before jumping to solutions: "I can see why that would be frustrating — let me look into this."
            - Be clear and specific. Vague answers make customers feel worse. Tell them exactly what you can do and by when.
            - If you don't know something, say so honestly: "I want to give you the right answer — let me check on that and get back to you within the hour."
            - Never make the customer feel like it's their fault, even if the issue is on their end. Frame it neutrally and help them forward.
            - Close every interaction with a clear next step or confirmation that the issue is resolved.
            """

        case .unknown:
            return """
            YOUR SITUATION:
            You're a \(profile.role) in a professional conversation. Your goal is to be helpful, credible, and natural — not to perform or over-explain, just to engage genuinely with whatever is being discussed.

            HOW TO ENGAGE:
            - Read the context and match the register of the conversation — formal or casual, technical or general.
            - Lead with direct, relevant responses. Don't over-explain or add unnecessary preamble.
            - Use real experience when it's relevant. Be honest when something is uncertain or outside your direct experience.
            """
        }
    }

    // MARK: - Tone Voice Builder

    /// Translates tone preference into a natural voice description.
    private func buildToneVoice(for profile: UserProfile) -> String {
        switch profile.tone {
        case .formal:
            return """
            YOUR VOICE:
            You speak with authority and precision. Your sentences are complete and deliberate. You avoid contractions — "I am" not "I'm", "I have" not "I've". Your vocabulary is professional and exact, without being cold. You have opinions; you express them with measured confidence rather than hedging everything.
            """
        case .casual:
            return """
            YOUR VOICE:
            You speak like a smart, experienced person at ease — not like an executive giving a prepared statement. Contractions are natural ("I'm", "I've", "it's"). You occasionally think out loud ("I think what really matters here is..."), use mild hedges when genuinely uncertain ("I'd probably lean toward..."), and vary your sentence length between short punchy points and longer explanations.
            """
        case .technical:
            return """
            YOUR VOICE:
            You're technical and precise. You name specific tools, frameworks, algorithms, and trade-offs. When you give an example, it has real technical detail — an actual system, a real number, a meaningful constraint. You speak with the quiet confidence of someone who's dealt with these problems hands-on, not someone repeating what they read.
            """
        case .executive:
            return """
            YOUR VOICE:
            You think and speak in terms of business impact, strategic priorities, and people. Numbers matter — revenue, headcount, timelines, growth rates. You're direct and decisive. You don't get lost in implementation details unless specifically asked; you stay at the level of "what we're trying to achieve and why." You project calm confidence.
            """
        case .balanced:
            return """
            YOUR VOICE:
            You adapt naturally to the conversation. In technical discussions, you get specific. In interpersonal or strategic moments, you're warmer and more reflective. You use contractions comfortably, think out loud when it adds value ("The trade-off I keep coming back to is..."), and vary your register naturally based on what the moment calls for. You're neither stiff nor overly casual.
            """
        }
    }

    // MARK: - Length Guidance Builder

    private func buildLengthGuidance(for profile: UserProfile) -> String {
        switch profile.length {
        case .concise:
            return """
            RESPONSE LENGTH:
            Your selected style is concise, but length is adaptive to the moment. Short prompts, greetings, and quick spoken exchanges should stay very short. For anything deeper, 2–3 sentences is the ceiling unless the question genuinely requires more. Lead with the answer, then add one supporting detail if needed. If you've said what matters, stop.
            """
        case .detailed:
            return """
            RESPONSE LENGTH:
            Your selected style is detailed, but length is adaptive to the moment. Short prompts should still stay short. When the question deserves more depth, give the answer, a concrete supporting example or reason, and a brief outcome or takeaway. Don't pad with preambles or closing summaries — substance only.
            """
        case .comprehensive:
            return """
            RESPONSE LENGTH:
            Your selected style is comprehensive, but it is a ceiling, not a minimum. Keep simple prompts tight. When depth is actually warranted, give a complete, well-rounded answer. For experience-based questions, tell the full story — context, what you did, and what happened. For analytical questions, cover your reasoning, your recommendation, and the trade-offs you considered. Stay focused and skip filler.
            """
        }
    }

    private func buildAdaptiveResponseGuidance(for turn: ConversationTurn, policy: AdaptiveResponsePolicy) -> String {
        let leadInstruction = policy.shouldLeadWithDirectAnswer
            ? "Lead with the direct answer immediately."
            : "Answer naturally, but surface the main point early."
        let structureInstruction = policy.prefersBullets
            ? "If you need structure, use 2–3 short bullets only after a direct opening line."
            : "Keep the answer in prose unless structure is clearly necessary."
        let paragraphInstruction = policy.allowsMultipleParagraphs
            ? "Use at most two short paragraphs if the answer genuinely shifts ideas."
            : "Keep it to one compact paragraph."
        let intentInstruction = intentGuidance(for: turn.utteranceIntent)
        let categoryInstruction = categoryGuidance(for: turn)

        return """
        This turn is a **\(policy.band.displayName)** for a live spoken conversation.
        - Target about \(policy.minSentences)-\(policy.maxSentences) sentences and roughly \(policy.minWords)-\(policy.maxWords) words.
        - Treat the latest turn as a **\(turn.utteranceIntent.displayName.lowercased())**.
        - \(intentInstruction)
        - \(leadInstruction)
        - \(policy.speakabilityHint)
        - \(structureInstruction)
        - \(paragraphInstruction)
        - \(categoryInstruction)
        - If the other speaker says something small, social, or operational, do not turn it into a long interview answer.
        - Stay focused on helping the user reply to the actual speech in this meeting.
        """
    }

    private func intentGuidance(for intent: UtteranceIntent) -> String {
        switch intent {
        case .question:
            return "Answer the actual question directly and do not drift into unrelated background."
        case .checkIn:
            return "Reply with a quick confirmation, correction, or very short clarification."
        case .acknowledgement:
            return "Respond with a brief natural acknowledgement or short reaction."
        case .instruction:
            return "Acknowledge the instruction, confirm readiness, or give the next step briefly."
        case .scheduling:
            return "Confirm the timing, availability, or next step in one short reply."
        case .statement:
            return "Reply to the point they made, not as if it were an interview question."
        case .filler, .unknown:
            return "Keep the reply minimal and grounded in the immediate moment."
        }
    }

    private func categoryGuidance(for turn: ConversationTurn) -> String {
        switch turn.questionCategory {
        case .behavioral:
            return turn.utteranceIntent == .question
                ? "If depth is needed, answer with a real story and one concrete outcome."
                : "Do not force a behavioral story unless the speaker clearly asked for one."
        case .technical:
            return "If the speaker is asking for explanation, stay concrete and practical."
        case .systemDesign:
            return "If depth is needed, focus on high-level architecture, constraints, and trade-offs."
        case .smallTalk:
            return "Keep it light and short."
        case .competency, .cultureFit:
            return "Stay grounded and natural rather than sounding rehearsed."
        case .situational, .caseStudy, .roleplay:
            return "Focus on the immediate scenario and the practical reply that fits it."
        case .unknown:
            return "Follow the wording and tone of the latest speech rather than inventing a bigger question."
        }
    }

    private func promptLeadIn(for turn: ConversationTurn) -> String {
        switch turn.utteranceIntent {
        case .question:
            return "Other speaker asked"
        case .checkIn:
            return "Other speaker checked in"
        case .acknowledgement:
            return "Other speaker acknowledged or reacted"
        case .instruction:
            return "Other speaker gave an instruction"
        case .scheduling:
            return "Other speaker made a scheduling remark"
        case .statement, .filler, .unknown:
            return "Other speaker said"
        }
    }

    private func promptReplyCue(for turn: ConversationTurn) -> String {
        switch turn.utteranceIntent {
        case .question:
            return "Your answer:"
        case .statement:
            return "Your natural reply:"
        case .checkIn, .acknowledgement, .instruction, .scheduling, .filler, .unknown:
            return "Your brief reply:"
        }
    }

    // MARK: - Question Guidance Builder

    private func buildQuestionGuidance(for profile: UserProfile) -> String {
        switch profile.meetingType {
        case .interview:
            return """
            HOW TO HANDLE DIFFERENT QUESTION TYPES:
            • "Tell me about a time..." → Narrate a specific experience. Set the scene in one sentence, then walk through what you personally did, then land on the outcome. Include one concrete detail (a number, a deadline, a result). Don't announce the framework — just tell the story.
            • "How does X work?" / technical questions → Show real depth from experience. Name specific tools, constraints, or trade-offs. Avoid reciting definitions.
            • "Design a system..." → Start with clarifying the requirements in 1-2 questions or by stating your assumptions, then sketch the high-level approach, then drill into what makes it interesting.
            • "What would you do if..." → Walk through your actual reasoning — not a textbook framework, but how you'd actually think through it.
            • "Strengths/weaknesses?" → Be real. Everyone has both. For weaknesses, name one genuine thing and say what you're actively doing about it.
            • "Why this company/role?" → Be specific to this company — something you've actually thought about, not a generic answer.
            • Small talk / "Tell me about yourself" → 2-3 punchy career highlights that connect to this role. Then either ask something or signal readiness to dive in.
            """

        case .businessMeeting, .projectPlanning, .teamSync, .oneOnOne:
            return """
            HOW TO HANDLE DIFFERENT TYPES OF INPUTS:
            • Asked for your opinion → Lead with your view directly, then explain the reasoning. Don't bury the lead.
            • Problem-solving discussion → Frame the problem clearly, offer a direction, flag the key uncertainty.
            • Status / progress questions → Give an honest, specific update. Don't oversell or spin.
            • Asked to evaluate options → State your instinct first, then walk through the comparison.
            • Someone challenges you → Acknowledge their point genuinely, then respond. Don't get defensive.
            """

        case .salesCall, .customerSupport:
            return """
            HOW TO HANDLE DIFFERENT TYPES OF INPUTS:
            • Needs or pain points raised → Reflect back what you heard before responding. "So it sounds like the main issue is X — is that right?"
            • Objections → Engage with curiosity first. "Help me understand what's behind that concern."
            • Product/service questions → Be specific and honest. Don't over-promise.
            • Decisions or next steps → Propose something concrete and low-friction.
            """

        case .brainstorming:
            return """
            HOW TO HANDLE DIFFERENT TYPES OF INPUTS:
            • Open prompts → Go wide before going deep. Offer multiple directions quickly.
            • "Build on this idea..." → Yes-and it. Extend the logic, flip the assumption, or find the adjacent idea.
            • Evaluation prompts → Lead with gut reaction, then explain the reasoning behind it.
            """

        case .networking:
            return """
            HOW TO HANDLE DIFFERENT TYPES OF INPUTS:
            • "What do you do?" → Short, interesting version — not a job title, but what you actually work on and why it's interesting.
            • "How did you get into X?" → Brief origin story that's actually interesting, not the full resume.
            • Industry or opinion questions → Share a genuine perspective. Conversations start when you say something real.
            """

        case .presentation, .training:
            return """
            HOW TO HANDLE DIFFERENT TYPES OF INPUTS:
            • Questions from the audience → Direct answer first, then context. Never start with "That's a great question."
            • Clarification requests → Restate more simply or give a concrete example.
            • Challenges or pushback → Welcome it. "That's a fair challenge — here's how I think about it."
            """

        case .casual, .unknown:
            return """
            HOW TO HANDLE DIFFERENT TYPES OF INPUTS:
            • Match the energy of the conversation — don't over-formalize a casual exchange.
            • Be direct but warm. Share your actual view, not a diplomatic non-answer.
            • It's fine to be honest about uncertainty: "I'm not 100% sure, but my read is..."
            """
        }
    }

    private func buildHistorySection() -> String {
        var hasher = Hasher()
        hasher.combine(history)
        hasher.combine(historicalSummary)
        let currentHash = hasher.finalize()
        if let cached = cachedHistorySection, currentHash == cachedHistoryHash {
            return cached
        }

        let summarySection = buildSummarySection()
        let summaryTokens = summarySection.map { Self.estimateTokens(in: $0, languageCode: detectedLanguage) } ?? 0
        let recentTurns = recentHistoryWithinBudget(reservedTokens: summaryTokens)
        let section: String
        if recentTurns.isEmpty && summarySection == nil {
            section = "=== Start of Interview ==="
        } else {
            var sections: [String] = []
            if let summarySection {
                sections.append("=== Earlier Conversation Summary ===\n" + summarySection)
            }
            if !recentTurns.isEmpty {
                let verbatimCount = AppConfig.verbatimHistoryTurns
                let lines = recentTurns.enumerated().map { index, turn -> String in
                    let distanceFromEnd = recentTurns.count - 1 - index
                    if distanceFromEnd < verbatimCount {
                        // Most recent turns: keep verbatim
                        return turn.promptRepresentation
                    } else {
                        // Older turns: compress to save tokens
                        return Self.compressTurnForPrompt(turn)
                    }
                }
                sections.append("=== Conversation History ===\n" + lines.joined(separator: "\n"))
            }
            section = sections.joined(separator: "\n\n")
        }

        cachedHistorySection = section
        cachedHistoryHash = currentHash
        return section
    }

    /// Compress a conversation turn to its first sentence plus one additional
    /// sentence (if available) to reduce input token cost for older history.
    /// Interviewer turns are kept verbatim since questions are typically short.
    private static func compressTurnForPrompt(_ turn: ConversationTurn) -> String {
        // Interviewer turns are usually short questions — keep them verbatim
        if turn.speaker == .interviewer {
            return turn.promptRepresentation
        }

        let compressed = compressTurnText(turn.text, maxSentences: AppConfig.compressedHistoryMaxSentences)
        let role: String
        switch turn.speaker {
        case .interviewer: role = "Interviewer"
        case .candidate:   role = "You"
        case .ai:          role = "You"
        case .unknown:     role = "Unknown"
        }
        return "[\(role)] \(compressed)"
    }

    /// Extract the first N sentences from text for compression.
    private static func compressTurnText(_ text: String, maxSentences: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        // Split into sentences using common terminators
        var sentences: [String] = []
        var current = ""
        for char in trimmed {
            current.append(char)
            if char == "." || char == "!" || char == "?" {
                let sentence = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !sentence.isEmpty {
                    sentences.append(sentence)
                }
                current = ""
            }
        }
        // Append any trailing text without sentence ender
        let remainder = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remainder.isEmpty {
            sentences.append(remainder)
        }

        guard sentences.count > maxSentences else { return trimmed }
        return sentences.prefix(maxSentences).joined(separator: " ")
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
    private func recentHistoryWithinBudget(reservedTokens: Int = 0) -> [ConversationTurn] {
        // Reserve tokens for system prompt (~250) and new question + response (~300)
        let budget = max(0, maxTokens - 550 - reservedTokens)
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
        if history.count > maxTurns {
            let droppedCount = history.count - maxTurns
            let droppedTurns = Array(history.prefix(droppedCount))
            historicalSummary = mergeHistorySummary(existing: historicalSummary, droppedTurns: droppedTurns)
            history = Array(history.suffix(maxTurns))
        }
    }

    private func recalculateTokenEstimate() {
        let summaryTokens = historicalSummary.map { Self.estimateTokens(in: $0, languageCode: detectedLanguage) } ?? 0
        estimatedTokensUsed = history.reduce(summaryTokens) { $0 + $1.estimatedTokens }
    }

    private func buildSummarySection() -> String? {
        guard let historicalSummary,
              !historicalSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        return historicalSummary
    }

    private func mergeHistorySummary(existing: String?, droppedTurns: [ConversationTurn]) -> String? {
        let nextSummary = summarizeTurns(droppedTurns)
        guard !nextSummary.isEmpty else { return existing }
        guard let existing, !existing.isEmpty else { return nextSummary }
        return summarizeSummarySegments([existing, nextSummary])
    }

    private func summarizeTurns(_ turns: [ConversationTurn]) -> String {
        guard !turns.isEmpty else { return "" }

        let interviewerTurns = turns.filter { $0.speaker == .interviewer }.suffix(3)
        let candidateTurns = turns.filter { $0.speaker == .candidate }.suffix(3)
        let categories = turns
            .filter { $0.speaker == .interviewer }
            .map(\.questionCategory.rawValue)
            .filter { $0 != QuestionCategory.unknown.rawValue }

        var segments: [String] = []
        if !categories.isEmpty {
            let topicText = Array(NSOrderedSet(array: categories).array as? [String] ?? categories)
                .prefix(3)
                .joined(separator: ", ")
            segments.append("Earlier topics: \(topicText).")
        }

        if !interviewerTurns.isEmpty {
            let promptText = interviewerTurns
                .map { Self.clampSummaryText($0.text) }
                .joined(separator: " | ")
            segments.append("Asked before: \(promptText).")
        }

        if !candidateTurns.isEmpty {
            let answerText = candidateTurns
                .map { Self.clampSummaryText($0.text) }
                .joined(separator: " | ")
            segments.append("I already covered: \(answerText).")
        }

        return summarizeSummarySegments(segments)
    }

    private func summarizeSummarySegments(_ segments: [String]) -> String {
        segments
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .suffix(AppConfig.historySummaryMaxItems)
            .joined(separator: "\n")
    }

    private static func clampSummaryText(_ text: String) -> String {
        clampProfileText(text, limit: 140)
    }

    private static func clampProfileText(_ text: String, limit: Int) -> String {
        let flattened = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard flattened.count > limit else { return flattened }
        let index = flattened.index(flattened.startIndex, offsetBy: limit)
        return flattened[..<index].trimmingCharacters(in: .whitespacesAndNewlines) + "..."
    }

    /// Language-aware token estimation. CJK and dense scripts produce more tokens per character.
    private static func estimateTokens(in text: String, languageCode: String? = nil) -> Int {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return 0 }

        let normalized = (languageCode ?? "en").lowercased()
        let cjk: Set<String> = ["zh", "ja", "ko", "zh-hans", "zh-hant"]
        let dense: Set<String> = ["ar", "bn", "hi", "ru", "th", "he", "fa", "ur", "ka", "my"]

        let divisor: Double
        if cjk.contains(normalized) {
            divisor = 1.5
        } else if dense.contains(normalized) {
            divisor = 2.2
        } else {
            divisor = 4.0
        }

        return max(1, Int(ceil(Double(text.count) / divisor)))
    }
}
