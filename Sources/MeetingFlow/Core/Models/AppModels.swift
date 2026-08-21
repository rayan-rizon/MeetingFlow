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

/// Intent-based "Tell Me More" interaction types.
/// Presented as bubble buttons below each AI response.
public enum InteractionIntent: String, CaseIterable, Identifiable, Sendable {
    case elaborate    // Expand on the current response in more depth
    case giveExample  // Provide a concrete example related to the response
    case nextPoint    // Move to the next key point or angle

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .elaborate:   return "Elaborate"
        case .giveExample: return "Give Example"
        case .nextPoint:   return "Next Point"
        }
    }

    public var icon: String {
        switch self {
        case .elaborate:   return "text.justify.leading"
        case .giveExample: return "lightbulb"
        case .nextPoint:   return "arrow.right"
        }
    }

    /// Instruction appended to the AI prompt for this intent.
    public var promptInstruction: String {
        switch self {
        case .elaborate:
            return "Elaborate on your previous response with more depth, detail, and nuance. Expand on key points, add supporting reasoning, and provide a more comprehensive answer."
        case .giveExample:
            return "Provide a concrete, specific real-world example that illustrates the key point of your previous response. Make it vivid and relatable."
        case .nextPoint:
            return "Move on to the next important point, angle, or consideration related to the original question. Don't repeat what you already said — introduce a new dimension."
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

    public var displayName: String {
        switch self {
        case .whisper: return "Local Whisper Model"
        case .appleDictation: return "Apple System Dictation"
        case .nova3: return "Deepgram Nova-3"
        case .deepgramFlux: return "Deepgram Flux (Live)"
        }
    }

    public var description: String {
        switch self {
        case .whisper:
            return "Local high-accuracy AI transcription. Runs entirely on your device."
        case .appleDictation:
            return "Zero-download built-in macOS dictation. Highly efficient, but may struggle with deep technical jargon."
        case .nova3:
            return "Fast cloud transcription through OpenRouter. Uses Deepgram Nova-3 for accurate final text."
        case .deepgramFlux:
            return "Streaming transcription with built-in end-of-turn detection. Lowest delay between a question ending and an answer starting."
        }
    }

    /// Whether the engine detects end-of-turn itself.
    ///
    /// The batch engines cannot: the app has to wait out its own VAD silence
    /// hangover before it even sends the audio, which is the largest fixed delay
    /// in the pipeline. A streaming engine reports the turn boundary directly,
    /// so that wait disappears rather than being tuned down.
    public var detectsEndOfTurn: Bool {
        self == .deepgramFlux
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
            return AppConfig.creditCostSTTPerMinute
        case .deepgramFlux:
            return WhisperModelResolver.currentLanguageCode() == "en"
                ? AppConfig.creditCostFluxPerLaneMinute
                : AppConfig.creditCostFluxMultilingualPerLaneMinute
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
        case .deepgramFlux:   return "Fastest — word by word"
        case .nova3:          return "Moderate — settles per phrase"
        case .whisper:        return "Slower — depends on your hardware"
        case .appleDictation: return "Fast — word by word"
        }
    }

    /// One line pairing what an engine costs with what it gives, for the picker.
    public var costSummary: String {
        guard creditsPerLaneMinute > 0 else {
            return "Free — runs on your Mac, no credits and no audio uploaded"
        }
        let perMinute = creditsPerLaneMinute
        let twoLane = perMinute * 2
        return String(
            format: "≈%.1f credits per minute per lane (≈%.0f/min for a two-person meeting)",
            perMinute, twoLane
        )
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

// MARK: - Gemini Model

/// Gemini model variants for response generation.
public enum GeminiModel: String, CaseIterable, Sendable {
    case deepSeekV4Flash = "deepseek/deepseek-v4-flash-0731"
    case gemini25Flash = "gemini-2.5-flash"
    case gemini25Pro = "gemini-2.5-pro"
    case gemini2Flash = "gemini-2.0-flash"
    case gemini25FlashLite = "gemini-2.5-flash-lite"
    case gemini3Flash = "gemini-3.0-flash"
    case gemini3Pro = "gemini-3.0-pro"

    public var displayName: String {
        switch self {
        case .deepSeekV4Flash: return "DeepSeek V4 Flash 0731"
        case .gemini25Flash: return "Gemini 2.5 Flash"
        case .gemini25Pro:   return "Gemini 2.5 Pro"
        case .gemini2Flash:  return "Gemini 2.0 Flash"
        case .gemini25FlashLite: return "Gemini 2.5 Flash Lite"
        case .gemini3Flash:  return "Gemini 3.0 Flash"
        case .gemini3Pro:    return "Gemini 3.0 Pro"
        }
    }

    /// One-line guidance shown in Settings to help users choose quickly.
    public var useCaseHint: String {
        switch self {
        case .deepSeekV4Flash:
            return "Recommended. Fast, accurate live coaching through OpenRouter."
        case .gemini25FlashLite:
            return "Fastest and cheapest. Best for quick, short replies."
        case .gemini2Flash:
            return "Fast and stable. Great for everyday interview Q&A."
        case .gemini25Flash:
            return "Best balance of quality and speed for most users."
        case .gemini3Flash:
            return "Fast with stronger reasoning; currently routed to a stable 2.5 backend."
        case .gemini25Pro:
            return "Deepest reasoning. Use for complex/system design answers."
        case .gemini3Pro:
            return "Deep reasoning; currently routed to a stable 2.5 Pro backend."
        }
    }

    /// Approximate cost per 1M input tokens in USD.
    public var inputCostPerMillionTokens: Double {
        switch self {
        case .deepSeekV4Flash: return 0.065
        case .gemini25Flash: return 0.30
        case .gemini25Pro:   return 1.25
        case .gemini2Flash:  return 0.10
        case .gemini25FlashLite: return 0.10
        case .gemini3Flash:  return 0.30
        case .gemini3Pro:    return 1.25
        }
    }

    /// Approximate cost per 1M output tokens in USD.
    public var outputCostPerMillionTokens: Double {
        switch self {
        case .deepSeekV4Flash: return 0.18
        case .gemini25Flash: return 2.50
        case .gemini25Pro:   return 10.00
        case .gemini2Flash:  return 0.40
        case .gemini25FlashLite: return 0.40
        case .gemini3Flash:  return 2.50
        case .gemini3Pro:    return 10.00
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
            return msg ?? "Monthly AI credits exhausted. Upgrade your plan to continue."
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
            return "This model is not available right now. Try Gemini 2.5 Flash."
        default:
            return localizedDescription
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
        case "Sales / Client Meeting", "Customer Support / Success":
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
        interviewLanguage: String = "en"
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
            interviewLanguage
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

        let suffix = "Evaluation variant \(variantIndex) of \(totalVariants) for \(suiteName)."
        if variant.extraContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            variant.extraContext = suffix
        } else {
            variant.extraContext = variant.extraContext + " " + suffix
        }

        return variant
    }
}
