import Foundation

// MARK: - FollowUpPredictor

public struct SilenceSuggestion: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case question
        case reply
        case clarification
    }

    public let text: String
    public let kind: Kind

    public init(text: String, kind: Kind) {
        self.text = text
        self.kind = kind
    }
}

/// Predicts contextually relevant follow-up questions **from the candidate's perspective**.
///
/// The candidate is the person being interviewed. Suggestions are phrased as questions
/// a candidate would naturally ask the interviewer — short, conversational, and
/// grounded in the current discussion topic + the candidate's role.
///
/// **Priority order:**
/// 1. Context-aware questions derived from the actual conversation content + role
/// 2. Role-specific fallbacks when context is thin
/// 3. Generic candidate questions as a last resort
public final class FollowUpPredictor: Sendable {
    private enum RoleFocus {
        case engineering
        case product
        case design
        case data
        case infrastructure
        case security
        case business
        case general
    }

    // MARK: - Singleton

    public static let shared = FollowUpPredictor()
    private init() {}

    // MARK: - Public API

    /// Predict the top follow-up questions a candidate might ask.
    ///
    /// - Parameters:
    ///   - category: The classified category of the current/last question.
    ///   - history: Recent conversation turns (used for context extraction).
    ///   - maxResults: Maximum number of suggestions to return.
    /// - Returns: Array of short, candidate-perspective question strings.
    public func predict(
        category: QuestionCategory,
        history: [ConversationTurn] = [],
        role: String = "Software Engineer",
        meetingType: MeetingType = .interview,
        maxResults: Int = AppConfig.prefetchMaxConcurrent
    ) -> [String] {
        let snapshot = FollowUpContextAnalyzer.snapshot(from: history)
        return predict(
            snapshot: snapshot,
            categoryHint: category,
            role: role,
            meetingType: meetingType,
            maxResults: maxResults
        )
    }

    public func predict(
        snapshot: FollowUpContextSnapshot,
        categoryHint: QuestionCategory? = nil,
        role: String = "Software Engineer",
        meetingType: MeetingType = .interview,
        maxResults: Int = AppConfig.prefetchMaxConcurrent
    ) -> [String] {
        let role = role.lowercased()
        let displayRole = role.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        var candidates: [String] = []
        let category = categoryHint ?? snapshot.categoryHint

        // 1. Context-aware questions (highest priority — from what's being discussed)
        let contextual = generateContextualQuestions(from: snapshot, role: role, displayRole: displayRole)
        candidates.append(contentsOf: contextual)

        // 2. Conversation depth heuristic — after 6+ turns, shift to deeper questions
        if snapshot.recentTurns.count >= 6 && candidates.count < maxResults {
            candidates.append(contentsOf: generateDepthQuestions(displayRole: displayRole))
        }

        // 3. Role-specific questions based on the candidate's job role
        if candidates.count < maxResults {
            let roleBased = generateRoleBasedQuestions(role: role, category: category)
            candidates.append(contentsOf: roleBased)
        }

        // 4. Meeting-type fallbacks only when context is genuinely thin.
        if candidates.isEmpty && snapshot.isThin {
            candidates.append(contentsOf: Self.meetingTypeQuestions[meetingType] ?? [])
        }

        // 5. Category fallbacks only when contextual signal is weak.
        if candidates.count < maxResults && (snapshot.isThin || contextual.isEmpty) {
            let categoryBased = Self.candidateCategoryQuestions[category] ?? Self.candidateCategoryQuestions[.unknown]!
            candidates.append(contentsOf: categoryBased)
        }

        // Remove duplicates while preserving priority order
        var seen = Set<String>()
        let unique = candidates.filter { seen.insert($0).inserted }

        return Array(unique.prefix(maxResults))
    }

