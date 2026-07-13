import Foundation

// MARK: - Swift ↔ Rust Type Conversion Extensions
//
// Phase 2: Bridging helpers that convert between the macOS Swift types
// (AppModels.swift) and the Rust UniFFI-generated types (MeetingFlowCore).
//
// These extensions allow ContextManagerBridge and GeminiClientBridge to
// cleanly convert types without cluttering the bridge files.

#if canImport(MeetingFlowCore)
import MeetingFlowCore

// MARK: - ConversationTurn: Swift → Rust

extension ConversationTurn {
    /// Convert macOS Swift ConversationTurn to the Rust UniFFI equivalent.
    func toRust() -> MeetingFlowCore.ConversationTurn {
        return MeetingFlowCore.ConversationTurn(
            id: id.uuidString,
            speaker: speaker.toRust(),
            text: text,
            timestampMs: Int64(Date().timeIntervalSince1970 * 1000),
            confidence: confidence,
            detectedLanguage: detectedLanguage,
            questionCategory: questionCategory.toRust(),
            utteranceIntent: utteranceIntent.toRust()
        )
    }
}

extension MeetingFlowCore.ConversationTurn {
    /// Convert Rust UniFFI ConversationTurn back to the macOS Swift type.
    func toSwift() -> ConversationTurn {
        return ConversationTurn(
            id: UUID(uuidString: id) ?? UUID(),
            speaker: speaker.toSwift(),
            text: text,
            confidence: confidence,
            detectedLanguage: detectedLanguage
        )
    }
}

// MARK: - SpeakerLabel: Swift ↔ Rust

extension SpeakerLabel {
    func toRust() -> MeetingFlowCore.SpeakerLabel {
        switch self {
        case .interviewer: return .interviewer
        case .candidate:   return .candidate
        case .ai:          return .ai
        case .unknown:     return .unknown
        }
    }
}

extension MeetingFlowCore.SpeakerLabel {
    func toSwift() -> SpeakerLabel {
        switch self {
        case .interviewer: return .interviewer
        case .candidate:   return .candidate
        case .ai:          return .ai
        case .unknown:     return .unknown
        }
    }
}

// MARK: - QuestionCategory: Rust ↔ Swift

extension MeetingFlowCore.QuestionCategory {
    func toSwift() -> QuestionCategory {
        switch self {
        case .behavioral:   return .behavioral
        case .technical:    return .technical
        case .situational:  return .situational
        case .competency:   return .competency
        case .roleplay:     return .roleplay
        case .smallTalk:    return .smallTalk
        case .systemDesign: return .systemDesign
        case .caseStudy:    return .caseStudy
        case .cultureFit:   return .cultureFit
        case .unknown:      return .unknown
        }
    }
}

extension QuestionCategory {
    func toRust() -> MeetingFlowCore.QuestionCategory {
        switch self {
        case .behavioral:   return .behavioral
        case .technical:    return .technical
        case .situational:  return .situational
        case .competency:   return .competency
        case .roleplay:     return .roleplay
        case .smallTalk:    return .smallTalk
        case .systemDesign: return .systemDesign
        case .caseStudy:    return .caseStudy
        case .cultureFit:   return .cultureFit
        case .unknown:      return .unknown
        }
    }
}

// MARK: - UtteranceIntent: Rust ↔ Swift

extension MeetingFlowCore.UtteranceIntent {
    func toSwift() -> UtteranceIntent {
        switch self {
        case .question:        return .question
        case .checkIn:         return .checkIn
        case .acknowledgement: return .acknowledgement
        case .instruction:     return .instruction
        case .scheduling:      return .scheduling
        case .statement:       return .statement
        case .filler:          return .filler
        case .unknown:         return .unknown
        }
    }
}

extension UtteranceIntent {
    func toRust() -> MeetingFlowCore.UtteranceIntent {
        switch self {
        case .question:        return .question
        case .checkIn:         return .checkIn
        case .acknowledgement: return .acknowledgement
        case .instruction:     return .instruction
        case .scheduling:      return .scheduling
        case .statement:       return .statement
        case .filler:          return .filler
        case .unknown:         return .unknown
        }
    }
}

// MARK: - GeminiModel: Swift ↔ Rust

