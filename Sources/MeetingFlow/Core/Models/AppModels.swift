import Foundation

// MARK: - Speaker Label

/// Identifies which participant in the conversation is speaking.
public enum SpeakerLabel: String, Codable, Sendable, Hashable {
    case interviewer
    case candidate
    case ai
    case unknown
}

// MARK: - Question Category

/// Categorization of interview question types for tailored prompt engineering.
public enum QuestionCategory: String, Codable, Sendable, CaseIterable, Hashable {
    case behavioral    = "behavioral"    // "Tell me about a time..."
    case technical     = "technical"     // "How does X work?"
    case situational   = "situational"   // "What would you do if..."
    case competency    = "competency"    // "What are your strengths?"
    case roleplay      = "roleplay"      // Scenario-based
    case smallTalk     = "small_talk"    // Introductory / closing
    case caseStudy     = "case_study"    // "Let's work through a scenario..."
    case systemDesign  = "system_design" // "Design a system that..."
    case cultureFit    = "culture_fit"   // "How would your coworkers describe you?"
    case unknown       = "unknown"       // Fallback

    /// Human-readable label for UI display.
    public var displayName: String {
        switch self {
        case .behavioral:   return "Behavioral"
        case .technical:    return "Technical"
        case .situational:  return "Situational"
        case .competency:   return "Competency"
        case .roleplay:     return "Role-play"
        case .smallTalk:    return "Small Talk"
        case .caseStudy:    return "Case Study"
        case .systemDesign: return "System Design"
        case .cultureFit:   return "Culture Fit"
        case .unknown:      return "General"
        }
    }
}

// MARK: - Utterance Intent

/// Lightweight intent classification for deciding how the app should respond to a spoken turn.
public enum UtteranceIntent: String, Codable, Sendable, CaseIterable, Hashable {
    case question
    case checkIn
    case acknowledgement
    case instruction
    case scheduling
    case statement
    case filler
    case unknown

    public var displayName: String {
        switch self {
        case .question: return "Question"
        case .checkIn: return "Check-in"
        case .acknowledgement: return "Acknowledgement"
        case .instruction: return "Instruction"
        case .scheduling: return "Scheduling"
        case .statement: return "Statement"
        case .filler: return "Filler"
        case .unknown: return "General"
        }
    }

    public var prefersBriefReply: Bool {
        switch self {
        case .question, .statement:
            return false
        case .checkIn, .acknowledgement, .instruction, .scheduling, .filler, .unknown:
            return true
        }
    }
}

// MARK: - Interaction Intent