    public func predictSilenceSuggestions(
        snapshot: FollowUpContextSnapshot,
        role: String = "Software Engineer",
        meetingType: MeetingType = .interview,
        maxResults: Int = AppConfig.prefetchMaxConcurrent
    ) -> [SilenceSuggestion] {
        guard snapshot.hasCandidateParticipation else {
            return []
        }

        if meetingType == .interview {
            let questions = predict(
                snapshot: snapshot,
                categoryHint: snapshot.categoryHint,
                role: role,
                meetingType: meetingType,
                maxResults: maxResults
            ).filter { question in
                hasHiringContext(snapshot: snapshot, role: role) || !Self.genericInterviewSilenceFillers.contains(question)
            }

            return questions.map { SilenceSuggestion(text: $0, kind: .question) }
        }

        let displayRole = role.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        var suggestions: [SilenceSuggestion] = []

        if let focusTurn = snapshot.focusTurn {
            switch focusTurn.speaker {
            case .interviewer:
                suggestions.append(contentsOf: generateAdaptiveSilenceReplies(
                    snapshot: snapshot,
                    displayRole: displayRole
                ))
            case .candidate:
                suggestions.append(contentsOf: generateCandidateContinuationSuggestions(
                    snapshot: snapshot,
                    displayRole: displayRole
                ))
            case .ai, .unknown:
                break
            }
        }

        if suggestions.isEmpty, !snapshot.isThin {
            suggestions.append(contentsOf: generateAdaptiveSilenceReplies(
                snapshot: snapshot,
                displayRole: displayRole
            ))
        }

        var seen = Set<String>()
        return suggestions
            .filter { seen.insert($0.text).inserted }
            .prefix(maxResults)
            .map { $0 }
    }

    // MARK: - Context-Aware Generation

    /// Generate questions by analyzing what was just discussed.
    private func generateContextualQuestions(from snapshot: FollowUpContextSnapshot, role: String, displayRole: String) -> [String] {
        guard !snapshot.recentTurns.isEmpty else { return [] }

        let recentTurns = snapshot.recentTurns
        var questions: [String] = []

        if let focusTurn = snapshot.focusTurn {
            switch focusTurn.speaker {
            case .candidate:
                questions.append(contentsOf: generateCandidateLedQuestions(from: snapshot, displayRole: displayRole))
            case .interviewer:
                let lastAnswer = recentTurns.last(where: { $0.speaker == .candidate })?.text ?? ""
                questions.append(contentsOf: generateConversationQuestions(
                    interviewerQuestion: focusTurn.text,
                    candidateAnswer: lastAnswer,
                    role: role,
                    displayRole: displayRole
                ))
            case .ai, .unknown:
                break
            }
        }

        let topics = extractTopics(from: recentTurns, anchors: snapshot.anchorTerms)
        questions.append(contentsOf: generateTopicQuestions(from: topics, role: role))

        return questions
    }

    private func generateCandidateLedQuestions(from snapshot: FollowUpContextSnapshot, displayRole: String) -> [String] {
        var questions: [String] = []
        let intents = snapshot.intents

        if intents.contains(.timeline) {
            questions.append("What timeline should I expect from here?")
            questions.append("What would be the most useful thing to clarify about next steps?")
        }
        if intents.contains(.status) {
            questions.append("What is the current status from your side?")
            questions.append("What should I understand about what's happening right now?")
        }
        if intents.contains(.response) {
            questions.append("Is there any blocker preventing a response right now?")
            questions.append("What's the best way to follow up from here?")
        }
        if intents.contains(.planning) {
            questions.append("What would a good plan look like from here?")
            questions.append("Which step should come first?")
        }
        if intents.contains(.priority) {
            questions.append("What should I prioritize first?")
            questions.append("Which item matters most to resolve next?")
        }
        if intents.contains(.team) {
            questions.append("Who should I stay aligned with on this next?")
            questions.append("How should this be coordinated across the team?")
        }
        if intents.contains(.technical) {
            questions.append("Which technical constraint matters most for the next step?")
            questions.append("How hands-on would I be with the implementation details here?")
        }
        if intents.contains(.growth) {
            questions.append("What would strong progress look like from here?")
            questions.append("What should I focus on to stand out in this context?")
        }

        if questions.isEmpty, let anchor = snapshot.anchorTerms.first {
            questions.append(contentsOf: anchorDrivenQuestions(for: anchor, displayRole: displayRole))
        }

        return questions
    }

