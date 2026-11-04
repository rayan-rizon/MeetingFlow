import Foundation
@testable import MeetingFlow

// MARK: - Test Profiles

/// Predefined test profiles for the 6 primary roles in matrix testing.
public enum TestProfiles {
    
    /// Software Engineer profile: technical, system-thinking, implementation-focused
    public static func softwareEngineer(
        tone: ResponseTone = .balanced,
        length: ResponseLength = .detailed,
        meetingType: MeetingType = .interview
    ) -> UserProfile {
        return UserProfile(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000001") ?? UUID(),
            profileName: "SoftwareEngineer_Test",
            industry: "Technology",
            role: "Software Engineer",
            experienceLevel: "Mid-Level",
            meetingType: meetingType,
            tone: tone,
            length: length,
            useBulletPoints: true,
            simpleLanguage: false,
            extraContext: "Focus on clean code, system design, and scalability.",
            resumeText: "5 years of backend development experience with Python, Go, and Java. Led microservices migration.",
            companyName: "Tech Corp",
            jobDescription: "Senior Backend Engineer: Design and implement scalable distributed systems.",
            interviewLanguage: "en"
        )
    }
    
    /// Product Manager profile: business-focused, strategic, customer-centric
    public static func productManager(
        tone: ResponseTone = .balanced,
        length: ResponseLength = .detailed,
        meetingType: MeetingType = .interview
    ) -> UserProfile {
        return UserProfile(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000002") ?? UUID(),
            profileName: "ProductManager_Test",
            industry: "Technology",
            role: "Product Manager",
            experienceLevel: "Mid-Level",
            meetingType: meetingType,
            tone: tone,
            length: length,
            useBulletPoints: true,
            simpleLanguage: true,
            extraContext: "Focus on user experience, market fit, and roadmap planning.",
            resumeText: "6 years product management: SaaS, mobile, analytics. Led cross-functional teams.",
            companyName: "Tech Startup",
            jobDescription: "Senior Product Manager: Lead product strategy and vision for ML platform.",
            interviewLanguage: "en"
        )
    }
    
    /// Designer profile: creative, UX-focused, user empathy
    public static func designer(
        tone: ResponseTone = .balanced,
        length: ResponseLength = .detailed,
        meetingType: MeetingType = .interview
    ) -> UserProfile {
        return UserProfile(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000003") ?? UUID(),
            profileName: "Designer_Test",
            industry: "Design/UX",
            role: "UX/UI Designer",
            experienceLevel: "Mid-Level",
            meetingType: meetingType,
            tone: tone,
            length: length,
            useBulletPoints: true,
            simpleLanguage: true,
            extraContext: "Focus on user research, accessibility, and design systems.",
            resumeText: "4 years UX/UI design. Specialize in design systems and accessibility. Figma expert.",
            companyName: "Design Studio",
            jobDescription: "Senior Designer: Lead design for consumer-facing mobile platform.",
            interviewLanguage: "en"
        )
    }
    
    /// Data Engineer profile: analytical, data infrastructure, ETL-focused
    public static func dataEngineer(
        tone: ResponseTone = .balanced,
        length: ResponseLength = .detailed,
        meetingType: MeetingType = .interview
    ) -> UserProfile {
        return UserProfile(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000004") ?? UUID(),
            profileName: "DataEngineer_Test",
            industry: "Data",
            role: "Data Engineer",
            experienceLevel: "Mid-Level",
            meetingType: meetingType,
            tone: tone,
            length: length,
            useBulletPoints: true,
            simpleLanguage: false,
            extraContext: "Focus on data pipelines, performance optimization, and analytics infrastructure.",
            resumeText: "5 years data engineering: Spark, Airflow, Snowflake. Built data platforms at scale.",
            companyName: "Data Company",
            jobDescription: "Senior Data Engineer: Design data platform handling 100B+ events daily.",
            interviewLanguage: "en"
        )
    }
    
    /// Sales Engineer profile: consultative, technical business acumen, communication
    public static func salesEngineer(
        tone: ResponseTone = .balanced,
        length: ResponseLength = .detailed,
        meetingType: MeetingType = .interview
    ) -> UserProfile {
        return UserProfile(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000005") ?? UUID(),
            profileName: "SalesEngineer_Test",
            industry: "Sales/Enterprise",
            role: "Sales Engineer",
            experienceLevel: "Mid-Level",
            meetingType: meetingType,
            tone: tone,
            length: length,
            useBulletPoints: true,
            simpleLanguage: true,
            extraContext: "Focus on solutions selling, client ROI, and technical partnerships.",
            resumeText: "6 years sales engineering: Enterprise SaaS, technical demos, account growth.",
            companyName: "Enterprise SaaS",
            jobDescription: "Senior Sales Engineer: Lead technical evaluation for enterprise customers.",
            interviewLanguage: "en"
        )
    }
    