/// Focused controls for reshaping the current live answer without losing its grounding.
/// Presented as compact buttons below each completed AI response.
public enum InteractionIntent: String, CaseIterable, Identifiable, Sendable {
    case shorter
    case giveExample
    case moreTechnical
    case strongerResult
    case clarify
    case discovery
    case handleObjection
    case nextStep
    case recap
    case decision
    case action

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .shorter:        return "Shorter"
        case .giveExample:    return "Add example"
        case .moreTechnical:  return "More technical"
        case .strongerResult: return "Stronger result"
        case .clarify:        return "Ask back"
        case .discovery: return "Ask a question"
        case .handleObjection: return "Handle objection"
        case .nextStep: return "Next step"
        case .recap: return "Recent recap"
        case .decision: return "Decision"
        case .action: return "Action item"
        }
    }

    public var icon: String {
        switch self {
        case .shorter:        return "text.badge.minus"
        case .giveExample:    return "lightbulb"
        case .moreTechnical:  return "terminal"
        case .strongerResult: return "chart.line.uptrend.xyaxis"
        case .clarify:        return "questionmark.bubble"
        case .discovery: return "bubble.left.and.bubble.right"
        case .handleObjection: return "arrow.triangle.branch"
        case .nextStep: return "arrow.right.circle"
        case .recap: return "text.alignleft"
        case .decision: return "checkmark.circle"
        case .action: return "checklist"
        }
    }

    /// Instruction appended to the AI prompt for this intent.
    public var promptInstruction: String {
        rawPromptInstruction + " Do not invent facts, names, amounts, deadlines or commitments."
    }

    public var systemInstructionOverride: String {
        var instruction = "LIVE CONTROL: Follow the user's selected task instead of answering the original question again. The task overrides the usual answer format, but never the supplied facts or constraints. Return only the requested result, without an introduction or meta commentary."
        if self == .discovery {
            instruction += " Return exactly one concise question about a missing fact. Do not presume unmentioned features or technologies, or list unsupported choices. Do not add acknowledgements, an answer, a second question or alternative wording."
        } else if self == .clarify {
            instruction += " Return exactly one concise question about a missing fact, or exactly \"No question needed\" when nothing is missing. Do not presume unmentioned features or technologies, or list unsupported choices. Do not add acknowledgements, an answer, a second question or alternative wording."
        }
        return instruction + "\nSelected task: " + promptInstruction
    }

    private var rawPromptInstruction: String {
        switch self {
        case .shorter:
            return "Make the previous response shorter using fewer words. Preserve its purpose: if it is a question, return one shorter question; otherwise use at most two short speakable sentences. Remove filler. Do not invent facts, metrics, tools, or experience."
        case .giveExample:
            return "Add one concise, concrete example using only evidence in the profile, meeting context, or previous response. If no supported example exists, keep it general and transparent. Do not invent facts, metrics, tools, or experience."
        case .moreTechnical:
            return "Make the previous response more technically precise by explaining the supported mechanism, implementation choice, or trade-off. Do not invent technologies, architecture, metrics, or experience."
        case .strongerResult:
            return "Strengthen the outcome and business impact in the previous response. Lead with the result and use only supported evidence or metrics. Do not invent results, numbers, or experience."
        case .clarify:
            return "Return one short question the user can ask the speaker before answering, or say none is needed. Imagine answering the original question for this speaker right now, using only the original question, the recent conversation and the user's profile. Notice what you would have to guess: a fact the answer turns on, or something the question refers to that the recent conversation never established. If a wrong guess would make the answer miss, ask for that single most important fact in the speaker's own words, in the language of the previous response. If nothing important would have to be guessed, return exactly: No question needed. Do not answer the original question and do not invent context, facts, or assumptions."
        case .discovery:
            return "Suggest one useful discovery question to understand the other person's needs. Use the recent conversation; do not repeat an already answered question."
        case .handleObjection:
            return "Acknowledge the most recent concern and suggest a concise response using only supplied facts. Never offer an unapproved discount, deadline, scope or guarantee. Ask a clarification if needed."
        case .nextStep:
            return "Suggest one next step based on the recent conversation. Label it as a suggestion, never as an agreed commitment. Do not invent an owner or deadline."
        case .recap:
            return "Summarize only the supplied recent human conversation in at most three short bullets. Distinguish agreements from suggestions. Do not treat an AI answer as something a participant said."
        case .decision:
            return "Identify the latest explicitly agreed decision in the supplied human conversation. Use exactly two lines: Decision: <decision> and Evidence: <verbatim transcript quote in double quotes>. If no decision was agreed, return only No decision captured. Never turn a proposal into a decision."
        case .action:
            return "Identify an explicitly committed action in the supplied human conversation. Use four labeled lines: Action: <action>, Owner: <explicit owner or Not assigned>, Due: <explicit deadline or Not specified>, Evidence: <verbatim transcript quote in double quotes>. If absent, return only No action captured."
        }
    }

    /// Small controls should not spend the full output allowance for a normal answer.
    public var outputTokenLimit: Int? {
        switch self {
        case .shorter: return 220
        case .clarify: return 128
        case .giveExample, .moreTechnical, .strongerResult: return nil
        case .discovery, .handleObjection, .nextStep, .recap, .decision, .action: return 384
        }
    }

    public static func available(for type: MeetingType) -> [InteractionIntent] {
        switch type {
        case .interview: [.clarify, .shorter, .giveExample, .moreTechnical, .strongerResult]
        case .clientCall: [.clarify, .shorter, .discovery, .handleObjection, .nextStep]
        case .presentation: [.clarify, .shorter, .giveExample, .recap, .nextStep]
        default: [.clarify, .shorter, .recap, .decision, .action]
        }
    }
}

// MARK: - Transcription Engine

/// Available Speech-to-Text engines.
public enum TranscriptionEngine: String, CaseIterable, Sendable {
    case whisper = "whisper"
    case appleDictation = "apple_dictation"
    case nova3 = "nova_3"
    case deepgramFlux = "deepgram_flux"
    case soniox = "soniox"
    case assemblyAI = "assemblyai"
    case assemblyAIEnglish = "assemblyai_english"

    public var displayName: String {
        switch self {
        case .whisper: return "Local Whisper Model"
        case .appleDictation: return "Apple System Dictation"
        case .nova3: return "Deepgram Nova-3"
        case .deepgramFlux: return "Deepgram Flux (Live)"
        case .soniox: return "Soniox (Live)"
        case .assemblyAI: return "AssemblyAI Universal-3.6 Pro (Live)"
        case .assemblyAIEnglish: return "AssemblyAI Universal-Streaming English (Live)"
        }
    }