    private func generateAdaptiveSilenceReplies(
        snapshot: FollowUpContextSnapshot,
        displayRole: String
    ) -> [SilenceSuggestion] {
        let anchor = snapshot.anchorTerms.first ?? "that"
        let anchorText = anchor.replacingOccurrences(of: "-", with: " ")
        var suggestions: [SilenceSuggestion] = []

        if snapshot.intents.contains(.planning) || snapshot.intents.contains(.priority) {
            suggestions.append(SilenceSuggestion(
                text: "That makes sense. I would start with the highest-priority piece first.",
                kind: .reply
            ))
            suggestions.append(SilenceSuggestion(
                text: "Which part would you want to tackle first?",
                kind: .question
            ))
        }

        if snapshot.intents.contains(.team) {
            suggestions.append(SilenceSuggestion(
                text: "That helps. I am trying to understand how coordination works in practice.",
                kind: .clarification
            ))
            suggestions.append(SilenceSuggestion(
                text: "Who would I work with most closely on that?",
                kind: .question
            ))
        }

        if snapshot.intents.contains(.technical) {
            suggestions.append(SilenceSuggestion(
                text: "That makes sense. Let me make sure I understand the technical constraint you are highlighting.",
                kind: .clarification
            ))
            suggestions.append(SilenceSuggestion(
                text: "Can you say a bit more about how \(anchorText) shows up in practice?",
                kind: .question
            ))
        }

        if snapshot.intents.contains(.timeline) || snapshot.intents.contains(.status) {
            suggestions.append(SilenceSuggestion(
                text: "That is helpful context. I am thinking through how that timeline affects the next step.",
                kind: .reply
            ))
            suggestions.append(SilenceSuggestion(
                text: "What should happen next from here?",
                kind: .question
            ))
        }

        if suggestions.isEmpty, let focusTurn = snapshot.focusTurn, Self.isUsefulText(focusTurn.text) {
            suggestions.append(SilenceSuggestion(
                text: "That makes sense. I want to reflect back the main point before I add to it.",
                kind: .reply
            ))
            suggestions.append(SilenceSuggestion(
                text: "Could you expand a bit on \(anchorText) so I respond more precisely?",
                kind: .clarification
            ))
        }

        return suggestions
    }

    private func generateCandidateContinuationSuggestions(
        snapshot: FollowUpContextSnapshot,
        displayRole: String
    ) -> [SilenceSuggestion] {
        let candidateLed = generateCandidateLedQuestions(from: snapshot, displayRole: displayRole)
            .map { SilenceSuggestion(text: $0, kind: .question) }

        if !candidateLed.isEmpty {
            return candidateLed
        }

        guard let anchor = snapshot.anchorTerms.first else { return [] }
        return [
            SilenceSuggestion(
                text: "I want to stay on \(anchor.replacingOccurrences(of: "-", with: " ")) for a second because that seems central here.",
                kind: .reply
            )
        ]
    }

    private func anchorDrivenQuestions(for anchor: String, displayRole: String) -> [String] {
        switch anchor {
        case "tomorrow", "today", "timeline", "next steps":
            return [
                "What should I expect on the timeline from here?",
                "What would be the most useful next step to clarify?",
            ]
        case "current status", "status":
            return [
                "What is the current status from your side?",
                "What should I understand about what's happening right now?",
            ]
        case "response", "reply", "follow-up":
            return [
                "Is there any blocker preventing a response right now?",
                "What's the best way to follow up from here?",
            ]
        case "plan", "priority":
            return [
                "What would a good plan look like from here?",
                "Which step should I prioritize first?",
            ]
        case "team", "role":
            return [
                "Who should I stay aligned with on this next?",
                "How does this fit into the broader \(displayRole) role?",
            ]
        default:
            return [
                "What should I understand about \(anchor) from here?",
                "What's the most useful next step around \(anchor)?",
            ]
        }
    }