    /// Business Analyst profile: process-focused, analytical, requirement gathering
    public static func businessAnalyst(
        tone: ResponseTone = .balanced,
        length: ResponseLength = .detailed,
        meetingType: MeetingType = .interview
    ) -> UserProfile {
        return UserProfile(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000006") ?? UUID(),
            profileName: "BusinessAnalyst_Test",
            industry: "Business",
            role: "Business Analyst",
            experienceLevel: "Mid-Level",
            meetingType: meetingType,
            tone: tone,
            length: length,
            useBulletPoints: true,
            simpleLanguage: true,
            extraContext: "Focus on requirements definition, stakeholder alignment, and process improvement.",
            resumeText: "5 years business analysis: Financial services, requirements gathering, process design.",
            companyName: "Consulting Firm",
            jobDescription: "Senior Business Analyst: Transform legacy processes through technology.",
            interviewLanguage: "en"
        )
    }
}

// MARK: - Test Questions

/// Curated test questions organized by category and difficulty.
public enum TestQuestions {
    
    /// Behavioral questions — tell me a story, situational
    public static let behavioral: [String] = [
        "Tell me about a time when you had to work with a difficult team member. How did you handle it?",
        "Describe a project where you missed a deadline. What did you learn?",
        "Give me an example of when you took initiative to solve a problem.",
        "Tell me about a time you received critical feedback. How did you respond?"
    ]
    
    /// Technical questions — knowledge, problem-solving
    public static let technical: [String] = [
        "Explain the difference between SQL and NoSQL databases. When would you use each?",
        "How would you optimize a slow database query?",
        "What is the CAP theorem and why does it matter?",
        "Walk me through how you would debug a memory leak in production."
    ]
    
    /// Follow-up questions — clarification, deeper dive
    public static let followUp: [String] = [
        "Can you elaborate on that?",
        "What would you do differently next time?",
        "How did that impact the project?",
        "What metrics did you use to measure success?"
    ]
    
    /// System design questions — architecture, scale
    public static let systemDesign: [String] = [
        "Design a URL shortening service that can handle 1 billion requests per day.",
        "How would you build a real-time notification system for a social media platform?",
        "Design a recommendation engine for an e-commerce platform."
    ]
    
    /// Case study questions — problem-solving, frameworks
    public static let caseStudy: [String] = [
        "Our mobile app has 30% install-to-active-user ratio. How would you improve it?",
        "Our customer churn increased 15% last quarter. What data would you look at first?",
        "Our API latency is too high. Walk me through your troubleshooting approach."
    ]
}

// MARK: - Response Metadata

/// Metadata captured during test response generation
public struct ResponseMetadata: Codable {
    public let timestamp: Date
    public let profileRole: String
    public let profileExperienceLevel: String
    public let profileMeetingType: String
    public let profileTone: String
    public let profileLength: String
    public let utteranceIntent: String
    public let useBulletPoints: Bool
    public let simpleLanguage: Bool
    public let model: String
    public let question: String
    public let questionCategory: String
    public let inputTokens: Int
    public let outputTokens: Int
    public let policy: PolicySnapshot
    public let latencyMs: Int
    
    public struct PolicySnapshot: Codable {
        public let band: String
        public let minWords: Int
        public let maxWords: Int
        public let maxSentences: Int
        public let maxOutputTokens: Int
    }

    public init(
        timestamp: Date,
        profileRole: String,
        profileExperienceLevel: String = "Mid-Level",
        profileMeetingType: String,
        profileTone: String,
        profileLength: String,
        utteranceIntent: String = UtteranceIntent.question.displayName,
        useBulletPoints: Bool = false,
        simpleLanguage: Bool = false,
        model: String = "unknown",
        question: String,
        questionCategory: String,
        inputTokens: Int,
        outputTokens: Int,
        policy: PolicySnapshot,
        latencyMs: Int
    ) {
        self.timestamp = timestamp
        self.profileRole = profileRole
        self.profileExperienceLevel = profileExperienceLevel
        self.profileMeetingType = profileMeetingType
        self.profileTone = profileTone
        self.profileLength = profileLength
        self.utteranceIntent = utteranceIntent
        self.useBulletPoints = useBulletPoints
        self.simpleLanguage = simpleLanguage
        self.model = model
        self.question = question
        self.questionCategory = questionCategory
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.policy = policy
        self.latencyMs = latencyMs
    }
}