    public var description: String {
        switch self {
        case .whisper:
            return "Runs on your Mac. Private and free, but uses more memory."
        case .appleDictation:
            return "Built-in macOS dictation. Free and efficient; may miss technical terms."
        case .nova3:
            return "Live cloud transcription with revisable interim words. Uses credits and sends audio for processing."
        case .deepgramFlux:
            return "Live cloud transcription with the lowest delay. Uses credits and sends audio for processing."
        case .soniox:
            return "Live cloud transcription in 60+ languages at the lowest cloud credit cost. Sends audio for processing."
        case .assemblyAI:
            return "Live cloud transcription with punctuation and technical terms right in 18 languages. Uses credits and sends audio for processing."
        case .assemblyAIEnglish:
            return "Live cloud transcription for English only, at a third of the Pro model's credit cost. Sends audio for processing."
        }
    }

    /// Whether the engine detects end-of-turn itself.
    ///
    /// Batch engines cannot detect turn boundaries themselves. Streaming
    /// Deepgram engines report the boundary directly, so the app can commit as
    /// soon as the provider finalizes the utterance.
    public var detectsEndOfTurn: Bool {
        self == .deepgramFlux || self == .nova3 || self == .soniox || self == .assemblyAI || self == .assemblyAIEnglish
    }

    // MARK: - Cost and quality disclosure
    //
    // Transcription is roughly 88% of what an assisted meeting minute costs, and
    // the gap between the options is a factor of infinity — the local engines
    // are free. Choosing an engine is therefore the single largest cost decision
    // a user makes, and it was previously presented as a pure quality tradeoff
    // with no price attached at all.
    //
    // Everything below is disclosure, not enforcement. The server meters the
    // real thing.

    /// Buffered credits consumed per minute of meeting, per active audio lane.
    /// Zero means the engine runs on-device and costs nothing.
    ///
    /// A typical meeting runs two lanes (your microphone and the other party's
    /// audio), so the figure a user actually spends is roughly double this.
    public var creditsPerLaneMinute: Double {
        switch self {
        case .whisper, .appleDictation:
            return 0
        case .nova3:
            return AppConfig.novaMonolingualLanguages.contains(WhisperModelResolver.currentLanguageCode())
                ? AppConfig.creditCostNovaStreamingPerLaneMinute
                : AppConfig.creditCostNovaMultilingualStreamingPerLaneMinute
        case .deepgramFlux:
            return WhisperModelResolver.currentLanguageCode() == "en"
                ? AppConfig.creditCostFluxPerLaneMinute
                : AppConfig.creditCostFluxMultilingualPerLaneMinute
        case .soniox:
            return AppConfig.creditCostSonioxPerLaneMinute
        case .assemblyAI:
            return AppConfig.creditCostAssemblyAIPerLaneMinute
        case .assemblyAIEnglish:
            return AppConfig.creditCostAssemblyAIEnglishPerLaneMinute
        }
    }

    /// Whether audio leaves the machine. This belongs next to the price because
    /// for some users it is the deciding factor and for others it is a blocker.
    public var runsOnDevice: Bool {
        self == .whisper || self == .appleDictation
    }

    public enum AccuracyGrade: String, Sendable {
        case highest = "Highest"
        case high = "High"
        case moderate = "Moderate"
    }

    /// The measured `accuracy` figure restated in words, for the picker.
    ///
    /// Derived from the same number rather than hand-listed beside it, so the
    /// label can never drift away from the score it is supposed to describe.
    public var accuracyGrade: AccuracyGrade {
        switch accuracy {
        case 0.95...: return .highest
        case 0.90..<0.95: return .high
        default: return .moderate
        }
    }

    /// Typical delay between a speaker finishing and the transcript settling.
    public var latencyLabel: String {
        switch self {
        case .deepgramFlux:   return "Fastest — live"
        case .nova3:          return "Fast — live interim words"
        case .soniox:         return "Fast — live"
        case .assemblyAI:     return "Fast — live"
        case .assemblyAIEnglish: return "Fast — live"
        case .whisper:        return "Slower — depends on your Mac"
        case .appleDictation: return "Fast — live"
        }
    }

    /// What this engine is best at, in a few words, for the picker row.
    public var strength: String {
        switch self {
        case .soniox:         return "Lowest cloud cost"
        case .assemblyAI:     return "Cleanest punctuation"
        case .assemblyAIEnglish: return "English, low cost"
        case .nova3:          return "Highest accuracy"
        case .deepgramFlux:   return "Fastest captions"
        case .whisper:        return "Most private"
        case .appleDictation: return "Lightest on your Mac"
        }
    }

    /// One line pairing what an engine costs with what it gives, for the picker.
    public var costSummary: String {
        guard creditsPerLaneMinute > 0 else {
            return "Free · stays on this Mac"
        }
        let perMinute = creditsPerLaneMinute
        return String(format: "≈%.1f credits/min per audio lane", perMinute)
    }

    /// Estimated credits for a meeting of `minutes` at `lanes` active lanes.
    /// Used to answer "what will this call cost me" before it starts.
    public func estimatedCredits(minutes: Double, lanes: Int = 2) -> Double {
        creditsPerLaneMinute * Double(max(1, lanes)) * max(0, minutes)
    }