extension GeminiModel {
    func toRust() -> MeetingFlowCore.GeminiModel {
        switch self {
        case .gemini25Flash:     return .gemini25Flash
        case .gemini25Pro:       return .gemini25Pro
        case .gemini2Flash:      return .gemini2Flash
        case .gemini25FlashLite: return .gemini25FlashLite
        case .gemini3Flash:      return .gemini3Flash
        case .gemini3Pro:        return .gemini3Pro
        }
    }
}

extension MeetingFlowCore.GeminiModel {
    func toSwift() -> GeminiModel {
        switch self {
        case .gemini25Flash:     return .gemini25Flash
        case .gemini25Pro:       return .gemini25Pro
        case .gemini2Flash:      return .gemini2Flash
        case .gemini25FlashLite: return .gemini25FlashLite
        case .gemini3Flash:      return .gemini3Flash
        case .gemini3Pro:        return .gemini3Pro
        }
    }
}

// MARK: - AppError: Swift → Rust
//
// Only `.requestFailed(statusCode:body:)` is behaviorally consumed by the Rust
// `shouldFallbackAfterHttpError` decision (it inspects the status code). The
// remaining cases are mapped to their closest Rust variant so the conversion is
// total; their exact mapping is immaterial to the decision functions, which
// early-out on any non-`RequestFailed` error.

extension AppError {
    func toRust() -> MeetingFlowCore.AppError {
        switch self {
        case .rateLimitExceeded(let retryAfter, let message):
            return .RateLimitExceeded(retryAfterSecs: retryAfter, message: message)
        case .invalidAPIKey:
            return .InvalidApiKey
        case .modelOverloaded:
            return .ModelOverloaded
        case .contextWindowExceeded:
            return .ContextWindowExceeded
        case .safetyFiltered(let reason):
            return .SafetyFiltered(reason: reason)
        case .apiResponseMalformed:
            return .ApiResponseMalformed
        case .networkUnavailable:
            return .NetworkUnavailable
        case .timeout(let after):
            return .Timeout(afterSecs: after)
        case .requestFailed(let statusCode, let body):
            return .RequestFailed(statusCode: Int32(statusCode), body: body)
        case .audioInputUnavailable:
            return .AudioInputUnavailable
        case .audioPermissionDenied:
            return .AudioPermissionDenied
        case .transcriptionFailed(let reason):
            return .TranscriptionFailed(reason: reason)
        case .modelNotFound(let name):
            return .ModelNotFound(name: name)
        case .keychainAccessFailed(let status):
            return .General(message: "keychainAccessFailed(\(status))")
        case .databaseError(let underlying):
            return .DatabaseError(message: underlying.localizedDescription)
        case .cacheCorrupted:
            return .CacheCorrupted
        case .hotkeyRegistrationFailed:
            return .General(message: "hotkeyRegistrationFailed")
        case .overlayCreationFailed:
            return .General(message: "overlayCreationFailed")
        }
    }
}

// MARK: - GeminiTokenUsage: Rust → Swift

extension MeetingFlowCore.GeminiTokenUsage {
    func toSwift() -> GeminiTokenUsage {
        return GeminiTokenUsage(
            promptTokenCount: Int(promptTokenCount),
            candidatesTokenCount: Int(candidatesTokenCount),
            totalTokenCount: Int(totalTokenCount)
        )
    }
}

// MARK: - NetworkQualityTier: Swift ↔ Rust

extension NetworkQualityTier {
    func toRust() -> MeetingFlowCore.NetworkQualityTier {
        switch self {
        case .excellent: return .excellent
        case .good:      return .good
        case .fair:      return .fair
        case .poor:      return .poor
        case .offline:   return .offline
        }
    }
}

extension MeetingFlowCore.NetworkQualityTier {
    func toSwift() -> NetworkQualityTier {
        switch self {
        case .excellent: return .excellent
        case .good:      return .good
        case .fair:      return .fair
        case .poor:      return .poor
        case .offline:   return .offline
        }
    }
}

// MARK: - UserProfile: Swift → Rust