/// Complete response test result with metadata
public struct ResponseTestResult: Codable {
    public let response: String
    public let metadata: ResponseMetadata
    public let qualityScore: QualityScoreSnapshot?
    public let relevance: RelevanceSnapshot?
    
    public struct QualityScoreSnapshot: Codable {
        public let adjustedConfidence: Float
        public let lengthAdherencePenalty: Float
        public let fillerPenalty: Float
        public let placeholderPenalty: Float
        public let questionEchoPenalty: Float
        public let substancePenalty: Float
        public let languageMismatchPenalty: Float
        public let coherencePenalty: Float
        public let truncationPenalty: Float
        public let requiresReplacement: Bool
        
        public var totalPenalty: Float {
            lengthAdherencePenalty + fillerPenalty + placeholderPenalty +
            questionEchoPenalty + substancePenalty + languageMismatchPenalty +
            coherencePenalty + truncationPenalty
        }
    }

    public struct RelevanceSnapshot: Codable {
        public let score: Float
        public let verdict: String
        public let notes: [String]
    }

    public init(
        response: String,
        metadata: ResponseMetadata,
        qualityScore: QualityScoreSnapshot?,
        relevance: RelevanceSnapshot? = nil
    ) {
        self.response = response
        self.metadata = metadata
        self.qualityScore = qualityScore
        self.relevance = relevance
    }
}

// MARK: - Test Harness

/// Orchestrates test execution and response collection
@MainActor
public final class ResponseTestHarness {
    
    public typealias ResponseCallback = (ResponseTestResult, TimeInterval) -> Void
    
    private let responseManager: ResponseManager
    private let results: NSMutableArray = NSMutableArray()
    private let requestTimeoutSeconds: TimeInterval
    private let maxRetries: Int
    private let minRequestIntervalSeconds: TimeInterval
    @MainActor private var lastRequestAt: Date = .distantPast
    
    public init(
        responseManager: ResponseManager,
        requestTimeoutSeconds: TimeInterval = 90,
        maxRetries: Int = 1,
        minRequestIntervalSeconds: TimeInterval = 1.25
    ) {
        self.responseManager = responseManager
        self.requestTimeoutSeconds = requestTimeoutSeconds
        self.maxRetries = maxRetries
        self.minRequestIntervalSeconds = minRequestIntervalSeconds
    }
    
    /// Execute a single test with REAL Gemini API responses
    /// Sets profile active, creates interviewer turn, polls ResponseManager for completion
    public func executeTest(
        profile: UserProfile,
        question: String,
        questionCategory: QuestionCategory,
        utteranceIntent: UtteranceIntent = .question,
        modelOverride: AIModel? = nil,
        completion: @escaping ResponseCallback
    ) {
        executeTestOnMainThread(
            profile: profile,
            question: question,
            questionCategory: questionCategory,
            utteranceIntent: utteranceIntent,
            modelOverride: modelOverride,
            completion: completion
        )
    }

    private func executeTestOnMainThread(
        profile: UserProfile,
        question: String,
        questionCategory: QuestionCategory,
        utteranceIntent: UtteranceIntent = .question,
        modelOverride: AIModel? = nil,
        completion: @escaping ResponseCallback
    ) {
        let startTime = Date()

        enforcePremiumSubscriptionForE2E()

        // Set profile as active (must be done on main thread for @MainActor ProfileManager)
        // saveProfile first so the profile exists in the array before setActiveProfile looks for it
        ProfileManager.shared.saveProfile(profile)
        ProfileManager.shared.setActiveProfile(id: profile.id)

        // Create interviewer turn (ResponseManager only responds to interviewer turns)
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: question,
            confidence: 0.95,
            questionCategory: questionCategory,
            utteranceIntent: utteranceIntent
        )
        