    public var expectedLatencyMs: Int {
        switch self {
        case .whisper: return 130
        case .appleDictation: return 50
        case .nova3: return 300
        case .deepgramFlux: return 260
        // Measured 2026-09-27: first words ~0.9s after speech onset, turn end
        // ~0.7-0.8s after speech stops, versus ~0.45s for Flux.
        case .soniox: return 750
        // Measured 2026-11-01 on 12 clips: first words ~0.4s after speech
        // onset, turn end ~0.7-0.9s after speech stops.
        case .assemblyAI: return 700
        // Measured 2026-11-01 on 12 clips: first words ~0.95s after speech
        // onset (slower than Pro), turn end ~0.7s after speech stops.
        case .assemblyAIEnglish: return 700
        }
    }

    public var accuracy: Double {
        switch self {
        case .whisper: return 0.89
        case .appleDictation: return 0.90
        case .nova3: return 0.98
        // Deepgram documents Flux as matching Nova-3's word error rate; it trades
        // features (diarization, smart formatting) for turn detection, not accuracy.
        case .deepgramFlux: return 0.98
        // 0% WER across the English and Spanish benchmark clips; kept a notch
        // under Deepgram until it has real-meeting mileage.
        case .soniox: return 0.97
        // 0% WER on 12 clean and noisy synthetic clips; synthetic speech is
        // easier than a real meeting, so it sits with Soniox until it has
        // real-meeting mileage.
        case .assemblyAI: return 0.97
        // 4.3% word error rate on the same 12 clips, almost all of it
        // formatting ("12" for "12%", "limit" for "limiter"); below Pro.
        case .assemblyAIEnglish: return 0.95
        }
    }
}

/// How microphone and system-audio transcription are routed.
public enum TranscriptionRoutingMode: String, CaseIterable, Sendable {
    case smartSaver = "smart_saver"
    case cloudQuality = "cloud_quality"
    case localPrivacy = "local_privacy"

    public var displayName: String {
        switch self {
        case .smartSaver: return "Smart Saver"
        case .cloudQuality: return "Cloud Quality"
        case .localPrivacy: return "Local Privacy"
        }
    }

    public var description: String {
        switch self {
        case .smartSaver:
            return "Your voice is transcribed on this Mac; the other side uses live cloud captions."
        case .cloudQuality:
            return "Both sides use the cloud engine you choose below, for the best accuracy. Uses the most credits."
        case .localPrivacy:
            return "Both sides are transcribed on this Mac and transcription uses no credits. AI answers still use the cloud."
        }
    }

    /// The mode suggested to everyone: live captions for the other side at the
    /// lowest cloud rate, with your own voice kept on this Mac.
    public var isRecommended: Bool { self == .smartSaver }

    /// Who should pick this mode, in two or three words.
    public var bestFor: String {
        switch self {
        case .smartSaver: return "Best balance"
        case .cloudQuality: return "Most accurate"
        case .localPrivacy: return "Free and private"
        }
    }

    /// Relative accuracy and privacy on a 1–3 scale. The three modes trade one
    /// against the other, so the cards show them as matching meters.
    public var accuracyLevel: Int {
        switch self {
        case .smartSaver: return 2
        case .cloudQuality: return 3
        case .localPrivacy: return 1
        }
    }

    public var privacyLevel: Int {
        switch self {
        case .smartSaver: return 2
        case .cloudQuality: return 1
        case .localPrivacy: return 3
        }
    }

    /// Transcription credits per meeting minute, where the mode fixes its
    /// engines. Smart Saver streams only the other side, through Soniox; your
    /// microphone is transcribed on this Mac for free. `nil` for Cloud Quality,
    /// whose cost depends on the engine picked below it.
    public var fixedCreditsPerMinute: Double? {
        switch self {
        case .smartSaver: return TranscriptionEngine.soniox.creditsPerLaneMinute
        case .localPrivacy: return 0
        case .cloudQuality: return nil
        }
    }
}


// MARK: - Supported Language

/// Languages supported by Whisper for transcription and the AI for responses.
public struct SupportedLanguage: Identifiable, Hashable, Sendable {
    public var id: String { code }
    public let code: String
    public let displayName: String