    /// Generate candidate questions based on the last Q&A exchange.
    private func generateConversationQuestions(interviewerQuestion: String, candidateAnswer: String, role: String, displayRole: String) -> [String] {
        guard Self.isUsefulText(interviewerQuestion) else { return [] }

        let q = interviewerQuestion.lowercased()
        let a = candidateAnswer.lowercased()
        var questions: [String] = []

        // ── When interviewer asks about challenges/difficulties ──────────
        if q.contains("challenge") || q.contains("difficult") || q.contains("struggle") || q.contains("hard time") {
            questions.append("What's the biggest challenge the \(displayRole) team is facing right now?")
            questions.append("How does the team typically handle unexpected setbacks?")
        }

        // ── When interviewer asks about team/collaboration ───────────────
        if q.contains("team") || q.contains("collaborat") || q.contains("work with") || q.contains("cross-functional") {
            questions.append("How big is the \(displayRole) team I'd be joining?")
            questions.append("What does collaboration look like day to day here?")
        }

        // ── When interviewer asks about leadership/management ────────────
        if q.contains("lead") || q.contains("manag") || q.contains("direct") || q.contains("oversee") {
            questions.append("What's the management style like on the \(displayRole) team?")
            questions.append("How much autonomy would I have as a \(displayRole)?")
        }

        // ── When interviewer asks about failures/mistakes ────────────────
        if q.contains("fail") || q.contains("mistake") || q.contains("went wrong") || q.contains("regret") {
            questions.append("How does the team handle mistakes — is there a blameless culture?")
            questions.append("What's the process when something goes wrong in production?")
        }

        // ── When interviewer asks about success/achievements ─────────────
        if q.contains("success") || q.contains("proud") || q.contains("achievement") || q.contains("accomplish") {
            questions.append("What does success look like for a \(displayRole) after 6 months?")
            questions.append("How are achievements recognized on the team?")
        }

        // ── When interviewer asks about technical design/architecture ────
        if q.contains("design") || q.contains("architect") || q.contains("build") || q.contains("implement") || q.contains("system") {
            questions.append("What's the current tech stack I'd be working with?")
            questions.append("Is there room to propose new tools or approaches?")
        }

        // ── When interviewer asks about conflict/disagreement ────────────
        if q.contains("conflict") || q.contains("disagree") || q.contains("pushback") || q.contains("tension") {
            questions.append("How does the \(displayRole) team usually resolve disagreements?")
            questions.append("Is there a culture of open feedback here?")
        }

        // ── When interviewer asks about motivation/career ────────────────
        if q.contains("why") && (q.contains("role") || q.contains("company") || q.contains("position") || q.contains("leaving")) {
            questions.append("What do people enjoy most about working here?")
            questions.append("What's the growth path for a \(displayRole)?")
        }

        // ── When interviewer asks about experience/background ────────────
        if q.contains("experience") || q.contains("background") || q.contains("tell me about yourself") || q.contains("walk me through") {
            questions.append("What kind of experience matters most for this \(displayRole) role?")
            questions.append("What does the onboarding process look like for a \(displayRole)?")
        }

        // ── When interviewer asks about problem-solving/approach ─────────
        if q.contains("approach") || q.contains("how would you") || q.contains("solve") || q.contains("process") {
            questions.append("What tools does the \(displayRole) team use for this kind of work?")
            questions.append("Is there a preferred methodology the team follows?")
        }

        // ── Direct conversation reference ─────────────────────────────
        // Extract key entities from the interviewer's question and build follow-ups
        let keyEntities = extractKeyEntities(from: interviewerQuestion)
        for entity in keyEntities.prefix(2) {
            questions.append("How relevant is \(entity) to this \(displayRole) role day to day?")
        }

        // ── Answer-content awareness ───────────────────────────────

        // Candidate mentioned a project
        if a.contains("project") || a.contains("built") || a.contains("developed") || a.contains("launched") {
            questions.append("Are there similar projects planned that I'd get to work on as a \(displayRole)?")
        }

        // Candidate mentioned learning
        if a.contains("learn") || a.contains("improve") || a.contains("grow") || a.contains("training") {
            questions.append("Does the company offer learning resources or training budgets?")
        }

        // Candidate mentioned metrics/results
        if a.contains("%") || a.contains("percent") || a.contains("reduced") || a.contains("increased") || a.contains("improved") {
            questions.append("What metrics does the \(displayRole) team track most closely?")
        }

        return questions
    }