extension UserProfile {
    func toRust() -> MeetingFlowCore.UserProfile {
        return MeetingFlowCore.UserProfile(
            id: id.uuidString,
            profileName: profileName,
            industry: industry,
            role: role,
            experienceLevel: experienceLevel,
            meetingType: meetingType.toRust(),
            tone: tone.toRust(),
            length: length.toRust(),
            useBulletPoints: useBulletPoints,
            simpleLanguage: simpleLanguage,
            extraContext: extraContext,
            resumeText: resumeText,
            companyName: companyName,
            jobDescription: jobDescription,
            jobPostUrl: jobPostURL,
            interviewLanguage: interviewLanguage
        )
    }
}

extension MeetingType {
    func toRust() -> MeetingFlowCore.MeetingType {
        switch self {
        case .interview:     return .interview
        case .meeting:       return .businessMeeting
        case .clientCall:    return .salesCall
        case .presentation:  return .presentation
        case .casual:        return .casual
        case .brainstorming: return .brainstorming
        case .unknown:       return .unknown
        }
    }
}

extension ResponseTone {
    func toRust() -> MeetingFlowCore.ResponseTone {
        switch self {
        case .formal:    return .formal
        case .casual:    return .casual
        case .technical: return .technical
        case .executive: return .executive
        case .balanced:  return .balanced
        }
    }
}

extension ResponseLength {
    func toRust() -> MeetingFlowCore.ResponseLength {
        switch self {
        case .concise:       return .concise
        case .detailed:      return .detailed
        case .comprehensive: return .comprehensive
        }
    }
}

// MARK: - AdaptiveResponseBand → Rust ResponseBand

extension AdaptiveResponseBand {
    func toRust() -> MeetingFlowCore.ResponseBand {
        switch self {
        case .micro:    return .micro
        case .short:    return .short
        case .standard: return .standard
        case .expanded: return .expanded
        }
    }
}

// MARK: - StreamHealth: Rust → Swift
//
// The macOS Swift `StreamHealth` (declared in ResponseQualityValidator.swift)
// mirrors the Rust FFI enum 1:1. Map the Rust result back to the Swift type the
// ResponseManager call sites compare against (`health == .degenerate`).

extension MeetingFlowCore.StreamHealth {
    func toSwift() -> StreamHealth {
        switch self {
        case .healthy:    return .healthy
        case .warning:    return .warning
        case .degenerate: return .degenerate
        }
    }
}

// MARK: - ResponseQualityScore: Rust → Swift
//
// The Rust record carries the same nine penalty fields as the Swift struct;
// the derived `totalPenalty` / `adjustedConfidence` / `requiresReplacement`
// properties are recomputed identically on the Swift side.

extension MeetingFlowCore.ResponseQualityScore {
    func toSwift() -> ResponseQualityScore {
        ResponseQualityScore(
            baseConfidence: baseConfidence,
            lengthAdherencePenalty: lengthAdherencePenalty,
            fillerPenalty: fillerPenalty,
            placeholderPenalty: placeholderPenalty,
            questionEchoPenalty: questionEchoPenalty,
            substancePenalty: substancePenalty,
            languageMismatchPenalty: languageMismatchPenalty,
            coherencePenalty: coherencePenalty,
            truncationPenalty: truncationPenalty
        )
    }
}

// MARK: - TranscriptionEnvelope: Swift ↔ Rust
//
// The core record is the canonical superset (it also carries the Windows-side
// turn metadata: speaker / duration / timestamp / category / intent). The
// macOS adapter populates only the routing fields and leaves the metadata at
// its neutral defaults.

extension TranscriptionEnvelope {
    func toRust() -> MeetingFlowCore.TranscriptionEnvelope {
        MeetingFlowCore.TranscriptionEnvelope(
            text: text,
            confidence: confidence,
            detectedLanguage: detectedLanguage,
            engine: engine.rawValue,
            isFinal: isFinal,
            failureReason: failureReason,
            speaker: .unknown
        )
    }
}

extension MeetingFlowCore.TranscriptionEnvelope {
    func toSwift() -> TranscriptionEnvelope {
        TranscriptionEnvelope(
            text: text,
            confidence: confidence,
            detectedLanguage: detectedLanguage,
            engine: TranscriptionEngine(rawValue: engine) ?? .whisper,
            isFinal: isFinal,
            failureReason: failureReason
        )
    }
}
#endif