    public static let all: [SupportedLanguage] = [
        SupportedLanguage(code: "en", displayName: "English"),
        SupportedLanguage(code: "es", displayName: "Spanish"),
        SupportedLanguage(code: "fr", displayName: "French"),
        SupportedLanguage(code: "de", displayName: "German"),
        SupportedLanguage(code: "ja", displayName: "Japanese"),
        SupportedLanguage(code: "zh", displayName: "Chinese (Simplified)"),
        SupportedLanguage(code: "hi", displayName: "Hindi"),
        SupportedLanguage(code: "pt", displayName: "Portuguese"),
        SupportedLanguage(code: "ar", displayName: "Arabic"),
        SupportedLanguage(code: "ko", displayName: "Korean"),
        SupportedLanguage(code: "it", displayName: "Italian"),
        SupportedLanguage(code: "nl", displayName: "Dutch"),
        SupportedLanguage(code: "ru", displayName: "Russian"),
        SupportedLanguage(code: "tr", displayName: "Turkish"),
        SupportedLanguage(code: "pl", displayName: "Polish"),
        SupportedLanguage(code: "sv", displayName: "Swedish"),
        SupportedLanguage(code: "da", displayName: "Danish"),
        SupportedLanguage(code: "no", displayName: "Norwegian"),
        SupportedLanguage(code: "fi", displayName: "Finnish"),
        SupportedLanguage(code: "bn", displayName: "Bengali")
    ]
}


// MARK: - Whisper Model Selection

/// Available Whisper model sizes, balancing speed vs. accuracy.
public enum WhisperModelSize: String, CaseIterable, Sendable {
    case tinyEn  = "tiny.en"
    case baseEn  = "base.en"
    case base    = "base"
    case small   = "small"
    case distilLargeV3 = "distil-large-v3"
    case distilSmallEn = "distil-small.en"

    /// Preserve the saved preference while using the same multilingual Large
    /// v3 Turbo family as Windows. Distil-Whisper large-v3 is trained for English.
    var whisperKitVariant: String {
        self == .distilLargeV3 ? "openai_whisper-large-v3-v20240930" : rawValue
    }

    public var displayName: String { rawValue }

    /// Expected latency on Apple M-series chips (ms).
    public var expectedLatencyMs: Int {
        switch self {
        case .tinyEn: return 60
        case .baseEn: return 110
        case .base:   return 130
        case .small:  return 200
        case .distilLargeV3: return 180
        case .distilSmallEn: return 90
        }
    }

    /// Approximate accuracy percentage.
    public var accuracy: Double {
        switch self {
        case .tinyEn: return 0.85
        case .baseEn: return 0.92
        case .base:   return 0.89
        case .small:  return 0.95
        case .distilLargeV3: return 0.98
        case .distilSmallEn: return 0.94
        }
    }
}

// MARK: - Answer Model

/// The models that generate answers, all served through OpenRouter by the
/// `ai-proxy` Edge Function. The type keeps its historical `AIModel` name
/// because the shared Rust core's generated bindings use it; there are no
/// Gemini models any more (removed 2026-09-24 — qa-eval: GPT-6 Luna 168/168,
/// DeepSeek V4 Flash 153/168).
public enum AIModel: String, CaseIterable, Sendable {
    /// Default for every text job and screen vision.
    case gpt6Luna = "openai/gpt-6-luna"
    /// Automatic fallback only — a different upstream provider.
    case deepSeekV4Flash = "deepseek/deepseek-v4-flash-0731"
    /// User-selectable on every plan.
    case claudeHaiku55 = "anthropic/claude-haiku-5.5"
    /// User-selectable on every plan.
    case deepSeekV41Flash = "deepseek/deepseek-v4.1-flash"
    /// User-selectable on every plan.
    case glm53Flash = "z-ai/glm-5.3-flash"
    /// Premium plan only: hard coding and reasoning questions.
    case claudeSonnet55 = "anthropic/claude-sonnet-5.5"

    /// The models a user can pick, in picker order. DeepSeek V4 Flash 0731 is
    /// left out: it is the automatic fallback, superseded by V4.1 as a choice.
    public static let selectable: [AIModel] = [
        .gpt6Luna, .claudeHaiku55, .deepSeekV41Flash, .glm53Flash, .claudeSonnet55,
    ]

    /// Resolve a model id persisted by an older build (a saved preference, a
    /// cached answer, a queued retry). Every retired Gemini id — and anything
    /// else unknown — resolves to the primary model rather than failing.
    public static func resolving(storedRawValue: String?) -> AIModel {
        storedRawValue.flatMap(AIModel.init(rawValue:)) ?? AppConfig.primaryAIModel
    }

    public var displayName: String {
        switch self {
        case .gpt6Luna: return "GPT-6 Luna"
        case .deepSeekV4Flash: return "DeepSeek V4 Flash"
        case .claudeHaiku55: return "Claude Haiku 5.5"
        case .deepSeekV41Flash: return "DeepSeek V4.1 Flash"
        case .glm53Flash: return "GLM 5.3 Flash"
        case .claudeSonnet55: return "Claude Sonnet 5.5"
        }
    }

    /// Only the Premium plan may use it; the proxy serves GPT-6 Luna otherwise.
    public var isPremium: Bool { self == .claudeSonnet55 }

