import Foundation

// MARK: - Conversation Turn

/// Where an utterance was captured. A microphone-only turn must never be
/// presented as proof of who spoke: remote call audio can leak into a mic when
/// direct system-audio capture is disabled.
public enum TranscriptSource: String, Codable, Sendable, Hashable {
    case microphone
    case systemAudio
    case microphoneOnly
    case generated
}

/// A single speaker utterance in the interview conversation.
public struct ConversationTurn: Codable, Identifiable, Sendable, Hashable {
    public let id: UUID
    public let speaker: SpeakerLabel
    public let text: String
    public let timestamp: Date
    public let confidence: Float
    public let detectedLanguage: String
    public let questionCategory: QuestionCategory
    public let utteranceIntent: UtteranceIntent
    public let transcriptSource: TranscriptSource
    public var voiceNumber: Int? = nil
    public var speakerIdentityID: String?
    public var speakerNameAppliesToVoice: Bool? = nil
    public var speakerName: String?
    /// Silence before this turn as the live provider measured it. Live only:
    /// not saved, and a lagging lane does not skew it the way local onset
    /// timestamps are skewed.
    public var pauseBefore: TimeInterval? = nil
    /// The speech last joined onto this turn and when it began. A joined turn
    /// keeps its first part's time, so the mic's copy of a later part is
    /// matched against that part. Live only: not saved.
    public var latestFragment: String? = nil
    public var latestFragmentAt: Date? = nil

    public var displaySpeaker: String {
        if let name = speakerName, !name.isEmpty { return name }
        if let identity = speakerIdentityID { return "Voice " + (voiceNumber.map(String.init) ?? identity.split(separator: ":").last.map(String.init) ?? "?") }
        if transcriptSource == .microphoneOnly { return "Microphone" }
        return speaker == .candidate ? "You" : (speaker == .ai ? "AI" : "Speaker")
    }

    public init(
        id: UUID = UUID(),
        speaker: SpeakerLabel,
        text: String,
        timestamp: Date = Date(),
        confidence: Float,
        detectedLanguage: String = "en",
        questionCategory: QuestionCategory = .unknown,
        utteranceIntent: UtteranceIntent = .unknown,
        transcriptSource: TranscriptSource = .microphone,
        speakerIdentityID: String? = nil,
        speakerName: String? = nil
    ) {
        self.id = id
        self.speaker = speaker
        self.text = text
        self.timestamp = timestamp
        self.confidence = confidence
        self.detectedLanguage = detectedLanguage
        self.questionCategory = questionCategory
        self.utteranceIntent = utteranceIntent
        self.transcriptSource = transcriptSource
        self.speakerIdentityID = speakerIdentityID
        self.speakerName = speakerName
    }

    /// The same turn with the words the user corrected (a misheard term).
    /// Everything else — speaker, time, voice — stays as captured.
    public func replacingText(_ newText: String) -> ConversationTurn {
        var copy = ConversationTurn(id: id, speaker: speaker, text: newText, timestamp: timestamp,
            confidence: confidence, detectedLanguage: detectedLanguage, questionCategory: questionCategory,
            utteranceIntent: utteranceIntent, transcriptSource: transcriptSource,
            speakerIdentityID: speakerIdentityID, speakerName: speakerName)
        copy.voiceNumber = voiceNumber
        copy.speakerNameAppliesToVoice = speakerNameAppliesToVoice
        return copy
    }

    private enum CodingKeys: String, CodingKey {
        case id, speaker, text, timestamp, confidence, detectedLanguage
        case questionCategory, utteranceIntent, transcriptSource, speakerIdentityID, speakerName, speakerNameAppliesToVoice, voiceNumber
    }

    /// Preserve previously saved sessions, which predate source provenance.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        speaker = try values.decode(SpeakerLabel.self, forKey: .speaker)
        text = try values.decode(String.self, forKey: .text)
        timestamp = try values.decode(Date.self, forKey: .timestamp)
        confidence = try values.decode(Float.self, forKey: .confidence)
        detectedLanguage = try values.decode(String.self, forKey: .detectedLanguage)
        questionCategory = try values.decode(QuestionCategory.self, forKey: .questionCategory)
        utteranceIntent = try values.decode(UtteranceIntent.self, forKey: .utteranceIntent)
        transcriptSource = try values.decodeIfPresent(TranscriptSource.self, forKey: .transcriptSource) ?? .microphone
        voiceNumber = try values.decodeIfPresent(Int.self, forKey: .voiceNumber)
        speakerIdentityID = try values.decodeIfPresent(String.self, forKey: .speakerIdentityID)
        speakerName = try values.decodeIfPresent(String.self, forKey: .speakerName)
        speakerNameAppliesToVoice = try values.decodeIfPresent(Bool.self, forKey: .speakerNameAppliesToVoice)
    }

    /// Formatted representation for inclusion in a model prompt.
    public var promptRepresentation: String {
        let role: String
        switch speaker {
        case .interviewer: role = "Interviewer"
        case .candidate:
            role = transcriptSource == .microphoneOnly ? "Unattributed microphone audio" : "You"
        case .ai:          role = "AI Assistant"
        case .unknown:     role = "Unknown"
        }
        return "\(role): \(text)"
    }

    /// Rough token estimate (1 token ≈ 4 characters).
    public var estimatedTokens: Int {
        max(1, text.count / 4)
    }

    /// Whether the turn is worth processing (non-empty).
    public var isUsable: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - AI Response