    // MARK: - Key Entity Extraction
    
    /// Extract key noun phrases/entities from text for direct follow-up generation.
    private func extractKeyEntities(from text: String) -> [String] {
        guard Self.isUsefulText(text) else { return [] }

        var entities: [String] = []
        let lowered = text.lowercased()

        let matchedTopics = Self.topicCandidateQuestions.keys
            .filter { lowered.contains($0) }
            .sorted { $0.count > $1.count }
        entities.append(contentsOf: matchedTopics.prefix(2).map { Self.topicDisplayName(for: $0) })

        let rawTokens = text
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }

        let structuredTokens = rawTokens.filter { token in
            guard token.count >= 3 else { return false }
            return token.contains("/") ||
                token.contains("-") ||
                token.contains(where: \.isUppercase)
        }
        entities.append(contentsOf: structuredTokens.prefix(2))

        var seen = Set<String>()
        return entities.filter { seen.insert($0.lowercased()).inserted }
    }

    // MARK: - Conversation Depth Questions
    
    /// Deeper follow-up questions for longer conversations (6+ turns).
    private func generateDepthQuestions(displayRole: String) -> [String] {
        let all = [
            "What does a typical day look like for a \(displayRole) here?",
            "What are the biggest growth opportunities for someone in the \(displayRole) role?",
            "What's the most important thing I should accomplish in my first 90 days?",
        ]
        return Array(all.prefix(2))
    }

    // MARK: - Role-Specific Questions

    /// Generate questions tailored to the candidate's actual job role.
    private func generateRoleBasedQuestions(role: String, category: QuestionCategory) -> [String] {
        // Check each role domain and return matching questions
        for (keywords, questions) in Self.roleDomainQuestions {
            if keywords.contains(where: { role.contains($0) }) {
                return Array(questions.prefix(2))
            }
        }
        return []
    }

    /// Role domain keywords → candidate-perspective questions.
    /// Each entry: ([keywords to match in role], [questions the candidate would ask])
    private static let roleDomainQuestions: [([String], [String])] = [
        // Software Engineering
        (["software", "developer", "engineer", "frontend", "backend", "fullstack", "full-stack", "full stack", "ios", "android", "mobile", "web dev"], [
            "What does the code review process look like?",
            "How often does the team ship to production?",
            "Do you do pair programming or mob sessions?",
            "What's the testing culture like here?",
            "How do you handle tech debt?",
            "What's the on-call rotation like?",
            "Are engineers involved in product decisions?",
            "What's the CI/CD pipeline like?",
        ]),

        // Digital Marketing
        (["digital marketing", "marketing", "growth", "seo", "sem", "content", "social media", "brand", "performance marketing"], [
            "What marketing channels are performing best right now?",
            "What's the monthly ad budget I'd be managing?",
            "Which analytics tools does the team use?",
            "How do you measure campaign success here?",
            "Is there a content strategy I'd be building on?",
            "How closely does marketing work with the product team?",
            "What's the team's approach to A/B testing?",
            "Are there any upcoming product launches I'd support?",
        ]),

        // Cybersecurity
        (["cybersecurity", "security", "infosec", "information security", "penetration", "pentest", "soc", "threat", "compliance"], [
            "What's the current security posture of the organization?",
            "Which security frameworks do you follow?",
            "How does the team handle incident response?",
            "What security tools and platforms are in place?",
            "Is there a bug bounty or vulnerability disclosure program?",
            "How often do you run security audits?",
            "What's the biggest security challenge you're facing?",
            "How does security collaborate with the dev team?",
        ]),

        // Data Science / ML / AI
        (["data scientist", "data science", "machine learning", "ml engineer", "ai engineer", "data analyst", "analytics"], [
            "What data infrastructure does the team use?",
            "How are models deployed to production?",
            "What kinds of datasets would I be working with?",
            "How does the team evaluate model performance?",
            "Is there a preference for specific ML frameworks?",
            "How closely does data science work with engineering?",
        ]),

        // Product / Project Management
        (["product manager", "project manager", "program manager", "scrum master", "agile coach", "pm"], [
            "How are product priorities decided here?",
            "What does the sprint cadence look like?",
            "How much customer interaction would I have?",
            "What tools does the team use for roadmapping?",
            "How do you balance stakeholder requests with tech debt?",
            "What's the team's approach to user research?",
        ]),

        // Design / UX
        (["designer", "ux", "ui", "product design", "graphic design", "visual design", "interaction design"], [
            "What does the design process look like here?",
            "Which design tools does the team use?",
            "How closely do designers work with developers?",
            "Is there an existing design system?",
            "How do you gather user feedback on designs?",
            "What's the handoff process like?",
        ]),

        // DevOps / Cloud / Infrastructure
        (["devops", "sre", "site reliability", "infrastructure", "cloud", "platform engineer"], [
            "What cloud providers are you using?",
            "How is infrastructure managed — IaC or manual?",
            "What does the monitoring and alerting setup look like?",
            "How do you handle deployments and rollbacks?",
            "What's the uptime target for the platform?",
            "Is there a dedicated on-call rotation?",
        ]),

        // QA / Testing
        (["qa", "quality", "test engineer", "tester", "automation"], [
            "What's the current test coverage like?",
            "Which testing frameworks does the team use?",
            "Is there a dedicated QA process or is it shared with devs?",
            "How do you handle regression testing?",
            "What's the release testing process?",
        ]),

        // Sales / Business Development
        (["sales", "business development", "account executive", "bdr", "sdr"], [
            "What does the sales cycle look like?",
            "What CRM tools does the team use?",
            "How are leads generated and qualified?",
            "What's the average deal size?",
            "How is quota structured here?",
        ]),

        // HR / People Operations
        (["hr", "human resources", "people ops", "recruiter", "talent"], [
            "What's the company culture like?",
            "How does the team handle employee engagement?",
            "What HRIS system do you use?",
            "How is performance evaluated?",
            "What's the hiring volume like right now?",
        ]),
    ]

    // MARK: - Category Fallbacks (Candidate Perspective)

    /// Generic candidate questions organized by interview question category.
    /// Used as fallback when context and role don't provide enough signal.
    private static let candidateCategoryQuestions: [QuestionCategory: [String]] = [
        .behavioral: [
            "How does the team handle high-pressure situations?",
            "What's an example of a recent team win?",
            "How do you support work-life balance here?",
        ],
        .technical: [
            "What's the tech stack I'd be working with?",
            "How does the team approach code quality?",
            "Are there any major tech migrations planned?",
        ],
        .situational: [
            "How does the team prioritize when everything feels urgent?",
            "What happens when a project doesn't go as planned?",
            "How are decisions made when there's disagreement?",
        ],
        .competency: [
            "What skills matter most for this role?",
            "What does growth look like here?",
            "How do top performers stand out on the team?",
        ],
        .smallTalk: [
            "What do you enjoy most about working here?",
            "How long have you been with the company?",
            "What's the team vibe like?",
        ],
        .roleplay: [
            "How would this kind of scenario play out in real life here?",
            "Does the team run through these situations regularly?",
        ],
        .unknown: [
            "What should I know about the team that's not in the job description?",
            "What's the next step in the interview process?",
            "Is there anything else you'd like me to elaborate on?",
        ],
    ]

    /// Generic fallbacks by meeting type.
    private static let meetingTypeQuestions: [MeetingType: [String]] = [
        .interview: [
            "What does success look like in this role after the first few months?",
            "What tends to differentiate the people who do best here?",
        ],
        .businessMeeting: [
            "Which outcome matters most from this discussion?",
            "What risks or dependencies should we resolve first?",
        ],
        .casual: [
            "What part of this topic matters most to you personally?",
            "What's the most useful next step from here?",
        ],
        .presentation: [
            "Which part would you like me to go deeper on?",
            "What questions usually come up after this kind of presentation?",
        ],
        .networking: [
            "What kind of work are you most focused on lately?",
            "What would be useful for us to stay in touch about?",
        ],
        .salesCall: [
            "What would make this feel like a successful outcome for you?",
            "What's the biggest blocker you're trying to solve right now?",
        ],
        .teamSync: [
            "What's the highest-priority blocker we should unblock next?",
            "Which decision needs alignment before we move forward?",
        ],
        .oneOnOne: [
            "What's the most important thing for us to align on today?",
            "Where would feedback or support be most useful right now?",
        ],
        .brainstorming: [
            "Which direction feels most promising to explore next?",
            "What constraint should we optimize around first?",
        ],
        .projectPlanning: [
            "Which dependency is most likely to affect the timeline?",
            "What should we lock down first before execution starts?",
        ],
        .training: [
            "Which part would be most helpful to practice live?",
            "What usually trips people up when applying this?",
        ],
        .customerSupport: [
            "What outcome would feel fully resolved for you?",
            "Is there any detail about the issue path we should verify next?",
        ],
        .unknown: [
            "What would be the most useful next step from here?",
            "What context would help move this conversation forward?",
        ],
    ]

    private static let genericInterviewSilenceFillers: Set<String> = [
        "What should I know about the team that's not in the job description?",
        "What's the next step in the interview process?",
        "Is there anything else you'd like me to elaborate on?",
    ]

    private func hasHiringContext(snapshot: FollowUpContextSnapshot, role: String) -> Bool {
        let combined = ([role] + snapshot.recentTurns.map(\.text))
            .joined(separator: " ")
            .lowercased()

        let hiringSignals = [
            "interview", "job", "role", "position", "hiring",
            "team", "manager", "company", "process", "offer", "candidate"
        ]

        return hiringSignals.contains(where: combined.contains)
    }

    // MARK: - Topic Extraction

    /// Extract key topics from recent conversation turns.
    private func extractTopics(from turns: [ConversationTurn], anchors: [String]) -> [String] {
        let relevantTurns = turns.filter(Self.isUsefulContextTurn)
        let combinedText = relevantTurns.map { $0.text.lowercased() }.joined(separator: " ")
        var found: [String] = []

        for keyword in Self.topicCandidateQuestions.keys {
            if combinedText.contains(keyword) { found.append(keyword) }
        }

        found.append(contentsOf: anchors.filter { Self.topicCandidateQuestions[$0] != nil })

        return found
    }

    /// Generate candidate questions for extracted conversation topics.
    private func generateTopicQuestions(from topics: [String], role: String) -> [String] {
        var questions: [String] = []
        let displayRole = role.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        let roleFocus = roleFocus(for: role)

        for topic in topics.prefix(3) {
            if let q = Self.topicCandidateQuestions[topic] {
                questions.append(q)
            }
            if let focused = focusedQuestion(for: topic, roleFocus: roleFocus, displayRole: displayRole) {
                questions.append(focused)
            }
        }
        return questions
    }

    private func focusedQuestion(for topic: String, roleFocus: RoleFocus, displayRole: String) -> String? {
        switch (roleFocus, topic) {
        case (.engineering, "architecture"), (.engineering, "microservices"), (.engineering, "api"), (.engineering, "database"):
            return "How much ownership would a \(displayRole) have over \(Self.topicDisplayName(for: topic)) decisions?"
        case (.engineering, "aws"), (.engineering, "docker"), (.engineering, "kubernetes"), (.engineering, "ci/cd"), (.infrastructure, "aws"), (.infrastructure, "docker"), (.infrastructure, "kubernetes"), (.infrastructure, "ci/cd"):
            return "How hands-on is this \(displayRole) role with the team's \(Self.topicDisplayName(for: topic)) work?"
        case (.engineering, "performance"), (.data, "performance"):
            return "What performance goals or constraints matter most for this \(displayRole) role?"
        case (.security, "security"):
            return "How involved would I be in security reviews and secure development practices in this role?"
        case (.product, "stakeholder"), (.product, "agile"), (.product, "scrum"):
            return "How much cross-functional ownership would this \(displayRole) role have around \(Self.topicDisplayName(for: topic))?"
        default:
            return nil
        }
    }

    private func roleFocus(for role: String) -> RoleFocus {
        if role.contains("security") || role.contains("infosec") || role.contains("pentest") {
            return .security
        }
        if role.contains("devops") || role.contains("sre") || role.contains("platform") || role.contains("cloud") || role.contains("infrastructure") {
            return .infrastructure
        }
        if role.contains("engineer") || role.contains("developer") || role.contains("ios") || role.contains("android") || role.contains("frontend") || role.contains("backend") {
            return .engineering
        }
        if role.contains("product") || role.contains("project") || role.contains("program manager") {
            return .product
        }
        if role.contains("designer") || role.contains("ux") || role.contains("ui") {
            return .design
        }
        if role.contains("data") || role.contains("machine learning") || role.contains("ml") || role.contains("ai engineer") {
            return .data
        }
        if role.contains("sales") || role.contains("marketing") || role.contains("business") {
            return .business
        }
        return .general
    }

    private static func isUsefulContextTurn(_ turn: ConversationTurn) -> Bool {
        isUsefulText(turn.text)
    }

    private static func isUsefulText(_ text: String) -> Bool {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.count >= 12 else { return false }

        let words = normalized
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }

        if words.count >= 4 {
            return true
        }

        return topicCandidateQuestions.keys.contains { normalized.lowercased().contains($0) }
    }

    private static func topicDisplayName(for topic: String) -> String {
        switch topic {
        case "ci/cd": return "CI/CD"
        case "aws": return "AWS"
        case "gcp": return "GCP"
        case "api": return "API"
        case "sql": return "SQL"
        default:
            return topic.split(separator: " ").map { $0.capitalized }.joined(separator: " ")
        }
    }

    /// Topic keywords → candidate-perspective questions.
    private static let topicCandidateQuestions: [String: String] = [
        // Tech topics
        "react":            "Is the frontend primarily React, or are there other frameworks too?",
        "swift":            "Are there plans to adopt newer Swift features like async/await?",
        "python":           "What does the team use Python for — data, backend, or automation?",
        "java":             "What version of Java is the codebase on?",
        "kubernetes":       "How mature is the Kubernetes setup here?",
        "docker":           "Is everything containerized, or just specific services?",
        "aws":              "Which AWS services does the team rely on most?",
        "gcp":              "How deep is the team's investment in Google Cloud?",
        "azure":            "Is there a multi-cloud strategy, or all Azure?",
        "machine learning": "How are ML models deployed and monitored in production?",
        "ai":               "How is the team thinking about AI adoption?",
        "database":         "What databases does the team use?",
        "sql":              "Are there any plans to migrate or optimize the database layer?",
        "api":              "Is the API RESTful, GraphQL, or something else?",
        "microservices":    "How many microservices is the team managing?",
        "architecture":     "Is there a push toward any specific architecture pattern?",
        "performance":      "What performance benchmarks does the team aim for?",
        "security":         "How is security handled during development?",
        "ci/cd":            "What does the CI/CD pipeline look like?",
        "agile":            "How strictly does the team follow Agile?",
        "scrum":            "How long are your sprint cycles?",
        // Role/situation topics
        "remote":           "Is the team fully remote or hybrid?",
        "deadline":         "How does the team handle tight deadlines?",
        "stakeholder":      "How much stakeholder interaction would I have?",
        "budget":           "What kind of budget does the team work with?",
        "mentor":           "Is there a mentorship program or culture here?",
        "startup":          "What stage is the company at right now?",
    ]
}