    /// Can read screenshots. Screens are read by `AppConfig.screenReaderModel`
    /// unless Claude Sonnet is picked (the proxy enforces the same rule).
    public var readsImages: Bool {
        switch self {
        case .gpt6Luna, .claudeHaiku55, .claudeSonnet55: return true
        case .deepSeekV4Flash, .deepSeekV41Flash, .glm53Flash: return false
        }
    }

    /// One-line guidance shown in Settings to help users choose quickly.
    public var useCaseHint: String {
        switch self {
        case .gpt6Luna:
            return "Recommended — accurate, fast answers."
        case .deepSeekV4Flash:
            return "Faster first word, less accurate. Used automatically if GPT-6 Luna is unavailable."
        case .claudeHaiku55:
            return "Anthropic's fast model. Fuller, natural answers at a similar cost."
        case .deepSeekV41Flash:
            return "Quickest first word. Good for short, simple questions."
        case .glm53Flash:
            return "Low-cost alternative for everyday questions."
        case .claudeSonnet55:
            return "Best for coding and hard problems. About 3–6 credits per answer; the others use under 1."
        }
    }

    /// Approximate cost per 1M input tokens in USD (OpenRouter list, 2026-09-24).
    /// The proxy bills what OpenRouter actually charged; this is for estimates.
    public var inputCostPerMillionTokens: Double {
        switch self {
        case .gpt6Luna, .claudeHaiku55: return 0.10
        case .deepSeekV4Flash: return 0.087
        case .deepSeekV41Flash: return 0.14
        case .glm53Flash: return 0.15
        case .claudeSonnet55: return 2.00
        }
    }

    /// Approximate cost per 1M output tokens in USD.
    public var outputCostPerMillionTokens: Double {
        switch self {
        case .gpt6Luna, .claudeHaiku55, .glm53Flash: return 0.50
        case .deepSeekV4Flash: return 0.35
        case .deepSeekV41Flash: return 0.42
        case .claudeSonnet55: return 10.00
        }
    }
}

// MARK: - App Error

/// Typed error hierarchy for the entire application.
public enum AppError: Error, LocalizedError, Sendable {
    // API
    case rateLimitExceeded(retryAfter: TimeInterval, message: String? = nil)
    case invalidAPIKey
    case modelOverloaded
    case contextWindowExceeded
    case safetyFiltered(reason: String)
    case apiResponseMalformed
    /// The proxy refused because the account's email is not confirmed yet.
    /// Distinct from `invalidAPIKey`: signing out and back in does not fix it.
    case emailVerificationRequired(message: String?)
    /// The proxy refused because the current plan does not include this feature
    /// (vision tier, model allowlist, capability, saved-profile limit) or the
    /// monthly credit allowance is spent.
    case planUpgradeRequired(message: String?)

    // Network
    case networkUnavailable
    case timeout(after: TimeInterval)
    case requestFailed(statusCode: Int, body: String)

    // STT
    case audioInputUnavailable
    case audioPermissionDenied
    case transcriptionFailed(reason: String)
    case modelNotFound(name: String)

    // Storage
    case keychainAccessFailed(status: OSStatus)
    case databaseError(underlying: Error)
    case cacheCorrupted

    // UI
    case hotkeyRegistrationFailed
    case overlayCreationFailed

    public var errorDescription: String? {
        switch self {
        case .rateLimitExceeded(let t, let message): return message ?? "Rate limit exceeded. Retry in \(Int(t))s."
        case .invalidAPIKey:                 return "Authentication failed. Please re-login or check your subscription."
        case .modelOverloaded:               return "AI model is busy. No answer was generated."
        case .contextWindowExceeded:         return "Conversation too long. Summarizing history."
        case .safetyFiltered(let r):         return "Response filtered: \(r)"
        case .apiResponseMalformed:          return "Selected model returned an incompatible response."
        case .emailVerificationRequired(let m): return m ?? "Email address not confirmed."
        case .planUpgradeRequired(let m):    return m ?? "Not included in the current plan."
        case .networkUnavailable:            return "No internet connection. No answer was generated."
        case .timeout(let t):               return "Request timed out after \(Int(t))s."
        case .requestFailed(let c, _):       return "API request failed (HTTP \(c))."
        case .audioInputUnavailable:         return "Microphone unavailable."
        case .audioPermissionDenied:         return "Microphone access denied. Enable in System Settings."
        case .transcriptionFailed(let r):   return "Transcription failed: \(r)"
        case .modelNotFound(let n):          return "Whisper model not found: \(n). Run 'make whisper-model'."
        case .keychainAccessFailed(let s):  return "Keychain error (OSStatus \(s))."
        case .databaseError(let e):          return "Database error: \(e.localizedDescription)"
        case .cacheCorrupted:                return "Response cache corrupted. Clearing and rebuilding."
        case .hotkeyRegistrationFailed:      return "Could not register global hotkey. Check Accessibility permissions."
        case .overlayCreationFailed:         return "Could not create overlay window."
        }
    }