        let responseManager = self.responseManager
        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)
        let priorSubstantiveAnswer = responseManager.responseHistory
            .reversed()
            .first { $0.text.split(whereSeparator: { $0.isWhitespace }).count >= 12 }?
            .text
        let priorAnswer = priorSubstantiveAnswer ?? responseManager.currentResponse?.text ?? responseManager.responseHistory.last?.text
        let previousSelectedModel = UserDefaults.standard.string(forKey: "selectedModel")
        let previousAdaptiveSelection = UserDefaults.standard.object(forKey: "adaptiveModelSelection") as? Bool
        
        // Start response generation via Gemini API, with retry/backoff for transient rate limits.
        Task { @MainActor in
            if let modelOverride {
                UserDefaults.standard.set(modelOverride.rawValue, forKey: "selectedModel")
                UserDefaults.standard.set(false, forKey: "adaptiveModelSelection")
            }

            defer {
                if let previousSelectedModel {
                    UserDefaults.standard.set(previousSelectedModel, forKey: "selectedModel")
                } else {
                    UserDefaults.standard.removeObject(forKey: "selectedModel")
                }

                if let previousAdaptiveSelection {
                    UserDefaults.standard.set(previousAdaptiveSelection, forKey: "adaptiveModelSelection")
                } else {
                    UserDefaults.standard.removeObject(forKey: "adaptiveModelSelection")
                }
            }

            // Evaluate the actual first generation, not a cached prior test.
            // Test identifiers must not be appended to the user's context.
            await ResponseCache.shared.clearAll()
            var resolvedResponse: AIResponse?
            var resolvedError: String?

            for attempt in 1...maxRetries {
                let previousResponseId = responseManager.currentResponse?.id
                await throttleRequestsIfNeeded()
                ConversationContextManager.shared.addTurn(turn)
                await responseManager.generateResponse(for: turn, explicitlyRequested: true)

                if let response = await waitForResponse(
                    question: question,
                    previousResponseId: previousResponseId,
                    timeoutSeconds: requestTimeoutSeconds
                ) {
                    let responseText = response.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let responseQuality = ResponseQualityValidator.validate(
                        responseText,
                        question: question,
                        policy: policy,
                        expectedLanguage: profile.interviewLanguage
                    )

                    let cutOff = ResponseQualityValidator.isLikelyCutOff(
                        responseText,
                        minimumWordsForSignal: max(8, policy.minWords / 3)
                    )
                    let hardFailure = responseText.hasPrefix("ERROR:") || cutOff || responseQuality.requiresReplacement

                    if response.isTemplate {
                        resolvedError = "Template fallback received (likely rate-limited on attempt \(attempt))"
                    } else if hardFailure {
                        resolvedError = "Invalid response quality on attempt \(attempt) (cutOff=\(cutOff), requiresReplacement=\(responseQuality.requiresReplacement))"
                    } else {
                        resolvedResponse = response
                        break
                    }

                    if attempt < maxRetries {
                        let backoffNanos = UInt64(Double(attempt) * 2_000_000_000)
                        try? await Task.sleep(nanoseconds: backoffNanos)
                        continue
                    }
                }

                resolvedError = responseManager.lastErrorMessage ??
                    "No response from Gemini API within \(Int(requestTimeoutSeconds))s (attempt \(attempt))"

                if attempt < maxRetries {
                    let backoffNanos = UInt64(Double(attempt) * 2_000_000_000)
                    try? await Task.sleep(nanoseconds: backoffNanos)
                }
            }

            let responseText = resolvedResponse?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let inputTokens = resolvedResponse?.inputTokens ?? 0
            let outputTokens = resolvedResponse?.outputTokens ?? 0
            let modelUsed = resolvedResponse?.model.rawValue ?? modelOverride?.rawValue ?? AIModel.gpt6Luna.rawValue
            
            let latency = Int(Date().timeIntervalSince(startTime) * 1000)
            
            // Validate response quality
            let quality = ResponseQualityValidator.validate(
                responseText,
                question: question,
                policy: policy,
                expectedLanguage: profile.interviewLanguage
            )
            
            // Build metadata
            let metadata = ResponseMetadata(
                timestamp: Date(),
                profileRole: profile.role,
                profileExperienceLevel: profile.experienceLevel,
                profileMeetingType: profile.meetingType.displayName,
                profileTone: profile.tone.displayName,
                profileLength: profile.length.displayName,
                utteranceIntent: utteranceIntent.displayName,
                useBulletPoints: profile.useBulletPoints,
                simpleLanguage: profile.simpleLanguage,
                model: modelUsed,
                question: question,
                questionCategory: questionCategory.displayName,
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                policy: ResponseMetadata.PolicySnapshot(
                    band: String(describing: policy.band),
                    minWords: policy.minWords,
                    maxWords: policy.maxWords,
                    maxSentences: policy.maxSentences,
                    maxOutputTokens: policy.maxOutputTokens
                ),
                latencyMs: latency
            )
            
            // Create quality snapshot
            let qualitySnapshot = ResponseTestResult.QualityScoreSnapshot(
                adjustedConfidence: quality.adjustedConfidence,
                lengthAdherencePenalty: quality.lengthAdherencePenalty,
                fillerPenalty: quality.fillerPenalty,
                placeholderPenalty: quality.placeholderPenalty,
                questionEchoPenalty: quality.questionEchoPenalty,
                substancePenalty: quality.substancePenalty,
                languageMismatchPenalty: quality.languageMismatchPenalty,
                coherencePenalty: quality.coherencePenalty,
                truncationPenalty: quality.truncationPenalty,
                requiresReplacement: quality.requiresReplacement
            )

            let finalResponseText = responseText.isEmpty ? "ERROR: \(resolvedError ?? "No response from Gemini API")" : responseText
            let relevanceSnapshot = TestQualityRules.assessRelevance(
                responseText: finalResponseText,
                question: question,
                questionCategory: questionCategory,
                utteranceIntent: utteranceIntent,
                expectedLanguage: profile.interviewLanguage,
                priorAnswer: priorAnswer
            )
            
            let testResult = ResponseTestResult(
                response: finalResponseText,
                metadata: metadata,
                qualityScore: qualitySnapshot,
                relevance: relevanceSnapshot
            )
            
            self.results.add(testResult)
            completion(testResult, Double(latency) / 1000.0)
        }
    }

    @MainActor
    private func throttleRequestsIfNeeded() async {
        let now = Date()
        let elapsed = now.timeIntervalSince(lastRequestAt)
        if elapsed < minRequestIntervalSeconds {
            let remaining = minRequestIntervalSeconds - elapsed
            let nanos = UInt64(remaining * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
        }
        lastRequestAt = Date()
    }

    @MainActor
    private func waitForResponse(
        question: String,
        previousResponseId: UUID?,
        timeoutSeconds: TimeInterval
    ) async -> AIResponse? {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        
        while Date() < deadline {
            if let response = responseManager.currentResponse {
                let sameQuestion = response.questionText == question
                let hasContent = !response.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let isNewResponse = response.id != previousResponseId
                if sameQuestion && hasContent && isNewResponse && !responseManager.isGenerating {
                    return response
                }
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        return nil
    }

    @MainActor
    private func enforcePremiumSubscriptionForE2E() {
        let service = SubscriptionService.shared

        // Premium plan unlocks highest RPM and avoids free-tier credit caps during E2E validation.
        service.currentPlan = PlanRow(
            id: "unlimited",
            name: "Premium",
            price_usd_cents: 0,
            price_bdt_cents: 0,
            credit_limit: -1,
            usage_limit_minutes: -1,
            max_rpm: 240,
            allowed_models: AIModel.allCases.map(\.rawValue),
            max_languages: 999,
            max_history_sessions: 999,
            features: ["unlimited": true],
            stripe_price_id_usd: nil,
            stripe_price_id_bdt: nil,
            stripe_price_id_usd_annual: nil,
            stripe_price_id_bdt_annual: nil,
            sort_order: 3
        )

        service.subscription = UserSubscriptionResponse(
            plan_id: "unlimited",
            status: "active",
            current_period_end: nil,
            current_period_start: nil,
            cancel_at_period_end: false
        )

        if service.usageSummary == nil {
            let usageJSON = """
            {
              "total_minutes": 0,
              "total_credits": 0,
              "total_requests": 0,
              "period_start": "2026-03-01T00:00:00Z"
            }
            """
            if let data = usageJSON.data(using: .utf8),
               let usage = try? JSONDecoder().decode(UsageSummaryRow.self, from: data) {
                service.usageSummary = usage
            }
        }

        service.pendingLocalCredits = 0

        // Default E2E baseline is flash-lite unless a test explicitly overrides it.
        if UserDefaults.standard.string(forKey: "selectedModel") == nil {
            UserDefaults.standard.set(AIModel.gpt6Luna.rawValue, forKey: "selectedModel")
        }
    }
    
    /// Get all collected results
    public func getResults() -> [ResponseTestResult] {
        (results.copy() as? [ResponseTestResult]) ?? []
    }
    
    /// Clear collected results
    public func clear() {
        results.removeAllObjects()
    }
}
