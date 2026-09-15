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
    ///
    /// `timestampMs` carries the turn's own `timestamp`. It used to be stamped
    /// with `Date()` at conversion time, which is not a rounding error — it
    /// silently disabled a guard in the shared core.
    ///
    /// `is_cross_speaker_duplicate` only treats two turns as the same utterance
    /// bleeding across microphone and speaker if they fall within
    /// `CROSS_SPEAKER_DEDUP_WINDOW_MS` (8s) of each other. Callers convert whole
    /// histories in one go — `recentTurns.map { $0.toRust() }` — so every turn
    /// in the batch received the same "now", every pair computed `gap_ms ≈ 0`,
    /// and the window admitted every pair in the meeting. Two turns twenty
    /// minutes apart that happened to share vocabulary were then eligible to be
    /// deduplicated against each other, deleting a real utterance.
    func toRust() -> MeetingFlowCore.ConversationTurn {
        return MeetingFlowCore.ConversationTurn(
            id: id.uuidString,
            speaker: speaker.toRust(),
            text: text,
            timestampMs: Int64(timestamp.timeIntervalSince1970 * 1000),
            confidence: confidence,
            detectedLanguage: detectedLanguage,
            questionCategory: questionCategory.toRust(),
            utteranceIntent: utteranceIntent.toRust()
        )
    }
}

extension MeetingFlowCore.ConversationTurn {
    /// Convert Rust UniFFI ConversationTurn back to the macOS Swift type.
    ///
    /// `timestamp` is reconstructed from `timestampMs` rather than left to
    /// default to `Date()`, so a turn survives a round trip through the core
    /// with its original time intact.
    ///
    /// `transcriptSource` cannot survive: the shared record has no such field,
    /// so it necessarily falls back to the initializer default. Anything that
    /// depends on provenance — `ResponseManager` skips turns whose source is
    /// `.microphoneOnly` — must read it from the Swift-side turn and never from
    /// one that has been through this conversion.
    func toSwift() -> ConversationTurn {
        return ConversationTurn(
            id: UUID(uuidString: id) ?? UUID(),
            speaker: speaker.toSwift(),
            text: text,
            timestamp: Date(timeIntervalSince1970: Double(timestampMs) / 1000.0),
            confidence: confidence,
            detectedLanguage: detectedLanguage,
            questionCategory: questionCategory.toSwift(),
            utteranceIntent: utteranceIntent.toSwift()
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
        // OpenRouter transport stays native. If this value reaches a legacy
        // Gemini-only shared decision, use the configured compatibility tier.
        case .deepSeekV4Flash:    return .gemini25Flash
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
        case .emailVerificationRequired(let message):
            // Deliberately NOT `.RequestFailed`: the Rust fallback decision
            // inspects status codes to decide whether retrying another model
            // could help, and neither of these is fixed by a different model.
            return .General(message: message ?? "emailVerificationRequired")
        case .planUpgradeRequired(let message):
            return .General(message: message ?? "planUpgradeRequired")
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

extension MeetingFlowCore.ResponseBand {
    func toAdaptiveBand() -> AdaptiveResponseBand {
        switch self {
        case .micro:    return .micro
        case .short:    return .short
        case .standard: return .standard
        case .expanded: return .expanded
        }
    }
}

extension AdaptiveResponsePolicy {
    /// Rebuild the core policy record from the Swift struct. The derived
    /// fields (topP, cacheVariantKey, …) are computed properties on both
    /// sides, so the round-trip is lossless.
    func toRust() -> MeetingFlowCore.AdaptiveResponsePolicy {
        MeetingFlowCore.AdaptiveResponsePolicy(
            utteranceIntent: utteranceIntent.toRust(),
            band: band.toRust(),
            minSentences: UInt32(minSentences),
            maxSentences: UInt32(maxSentences),
            minWords: UInt32(minWords),
            maxWords: UInt32(maxWords),
            maxOutputTokens: UInt32(maxOutputTokens),
            prefersBullets: prefersBullets,
            allowsMultipleParagraphs: allowsMultipleParagraphs,
            shouldLeadWithDirectAnswer: shouldLeadWithDirectAnswer,
            speakabilityHint: speakabilityHint,
            isBrief: isBrief,
            topP: topP,
            topK: UInt32(topK),
            alternativeMaxOutputTokens: UInt32(alternativeMaxOutputTokens),
            cacheVariantKey: cacheVariantKey
        )
    }
}

// MARK: - FollowUpContextSnapshot: Swift ↔ Rust

extension FollowUpContextSnapshot.Direction {
    func toRust() -> MeetingFlowCore.ConversationDirection {
        switch self {
        case .interviewerLed: return .interviewerLed
        case .candidateLed:   return .candidateLed
        case .mixed:          return .mixed
        case .unknown:        return .unknown
        }
    }
}

extension MeetingFlowCore.ConversationDirection {
    func toSwift() -> FollowUpContextSnapshot.Direction {
        switch self {
        case .interviewerLed: return .interviewerLed
        case .candidateLed:   return .candidateLed
        case .mixed:          return .mixed
        case .unknown:        return .unknown
        }
    }
}

extension FollowUpContextSnapshot.Intent {
    func toRust() -> MeetingFlowCore.FollowUpIntent {
        switch self {
        case .timeline:  return .timeline
        case .status:    return .status
        case .response:  return .response
        case .planning:  return .planning
        case .priority:  return .priority
        case .team:      return .team
        case .technical: return .technical
        case .growth:    return .growth
        case .general:   return .general
        }
    }
}

extension MeetingFlowCore.FollowUpIntent {
    func toSwift() -> FollowUpContextSnapshot.Intent {
        switch self {
        case .timeline:  return .timeline
        case .status:    return .status
        case .response:  return .response
        case .planning:  return .planning
        case .priority:  return .priority
        case .team:      return .team
        case .technical: return .technical
        case .growth:    return .growth
        case .general:   return .general
        }
    }
}

extension FollowUpContextSnapshot {
    func toRust() -> MeetingFlowCore.FollowUpContextSnapshot {
        MeetingFlowCore.FollowUpContextSnapshot(
            recentTurns: recentTurns.map { $0.toRust() },
            focusTurn: focusTurn?.toRust(),
            previousTurn: previousTurn?.toRust(),
            direction: direction.toRust(),
            anchorTerms: anchorTerms,
            intents: intents.map { $0.toRust() },
            fingerprint: fingerprint
        )
    }
}

extension MeetingFlowCore.FollowUpContextSnapshot {
    func toSwift() -> FollowUpContextSnapshot {
        FollowUpContextSnapshot(
            recentTurns: recentTurns.map { $0.toSwift() },
            focusTurn: focusTurn?.toSwift(),
            previousTurn: previousTurn?.toSwift(),
            direction: direction.toSwift(),
            anchorTerms: anchorTerms,
            intents: Set(intents.map { $0.toSwift() }),
            fingerprint: fingerprint
        )
    }
}

// MARK: - SilenceSuggestion: Rust → Swift

extension MeetingFlowCore.SilenceSuggestionKind {
    func toSwift() -> SilenceSuggestion.Kind {
        switch self {
        case .question:      return .question
        case .reply:         return .reply
        case .clarification: return .clarification
        }
    }
}

extension MeetingFlowCore.SilenceSuggestion {
    func toSwift() -> SilenceSuggestion {
        SilenceSuggestion(text: text, kind: kind.toSwift())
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