    /// Whether this error should trigger silent offline fallback mode (template response).
    /// Only true for genuine connectivity failures where the user expects graceful degradation.
    /// Rate limit / overload errors should show explicit error cards so users know what happened.
    public var requiresOfflineFallback: Bool {
        switch self {
        case .networkUnavailable, .timeout:
            return true
        case .requestFailed(let statusCode, _):
            // HTTP 0 means transport-layer failure (DNS/socket/cancelled handshake)
            return statusCode <= 0
        case .rateLimitExceeded, .modelOverloaded,
             .invalidAPIKey, .contextWindowExceeded, .safetyFiltered, .apiResponseMalformed,
             .emailVerificationRequired, .planUpgradeRequired,
             .audioInputUnavailable, .audioPermissionDenied, .transcriptionFailed, .modelNotFound,
             .keychainAccessFailed, .databaseError, .cacheCorrupted,
             .hotkeyRegistrationFailed, .overlayCreationFailed:
            return false
        }
    }

    /// User-displayable short description for error banners (no technical jargon).
    public var userFacingMessage: String {
        switch self {
        case .rateLimitExceeded(_, let msg):
            // A rate limit is pacing, never a spent allowance — that arrives as
            // `planUpgradeRequired` — so this must not read as an upsell.
            return msg ?? "Too many requests at once. Live answers resume in a moment."
        case .modelOverloaded:
            return "AI model is busy. Try again in a few seconds."
        case .networkUnavailable:
            return "No internet connection. Check your network and try again."
        case .timeout:
            return "Request timed out — the AI took too long to respond."
        case .invalidAPIKey:
            return "Session expired or invalid. Please sign out and back in to reconnect."
        case .requestFailed(let code, _) where code == 429:
            return "Too many requests. Wait a moment before trying again."
        case .requestFailed(let code, _) where code >= 500:
            return "AI service temporarily unavailable. Try again in a few seconds."
        case .apiResponseMalformed:
            return "This model is not available right now. Try again in a moment."
        case .emailVerificationRequired(let message):
            // Never "sign out and back in" — the link in the signup email is the
            // only thing that clears this, and sending the user to re-auth just
            // loops them through a flow that cannot help.
            return message ?? "Confirm your email address to start using AI features. Check your inbox for the link."
        case .planUpgradeRequired(let message):
            return message ?? "This feature is not included in your current plan."
        case .requestFailed(let code, _) where code == 402:
            return "The AI service is temporarily out of capacity. This is on our side — please try again shortly."

        // The cases below have technical `errorDescription` text intended for
        // logs. They previously fell through to `localizedDescription`, so a
        // user could be shown an OSStatus number, a raw provider string, or —
        // worst — `modelNotFound`'s "Run 'make whisper-model'", which is an
        // instruction to a developer holding a checkout of this repository.
        case .modelNotFound:
            return "The offline speech model isn't ready yet. Reopen Settings › Audio & Model to finish setting it up, or switch to cloud transcription."
        case .keychainAccessFailed:
            return "macOS blocked access to your saved credentials. Unlock your login keychain in Keychain Access, then try again."
        case .databaseError, .cacheCorrupted:
            return "Couldn’t read local data. Restart Meeting Flow and try again. Check storage space and folder permissions if history is still unavailable."
        case .audioInputUnavailable:
            return "No microphone is available. Check your input device in System Settings › Sound."
        case .transcriptionFailed:
            return "Couldn't transcribe that audio. Check your connection and try speaking again."
        case .safetyFiltered:
            return "That response was blocked by the safety filter. Try rephrasing the question."
        case .contextWindowExceeded:
            return "This conversation is long, so earlier turns are being summarized to make room."
        case .hotkeyRegistrationFailed:
            return "The global shortcut couldn't be registered. Grant Accessibility access in System Settings › Privacy & Security."
        case .overlayCreationFailed:
            return "The overlay window couldn't be opened. Restart Meeting Flow, and check that no other app is blocking overlays."
        case .audioPermissionDenied:
            return "Microphone access is off. Turn it on in System Settings › Privacy & Security › Microphone, then restart Meeting Flow."
        case .requestFailed:
            return "The AI service returned an unexpected response. Try again in a few seconds."
        }
    }
}

// MARK: - Meeting Type

public enum MeetingType: String, Codable, CaseIterable, Sendable {
    case interview = "Interview"
    case meeting = "Business Meeting"
    case clientCall = "Client / Support Call"
    case presentation = "Presentation / Workshop"
    case casual = "Casual Conversation"
    case brainstorming = "Brainstorming / Ideation"
    case unknown = "General"

    public var displayName: String { rawValue }