/// An AI-generated interview response returned by the model.
public struct AIResponse: Identifiable, Sendable {
    public let id: UUID
    public let text: String
    public let questionText: String?
    public let model: AIModel
    public let confidence: Float
    public let questionCategory: QuestionCategory
    public let isTemplate: Bool
    public let isStreaming: Bool
    public let inputTokens: Int
    public let outputTokens: Int
    public let latencyMs: Int
    public let timestamp: Date
    public let alternativeTexts: [String]
    public let reasoningHints: [String]

    public init(
        id: UUID = UUID(),
        text: String,
        questionText: String? = nil,
        model: AIModel,
        confidence: Float = 0.8,
        questionCategory: QuestionCategory = .unknown,
        isTemplate: Bool = false,
        isStreaming: Bool = false,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        latencyMs: Int = 0,
        timestamp: Date = Date(),
        alternativeTexts: [String] = [],
        reasoningHints: [String] = []
    ) {
        self.id = id
        self.text = text
        self.questionText = questionText
        self.model = model
        self.confidence = confidence
        self.questionCategory = questionCategory
        self.isTemplate = isTemplate
        self.isStreaming = isStreaming
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.latencyMs = latencyMs
        self.timestamp = timestamp
        self.alternativeTexts = alternativeTexts
        self.reasoningHints = reasoningHints
    }

    /// Estimated API cost for this response in USD.
    public var estimatedCost: Double {
        let inputCost = Double(inputTokens) / 1_000_000 * model.inputCostPerMillionTokens
        let outputCost = Double(outputTokens) / 1_000_000 * model.outputCostPerMillionTokens
        return inputCost + outputCost
    }

    /// High-confidence threshold.
    public var isHighConfidence: Bool { confidence >= 0.75 }
}

// MARK: - Transcription Result

/// Result from the speech-to-text engine.
public struct TranscriptionResult: Sendable {
    public let text: String
    public let confidence: Float
    public let detectedLanguage: String
    public let isFinal: Bool
    public let latencyMs: Int
    public let words: [WordTimestamp]
    /// The recognizer decoded this audio and judged none of it speech. Distinct
    /// from an empty result for an error or a skipped pass: a live hypothesis
    /// the same recognizer showed for this audio must not stand in for it.
    public let rejectedAsNonSpeech: Bool

    public init(
        text: String,
        confidence: Float,
        detectedLanguage: String = "en",
        isFinal: Bool = true,
        latencyMs: Int = 0,
        words: [WordTimestamp] = [],
        rejectedAsNonSpeech: Bool = false
    ) {
        self.text = text
        self.confidence = confidence
        self.detectedLanguage = detectedLanguage
        self.isFinal = isFinal
        self.latencyMs = latencyMs
        self.words = words
        self.rejectedAsNonSpeech = rejectedAsNonSpeech
    }

    /// Normalized text with trimmed whitespace.
    public var normalized: String {
        var cleanText = text
        let hallucinations = [
            "[BLANK_AUDIO]", "[Silence]", "(silence)", "[No audio]", "[no audio]"
        ]
        for term in hallucinations {
            cleanText = cleanText.replacingOccurrences(of: term, with: "", options: .caseInsensitive)
        }
        return cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether the transcription is worth processing (non-empty).
    public var isUsable: Bool {
        !normalized.isEmpty
    }
}

// MARK: - Word Timestamp

/// Word-level timing from STT (used for advanced features).
public struct WordTimestamp: Sendable {
    public let word: String
    public let startMs: Int
    public let endMs: Int
    public let confidence: Float
}

// MARK: - Audio Chunk

/// A chunk of raw audio samples ready for STT processing.
public struct AudioChunk: Sendable {
    public let samples: [Float]     // PCM float32, 16kHz mono
    public let sampleRate: Int
    public let timestamp: Date
    public let captureEndTimestamp: Date?
    public let echoProcessed: Bool
    public let echoReferenceProvided: Bool

    public init(samples: [Float], sampleRate: Int = 16_000, timestamp: Date = Date(), captureEndTimestamp: Date? = nil, echoProcessed: Bool = false, echoReferenceProvided: Bool = false) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.timestamp = timestamp
        self.captureEndTimestamp = captureEndTimestamp
        self.echoProcessed = echoProcessed
        self.echoReferenceProvided = echoReferenceProvided
    }

    /// Duration of this chunk in seconds.
    public var durationSeconds: Double {
        Double(samples.count) / Double(sampleRate)
    }
}

// MARK: - Cache Entry

/// A cached AI response stored in the LRU response cache.
public struct CacheEntry: Codable, Sendable {
    public let key: String
    public let answer: String
    public let model: AIModel.RawValue
    public let confidence: Float
    public let questionCategory: QuestionCategory.RawValue
    public let hitCount: Int
    public let createdAt: Date
    public let lastAccessedAt: Date
    public let tokenCount: Int

    public var isExpired: Bool {
        Date().timeIntervalSince(createdAt) > AppConfig.cacheExpirySeconds
    }
}