    /// Decode legacy meeting type values from saved profiles
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        switch rawValue {
        case "Interview": self = .interview
        case "Business Meeting", "Team Sync / Standup", "1:1 Meeting", "Project Planning":
            self = .meeting
        case "Client / Support Call", "Sales / Client Meeting", "Customer Support / Success":
            self = .clientCall
        case "Presentation/Speech", "Training / Workshop", "Presentation / Workshop":
            self = .presentation
        case "Casual Conversation", "Networking Event":
            self = .casual
        case "Brainstorming / Ideation": self = .brainstorming
        default: self = .unknown
        }
    }
}

// MARK: - Tone & Length Preferences

public enum ResponseTone: String, Codable, CaseIterable, Sendable {
    case formal = "Formal & Professional"
    case casual = "Friendly & Casual"
    case technical = "Highly Technical"
    case executive = "Executive/Strategic"
    case balanced = "Balanced"
    
    public var displayName: String { rawValue }
}

public enum ResponseLength: String, Codable, CaseIterable, Sendable {
    case concise = "Concise & Direct"
    case detailed = "Detailed & Thorough"
    case comprehensive = "Comprehensive"
    
    public var displayName: String { rawValue }

    /// Adaptive max output tokens — avoids over-generating for short responses.
    /// Non-English languages (especially non-Latin scripts like Bengali, Hindi, Arabic)
    /// use 2-3x more tokens per word, so we multiply by 2x for non-English.
    /// Concise: 384 tokens (~50-90 words), Detailed: 768 (~100-180 words),
    /// Comprehensive: 1536 (~180-320 words + STAR format).
    public var maxOutputTokens: Int {
        let isNonEnglish = WhisperModelResolver.currentLanguageCode() != "en"
        let multiplier = isNonEnglish ? 2 : 1
        switch self {
        case .concise:       return 384 * multiplier
        case .detailed:      return 768 * multiplier
        case .comprehensive: return 1536 * multiplier
        }
    }
}

// MARK: - User Profile

/// Defines a comprehensive user profile for tailoring AI responses.
public struct UserProfile: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var profileName: String
    
    // Core details
    public var industry: String
    public var role: String
    public var experienceLevel: String
    
    // Preferences
    public var meetingType: MeetingType
    public var tone: ResponseTone
    public var length: ResponseLength
    
    public var useBulletPoints: Bool
    public var simpleLanguage: Bool
    
    // Additional Context (Personalized instructions)
    public var extraContext: String
    
    // Smart Profile Fill (Raw resume or parsed summary)
    public var resumeText: String
    
    // Specific Job details
    public var companyName: String
    public var jobDescription: String
    public var jobPostURL: String
    
    /// P2: Interview language code (e.g. "en", "ja", "es", "de").
    /// Determines WhisperKit model variant and system prompt language.
    public var interviewLanguage: String
    public var meetingContext: MeetingContext?
    
    public init(
        id: UUID = UUID(),
        profileName: String = "Default Profile",
        industry: String = "Tech",
        role: String = "Software Engineer",
        experienceLevel: String = "Mid-Level",
        meetingType: MeetingType = .interview,
        tone: ResponseTone = .balanced,
        length: ResponseLength = .detailed,
        useBulletPoints: Bool = true,
        simpleLanguage: Bool = false,
        extraContext: String = "",
        resumeText: String = "",
        companyName: String = "",
        jobDescription: String = "",
        jobPostURL: String = "",
        interviewLanguage: String = "en",
        meetingContext: MeetingContext? = nil
    ) {
        self.id = id
        self.profileName = profileName
        self.industry = industry
        self.role = role
        self.experienceLevel = experienceLevel
        self.meetingType = meetingType
        self.tone = tone
        self.length = length
        self.useBulletPoints = useBulletPoints
        self.simpleLanguage = simpleLanguage
        self.extraContext = extraContext
        self.resumeText = resumeText
        self.companyName = companyName
        self.jobDescription = jobDescription
        self.jobPostURL = jobPostURL
        self.interviewLanguage = interviewLanguage
        self.meetingContext = meetingContext
    }

    public var cacheFingerprintSource: String {
        [
            profileName,
            industry,
            role,
            experienceLevel,
            meetingType.displayName,
            tone.rawValue,
            length.rawValue,
            useBulletPoints.description,
            simpleLanguage.description,
            extraContext,
            resumeText,
            companyName,
            jobDescription,
            jobPostURL,
            interviewLanguage,
            meetingContext?.promptText ?? ""
        ].joined(separator: "\u{241E}")
    }
}

public extension UserProfile {
    func evaluationVariant(
        suiteName: String,
        variantIndex: Int,
        totalVariants: Int
    ) -> UserProfile {
        var variant = self
        variant.id = UUID()
        variant.profileName = "\(profileName)_\(suiteName)_v\(variantIndex)"

        // Test identity belongs in metadata; changing context contaminates
        // comparisons intended to isolate tone, length or formatting.

        return variant
    }
}
