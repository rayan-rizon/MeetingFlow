import Foundation

// MARK: - AppConfig

/// Centralized application configuration.
/// Non-sensitive values only — secrets live in Keychain.
public enum AppConfig {
    // MARK: Audio
    /// Microphone sample rate for STT pipeline.
    public static let audioSampleRate: Double = 16_000
    /// Audio chunk duration sent to VAD/STT (seconds).
    public static let audioChunkDuration: Double = 0.3
    /// Minimum silence duration to consider speech ended (seconds).
    public static let silenceDuration: Double = 2.5
    /// VAD energy threshold (0.0–1.0). Measured as signal standard deviation.
    /// 0.010 catches quiet-to-normal Mac mic speech (typical RMS 0.008–0.03).
    /// Quiet mics / low input gain produce speech at RMS ~0.008–0.012 — the previous
    /// 0.015 missed these entirely ("doesn't transcribe at all"). The adaptive noise
    /// floor (noiseFloor × 3.5) still guards against fan/AC noise in loud rooms.
    public static let vadThreshold: Float = 0.010
    /// VAD silence hangover in milliseconds — how long silence must persist before ending a speech segment.
    /// 800ms strictly optimizes for live meeting responsiveness.
    public static let vadSilenceHangoverMs: Int = 800
    /// Ceiling on the adaptive silence hangover (milliseconds).
    ///
    /// Mirrors `AppConfig::MAX_VAD_SILENCE_HANGOVER_MS` in the Rust core, which
    /// owns the VAD state machine and enforces this. The adaptive rule stretches
    /// the hangover to 2x for utterances over six seconds; on the system-audio
    /// pipeline (1400ms base) that meant 3.0s of dead air after the speaker
    /// stopped before the audio was even sent for finalization. Nothing else in
    /// the pipeline can win that time back, so it is capped.
    public static let maxVadSilenceHangoverMs: Int = 1_800
    /// VAD speech onset in milliseconds — consecutive energetic chunks before starting a segment.
    /// 100ms = ~1 chunk at 0.3s chunk rate. Detects speech quickly without spurious triggers.
    public static let vadSpeechOnsetMs: Int = 100
    /// Audio kept from before the detector opened, prepended to each segment.
    ///
    /// Standard VAD segmenters pad speech by 0.2–0.5s each side; one 0.3s chunk
    /// was ours. A short reply in a noisy room ("Monday." over 0.04 noise)
    /// then reached Whisper as a tight 1.5s clip and decoded to nothing in
    /// three replays out of three, and a soft first syllable that did not open
    /// the detector was clipped. 0.6s is two chunks.
    public static let speechPreRollSeconds: Double = 0.6
    /// How long to wait after last speech before committing the accumulated turn (seconds).
    /// Used for local engines (Whisper, Apple Speech). Cloud engines use cloudTurnCommitDelay.
    public static let turnCommitDelay: TimeInterval = 2.0
    /// Extended commit delay for cloud STT engines to cover API round-trip latency.
    /// Tuned for live meetings: enough for cloud STT finalization without adding long handoff lag.
    public static let cloudTurnCommitDelay: TimeInterval = 5.0
    /// Shorter commit window applied after a confirmed final transcription returns.
    /// Replaces the full turnCommitDelay once text is confirmed — allows quick commit
    /// while still catching sentence continuations (e.g. "I have... five years of experience").
    /// 1.2s: natural inter-phrase pauses in meeting speech run 0.8–1.5s. The previous
    /// 0.45s committed mid-sentence, producing fragmented turns ("Do you think you…").
    public static let postTranscriptionCommitDelay: TimeInterval = 1.2
    /// Continuation window for an interviewer question that already arrived
    /// punctuated and classified as a question.
    ///
    /// The 1.2s above is sized for ambiguity — a speaker mid-thought. A finished
    /// question has none, and in a live meeting that window is charged straight
    /// to how long the user waits for an answer. Kept non-zero so a trailing
    /// clause ("…what would you do? Walk me through it.") still lands in the
    /// same turn.
    public static let completedQuestionCommitDelay: TimeInterval = 0.35
    /// Bounded extra hold used only when a microphone final races an unresolved
    /// system-audio final. This prevents speaker bleed from being committed as
    /// "You" before the authoritative loopback transcript arrives.
    public static let speakerAttributionResolutionWindow: TimeInterval = 1.5
    /// Longer cap used only while the system-audio recognizer still owns an
    /// unresolved final. This prevents a slower remote-speaker final from losing
    /// the race to microphone bleed, without delaying a clearly dominant local mic.
    public static let speakerAttributionPendingFinalWindow: TimeInterval = 4.0
    /// Cap on waiting for the speaker's final when the candidate's words
    /// overlapped an open speaker turn. Measured 2026-10-28: a speaker lane
    /// resuming from idle suspension delivered its final 4.0s after the mic's
    /// commit was due, one poll past the 4.0s pending-final cap, so echo was
    /// committed as the candidate's own words.
    public static let speakerAttributionOverlapWindow: TimeInterval = 6.0
    /// Silence (beyond the VAD hangover) that separates two bursts of speaker
    /// speech, so a new question is not mistaken for speech that overlapped the
    /// candidate's last reply.
    public static let speakerBurstGapSeconds: TimeInterval = 0.6
    /// Short poll interval while the two source pipelines are being reconciled.
    public static let speakerAttributionPollInterval: TimeInterval = 0.15
    /// Maximum audio window for streaming partial transcriptions (seconds).
    /// Each partial re-transcribes this whole window, so the value sets the
    /// worst-case cost of one live update. 15s made late-sentence updates take
    /// several times longer than early ones — the transcript visibly stalled the
    /// longer someone spoke. 8s keeps every pass fast; the draft stabilizer
    /// joins advancing windows through verified word overlap.
    public static let maxPartialAudioSeconds: Double = 8.0
    /// Minimum accumulated audio before firing the first streaming partial (seconds).
    /// Set equal to streamingInterval so the first partial fires on the very first
    /// eligible chunk — ensures words appear during speech, not after.
    /// noSpeechThreshold=0.3 handles silence/noise rejection for short segments.
    public static let minPartialAudioSeconds: Double = 0.3

    // MARK: STT
    /// Default Whisper model to use.
    public static let defaultWhisperModel: WhisperModelSize = .baseEn
    /// Maximum audio window fed to Whisper (seconds).
    public static let maxWhisperContextSeconds: Double = 30.0
    /// A batch speech segment this long is cut at the next pause and its head
    /// transcribed while the person keeps talking. Under the live caption
    /// window, so the caption rarely has to splice windows of one segment (the
    /// splice garbled the opening words: "We rye led the migration…").
    public static let longSegmentCutMinSeconds: Double = 5.0
    /// With no pause by this length, the segment is cut at its quietest chunk.
    /// Well under `maxWhisperContextSeconds`, where audio used to be dropped.
    public static let longSegmentCutHardSeconds: Double = 20.0
    /// A chunk this far below the segment's median loudness is a pause.
    public static let longSegmentPauseLevelRatio: Float = 0.35
    /// Seconds of audio the recognizer must have heard without producing a new
    /// word before a segment the voice detector still calls speech is ended.
    /// Longer than a pause a speaker can hold mid-answer, shorter than waiting
    /// for the detector, which steady room noise can hold open indefinitely.
    public static let noNewWordsSpeechEndSeconds: Double = 1.5
    /// Commit wait after such an ending. The silence has already been observed
    /// for `noNewWordsSpeechEndSeconds`, so the usual continuation guard is only
    /// partly needed again.
    public static let noiseEndCommitDelay: TimeInterval = 0.5
    /// While a segment is held open by noise, only this much audio is kept, so a
    /// noisy mic does not pile up seconds of audio to re-transcribe every 0.3s.
    public static let noiseHeldBufferSeconds: Double = 2.0
    /// Pace and tone feedback stays on only this long after the candidate's
    /// live line last gained a word.
    public static let deliveryFeedbackWordsWindowSeconds: TimeInterval = 1.5
    /// Interval for triggering partial transcriptions (seconds).
    /// 0.3s = fires on every audio chunk after speech detected — maximally responsive.
    /// "Latest wins" cancellation in STTService prevents Whisper queue buildup.
    public static let streamingInterval: Double = 0.3

    // MARK: Online Nova live captions
    /// Fallback cadence only. Nova live captions are normally drafted on-device
    /// (see `STTService.executionEngine`), which costs nothing and updates several
    /// times a second; these limits apply when no on-device recognizer is
    /// available for the meeting's language.
    ///
    /// Nova is called through an authenticated HTTP endpoint rather than a
    /// provider token stream, so each caption is a billed request. These limits
    /// show an early cloud caption and one refresh without turning continuous
    /// speech into unlimited one-credit requests.
    public static let onlineNovaPartialMinimumAudioSeconds: Double = 1.0
    public static let onlineNovaPartialIntervalSeconds: Double = 2.4
    public static let onlineNovaPartialWindowSeconds: Double = 4.0
    /// `TranscriptDraftStabilizer` reveals words only after three consecutive
    /// hypotheses agree. At two requests per segment that threshold was
    /// unreachable, so this fallback path produced **no** live text at all — the
    /// whole utterance appeared at once when its final landed. Four is the
    /// smallest budget that can actually put words on screen.
    public static let onlineNovaMaximumPartialRequestsPerSegment: Int = 4

    // MARK: AI answer models
    /// Primary model for every text job — live answers, alternatives, follow-ups,
    /// résumé parsing, reports. Must match the Rust core (`PRIMARY_GEMINI_MODEL`)
    /// and AppConfig.cs.
    public static let primaryGeminiModel: GeminiModel = .gpt6Luna
    /// Reads every screenshot unless the user picked Claude Sonnet. Measured
    /// 2026-10-29 on a 16-inch MacBook editor at 10pt: Haiku 53/54 code lines
    /// exact, GPT-6 Luna 47/54 (and Luna invented code at 1280px). Same list
    /// price. Must match the proxy's `VISION_MODEL` and AppConfig.cs.
    public static let screenReaderModel: GeminiModel = .claudeHaiku55
    /// Automatic fallback when the primary fails or stalls: another provider, so
    /// one provider's outage costs a retry rather than the answer.
    public static let fallbackGeminiModel: GeminiModel = .deepSeekV4Flash
    /// Every plan's answer-model allowlist (mirrors `subscription_plans.allowed_models`
    /// after migration 20261027180000). The fallback must be on it too, or the
    /// proxy would refuse the retry that the fallback exists for.
    public static let planAnswerModels: [String] = [
        GeminiModel.gpt6Luna.rawValue,
        GeminiModel.claudeHaiku55.rawValue,
        GeminiModel.deepSeekV41Flash.rawValue,
        GeminiModel.glm53Flash.rawValue,
        GeminiModel.deepSeekV4Flash.rawValue,
    ]
    /// The Premium (`unlimited`) plan's allowlist: every plan's models plus
    /// Claude Sonnet 5.5.
    public static let premiumPlanAnswerModels: [String] =
        planAnswerModels + [GeminiModel.claudeSonnet55.rawValue]
    /// Model for the optional "alternative answers" batch.
    public static let alternativesModel: GeminiModel = .gpt6Luna
    /// Whether to automatically retry with fallback model on 503/429 errors.
    public static let enableModelFallback: Bool = true
    /// Max output tokens per response.
    /// 2048 accommodates non-English languages (Bengali, Hindi, Arabic) which use
    /// 2-3x more tokens per word. The per-ResponseLength adaptive limit in AppModels
    /// controls the actual cap. This is the global safety fallback.
    public static let maxOutputTokens: Int = 2048
    /// Default generation temperature.
    public static let generationTemperature: Double = 0.4
    /// Maximum conversation history tokens sent to Gemini.
    /// Set to 10,000 (down from 12,000) to account for actual system prompt overhead
    /// of ~2,000–4,000 tokens that the old history budget calculation did not reserve.
    public static let maxContextTokens: Int = 10_000
    /// Number of conversation turns to keep before summarizing.
    public static let maxHistoryTurns: Int = 20
    /// Request timeout in seconds.
    public static let apiTimeoutSeconds: Double = 12.0
    /// Maximum seconds to wait for the first SSE data line after connection is established.
    /// Catches hung streams where the server accepts but never sends data.
    /// Gemini Flash TTFT is typically 300-800ms; 6s provides 8-20x margin.
    public static let sseFirstTokenTimeoutSeconds: Double = 6.0
    /// Abort stream and deliver partial content after this many seconds.
    /// In real-time coaching, a partial good answer in 4s beats a perfect answer in 12s.
    public static let streamAbortTimeoutSeconds: Double = 14.0
    /// If no new token arrives for this duration mid-stream, treat as complete.
    /// Catches stalled streams where the server stops sending without a [DONE] marker.
    public static let streamIdleTimeoutSeconds: Double = 2.8
    /// Minimum characters that must stream before idle/abort timeout logic fires.
    /// Prevents a timeout from triggering before any real content has arrived.
    public static let streamMinCharactersBeforeTimeout: Int = 80
    /// Debounce window before refreshing subscription usage after a response.
    public static let usageRefreshDebounceSeconds: Double = 1.5
    /// Whether alternatives should be generated automatically after the primary answer.
    public static let autoGenerateAlternativesByDefault = false
    /// How many recent turns are kept verbatim once older turns are summarized.
    public static let summarizedHistoryRetentionTurns = 12
    /// Maximum number of lines retained in the deterministic history summary.
    public static let historySummaryMaxItems = 6
    /// Recall-worthy items (figures, dates, names, terms) carried in the
    /// rolled-up summary. These are what a meeting question actually asks about
    /// once the turn containing them has scrolled out of verbatim history, so
    /// they are kept even though the surrounding sentences are not. Bounded: the
    /// facts line costs a few hundred characters however long the meeting runs.
    public static let historySummaryMaxFacts = 24
    /// Fact-bearing sentences kept verbatim in the summary (≤180 chars each), so a
    /// figure keeps what it referred to after its turn scrolls out. Matches Rust.
    public static let historySummaryMaxStatements = 8
    /// Character budgets for prompt profile sections (must match the Rust core).
    /// Sized for a real two-page CV: at 1,600 the education and certification
    /// sections were cut off, and the model then told interviewers the user held
    /// no certifications they actually had (qa-eval `pc-01`/`pc-02`). A full
    /// 6,000-character CV adds ~1,100 input tokens — a fraction of a cent per
    /// meeting at the answer model's rates.
    public static let promptCompanyNameMaxCharacters = 80
    public static let promptJobDescriptionMaxCharacters = 2_500
    public static let promptResumeMaxCharacters = 6_000
    public static let promptExtraContextMaxCharacters = 2_000

    // MARK: - Credit Costs
    //
    // Local estimates of what the server meters, used for the usage gauge and
    // meeting-time figures. The server is always authoritative. AI answers,
    // vision and reports have no local rate: the proxy settles each one on
    // what OpenRouter billed, and the app refreshes usage afterwards.

    /// Buffered credits per 60s of OpenRouter MAI-Transcribe 2 audio: the
    /// $0.10-per-audio-*hour* list price carried through the OpenRouter fee
    /// (1.055) and the cost buffer (1.20), at $0.001 per credit. The server
    /// remains authoritative; this is only the optimistic usage shown before
    /// refresh, so it must track `calculateReservationCredits` in ai-proxy.
    public static let creditCostSTTPerMinute: Double = 2.11
    /// Buffered credits per 60 seconds of one Nova-3 lane pinned to a single
    /// language ($0.0048/min). Must match `start_deepgram_stream_usage_lease`.
    public static let creditCostNovaStreamingPerLaneMinute: Double = 5.76
    /// Nova-3 in `multi` (code-switching) mode, which Deepgram bills at its
    /// Multilingual rate ($0.0058/min).
    public static let creditCostNovaMultilingualStreamingPerLaneMinute: Double = 6.96
    /// Languages the relay pins Nova-3 to instead of `multi`. Must match
    /// `NOVA_PINNED_LANGUAGES` in flux-relay/nova-language.ts.
    public static let novaMonolingualLanguages: Set<String> = [
        "zh", "ar", "ko", "tr", "pl", "sv", "da", "no", "fi", "bn",
    ]
    /// Buffered credits per 60 seconds of ONE live Flux lane, English model.
    /// The multilingual model is 1.2× this.
    public static let creditCostFluxPerLaneMinute: Double = 7.8
    public static let creditCostFluxMultilingualPerLaneMinute: Double = 9.36
    /// Buffered credits per 60 seconds of ONE live Soniox stt-rt-v5 lane:
    /// $0.12 per audio *hour* (one rate for every language) through the 1.20
    /// cost buffer at $0.001 per credit. Must match
    /// `start_deepgram_stream_usage_lease`.
    public static let creditCostSonioxPerLaneMinute: Double = 0.12 / 60 * 1.20 / 0.001
    /// Product estimate for one assisted meeting minute on the default setup:
    /// Smart Saver, so one Soniox lane (2.4/min, suspended when idle) with the
    /// microphone on-device, plus ~1.7 credits of answers, vision and reports,
    /// rounded up for retries. Must match `plan_minutes_estimate()` in SQL and
    /// `EstimatedMixedCreditsPerMinute` on Windows.
    ///
    /// Cloud Quality on two Flux lanes costs ~17 a minute; the Terms state that
    /// estimates assume the default.
    public static let estimatedMixedCreditsPerMinute: Double = 4.5

    // MARK: - Idle Lane Suspension
    //
    // Deepgram bills *connected stream-minutes*, not spoken minutes, and live
    // STT is roughly 88% of what an assisted minute costs. In a two-party
    // conversation each lane is silent for most of the call, and every second
    // of that silence was billed at the full lane rate.
    //
    // A lane whose local VAD has heard nothing for `fluxIdleSuspendSeconds`
    // closes its socket, which ends its lease and stops the meter. The next
    // speech onset reopens it and replays a short pre-roll so the first syllable
    // is not clipped.
    //
    // The threshold is deliberately far longer than any conversational pause —
    // Flux finalizes a turn after 1.8s of silence, so 15s cannot interrupt one.

    /// Local-VAD silence after which a Flux lane closes its socket.
    public static let fluxIdleSuspendSeconds: TimeInterval = 15.0
    /// Audio retained while suspended and replayed on resume, in seconds.
    /// Covers reconnect latency so speech onset is never clipped.
    public static let fluxResumePreRollSeconds: TimeInterval = 1.5
    /// Audio a live lane keeps since its last committed turn, handed to the
    /// batch transcriber if the socket dies (StreamingGapRecorder). Long
    /// enough for a long question; a longer open turn keeps its newest audio.
    public static let streamingGapRecoverySeconds: TimeInterval = 45
    /// Speech sent with no frame at all back from the relay for this long means
    /// the socket is open but dead. Every provider answers within a second or
    /// two while hearing speech (Soniox lanes get a relay keepalive every 5s),
    /// so this catches a half-open socket far sooner than the 30s watchdog.
    public static let streamingReplyStallSpeechSeconds: TimeInterval = 10
    /// Retries when a resume races its own lease finalization (relay 409).
    /// With the linear backoff below the attempts span ~10s, the relay's
    /// one-stream guard window.
    public static let fluxResumeMaxAttempts: Int = 5
    /// A live lane's socket is reopened after this long, in a gap in speech.
    public static let fluxLaneRecycleSeconds: TimeInterval = 90
    /// Past this, the lane is reopened even mid-speech: the relay ends every
    /// socket at 110 seconds, and a relay-side close is a hard failure that
    /// drops the meeting to batch transcription.
    public static let fluxLaneRecycleDeadlineSeconds: TimeInterval = 104
    public static let fluxResumeRetryDelaySeconds: TimeInterval = 1.0

    // MARK: - Cooldowns [indexed by plan sort_order: free=0, starter=1, pro=2, premium=3]
    //
    // These are UX pacing only — they debounce a double-tap into one request.
    // They are NOT an abuse control: a modified client ignores every one of
    // them. Real enforcement is the server-side token bucket in
    // `consume_request_budget`. Kept short so they never gate a live meeting.

    /// Minimum seconds between regeneration requests per plan.
    public static let regenerationCooldowns: [Double] = [2.0, 1.5, 1.0, 0.75]
    /// Minimum seconds between screen captures per plan (0 = blocked on free).
    public static let screenCaptureCooldowns: [Double] = [0, 2.0, 1.0, 0.75]
    /// Minimum seconds between intent bubble taps per plan [free, starter, pro, premium].
    public static let intentBubbleCooldowns: [Double] = [1.5, 1.0, 0.75, 0.5]

    /// Local mirror of the server's burst bucket, used only to stop background
    /// work optimistically. The server bucket is authoritative and larger.
    /// [free, starter, pro, premium]
    public static let burstLimitsPerMinute: [Int] = [10, 20, 40, 60]

    /// Local mirror of the server's hourly ceiling. See the note above:
    /// informational for the UI, never a security boundary.
    /// [free, starter, pro, premium]
    public static let hourlyCaps: [Int] = [120, 300, 700, 1200]

    // MARK: - Backoff (for API errors only, not user-facing rate limits)
    /// Initial backoff delay in seconds after an API error.
    public static let initialBackoffSeconds: Double = 1.0
    /// Maximum backoff ceiling in seconds.
    public static let maxBackoffSeconds: Double = 30.0

    // MARK: Cache
    /// Cache maximum size in bytes (256 MB).
    public static let cacheMaxBytes: Int = 256 * 1024 * 1024
    /// Cache entry time-to-live in seconds (7 days).
    public static let cacheExpirySeconds: TimeInterval = 7 * 24 * 3600
    /// Maximum in-memory cache item count.
    public static let cacheMaxItems: Int = 500

    // MARK: UI
    /// Default global hotkey: Option + Space.
    public static let defaultHotkeyModifiers: UInt32 = 0x0800 // NSEventModifierFlags.option
    public static let defaultHotkeyKeyCode: UInt32 = 49       // kVK_Space
    /// Overlay auto-dismiss delay in seconds.
    public static let overlayAutoDismissSeconds: Double = 12.0
    /// Overlay window opacity (0.0–1.0).
    public static let overlayAlpha: CGFloat = 0.94

    // MARK: Response Timing
    /// Minimum response delivery delay (human-like reading time).
    public static let responseDelayMin: Double = 0.2
    /// Maximum response delivery delay.
    public static let responseDelayMax: Double = 0.7

    // MARK: Performance
    /// Target memory budget in bytes (512 MB active working set).
    public static let targetMemoryBudgetBytes: Int = 512 * 1024 * 1024
    /// Reduced memory budget under pressure (128 MB).
    public static let reducedMemoryBudgetBytes: Int = 128 * 1024 * 1024
    /// Maximum concurrent background prefetch requests.
    public static let prefetchMaxConcurrent: Int = 3
    /// Model for follow-up question generation and answer prefetch.
    public static let followUpGenerationModel: GeminiModel = .gpt6Luna
    /// Number of recent turns included when generating contextual follow-up questions.
    public static let followUpContextTurns: Int = 6
    /// Maximum tokens for combined follow-up generation output.
    public static let followUpGenerationMaxOutputTokens: Int = 480
    /// TTL for cached follow-up suggestions keyed by conversation fingerprint.
    public static let followUpSuggestionCacheTTLSeconds: TimeInterval = 180
    /// How long the silence UI waits for AI follow-up suggestions before showing local fallback.
    public static let followUpSuggestionAITimeoutSeconds: TimeInterval = 2.5
    /// Number of most recent conversation turns to keep verbatim in prompts.
    /// Older turns within the history window are compressed to save input tokens.
    public static let verbatimHistoryTurns: Int = 3
    /// Maximum sentences to retain per compressed (non-verbatim) history turn.
    public static let compressedHistoryMaxSentences: Int = 2
    /// Minimum words in a partial transcription before triggering speculative generation.
    public static let speculativeMinWords: Int = 12
    /// Jaccard word similarity threshold between partial and final transcription.
    /// Above this, the speculative response is reused instead of regenerating.
    public static let speculativeSimilarityThreshold: Double = 0.85
    /// Rolling speculative hit rate threshold (%). Below this, speculation is disabled.
    public static let speculativeMinHitRatePercent: Double = 40.0
    /// Warm-up period: allow this many speculative attempts before gating on hit rate.
    public static let speculativeMinAttemptsBeforeGating: Int = 3
    /// Interval (in accumulated characters) between mid-stream health checks.
    public static let streamHealthCheckIntervalChars: Int = 200
    /// Jaccard character similarity threshold for repetition detection in stream.
    public static let streamRepetitionThreshold: Double = 0.85
    /// Multiplier for maxOutputTokens when retrying after quality failure (uses cheaper model).
    public static let qualityRetryMaxOutputTokensMultiplier: Double = 0.5
    /// Network latency threshold (ms) before warning the user.
    public static let networkLatencyWarningMs: Int = 200
    /// API latency threshold (ms) beyond which we auto-downgrade the model.
    public static let adaptiveModelLatencyThresholdMs: Int = 300
    /// Dead letter queue entry expiry in seconds.
    public static let deadLetterExpirySeconds: TimeInterval = 60
    /// Maximum retry attempts for dead letter queue items.
    public static let deadLetterMaxRetries: Int = 3

    // MARK: Identifiers
    public static let bundleIdentifier = "com.meetingflow.app"
    public static let keychainService   = "com.meetingflow.app.keys"
    public static let appGroupIdentifier = "group.com.meetingflow"

    // MARK: Gemini Endpoints
    public static func geminiEndpoint(model: GeminiModel, streaming: Bool) -> URL {
        let base = "https://generativelanguage.googleapis.com/v1beta/models"
        let method = streaming ? "streamGenerateContent" : "generateContent"
        return URL(string: "\(base)/\(model.rawValue):\(method)?alt=sse")!
    }
    
    // MARK: OpenAI Transcription
    /// OpenAI transcription API endpoint.
    public static let openAITranscriptionEndpoint = URL(string: "https://api.openai.com/v1/audio/transcriptions")!
    /// Longest utterance uploaded for cloud transcription (seconds).
    ///
    /// This MUST track `maxWhisperContextSeconds`, which is what
    /// `trimSpeechFrames` leaves in the speech buffer. The uploader used to cap
    /// at a hardcoded 15s while the buffer held 30s, and it kept the *suffix* —
    /// so anyone who spoke for longer than 15 seconds had the opening of their
    /// own question silently discarded, and the assistant answered the tail of a
    /// sentence it never saw the start of. A long scenario question is ordinary
    /// in a real meeting, so that truncation was routine rather than an edge
    /// case. The two bounds are tied together here so they cannot drift again.
    public static let cloudTranscriptionMaxAudioSeconds: Double = maxWhisperContextSeconds

    /// Ceiling for a cloud transcription request (seconds). Stays well under the
    /// proxy's own 90s transcription deadline so the client, not the server,
    /// decides when to give up.
    public static let openAITranscriptionTimeoutCeiling: Double = 20.0

    /// Floor for a cloud transcription request (seconds).
    ///
    /// On the cloud-first path a timeout yields no transcript at all, so this is
    /// how long a live meeting stalls before the utterance is abandoned. Short
    /// utterances are the overwhelming majority of meeting speech, and they keep
    /// exactly the 10s fast-failure they have always had.
    public static let openAITranscriptionTimeoutFloor: Double = 10.0

    /// Request timeout scaled to the clip actually being sent.
    ///
    /// A flat timeout cannot serve both ends of the range. At 10s it was sized
    /// for short clips and would abandon a long utterance mid-flight — while the
    /// proxy carried on to its 90s deadline and still billed the reservation, so
    /// the user paid for a transcript that was thrown away. Raising the flat
    /// value instead would make every *short* utterance — the common case in a
    /// live meeting — fail twice as slowly, which is the worse trade.
    ///
    /// Scaling keeps both: a 3s utterance still gives up at 10s, while a
    /// full-length 30s clip gets the room it needs to actually land.
    public static func cloudTranscriptionTimeout(forAudioSeconds audioSeconds: Double) -> Double {
        // Connection setup, upload, and provider queueing, independent of length.
        let fixedOverhead: Double = 8.0
        // Transcription runs far faster than realtime; this is deliberately
        // generous so normal variance never trips the deadline.
        let perAudioSecond: Double = 0.4
        let scaled = fixedOverhead + (max(0, audioSeconds) * perAudioSecond)
        return min(openAITranscriptionTimeoutCeiling,
                   max(openAITranscriptionTimeoutFloor, scaled))
    }

    // MARK: System Audio / Speaker Suppression
    /// RMS energy threshold to consider system audio "active" (interviewer speaking).
    /// Set above typical fan/AC noise floor (~0.001) but below normal speech (~0.01–0.05).
    /// Raise this if mic is incorrectly suppressed; lower if quiet interviewers are missed.
    public static let systemAudioEnergyThreshold: Float = 0.004
    /// VAD energy threshold for the SYSTEM AUDIO pipeline.
    /// ScreenCaptureKit loopback audio is much quieter than mic input (typical speech
    /// RMS 0.004–0.02 vs mic 0.01–0.05). Using the mic threshold (0.015) here caused
    /// the speaker pipeline to miss quiet-to-normal system audio entirely — the energy
    /// tracker suppressed the mic (bleed-through guard) while the system VAD never
    /// fired, so nothing was transcribed at all.
    /// Keep this at or below `systemAudioEnergyThreshold`. A higher VAD threshold
    /// creates a dead zone where speaker audio suppresses the mic but never enters
    /// the system transcription pipeline.
    public static let systemAudioVadThreshold: Float = 0.004
    /// VAD silence hangover for the SYSTEM AUDIO pipeline (milliseconds).
    /// Zoom/Meet audio has network-jitter gaps and codec fades that the 800ms mic
    /// hangover interprets as end-of-speech, splitting sentences into fragments.
    public static let systemAudioVadHangoverMs: Int = 1400
    /// Consecutive system audio chunks above threshold before the mic pipeline is flushed.
    /// Each chunk ≈ 0.3s. Default 2 = ~0.6s grace period.
    /// Prevents a single cough, breath, or UI keystroke from wiping the candidate's partial mid-sentence.
    public static let systemAudioFlushGraceChunks: Int = 2
    /// Shortened active window for mic suppression decisions (seconds).
    /// The full systemAudioActiveWindow (2.0s in STTService) keeps the speaker bubble visible
    /// during natural pauses, but 2.0s is too long for mic suppression — it prevents the
    /// candidate from responding promptly. 0.8s releases suppression faster after the speaker stops.
    public static let systemAudioActiveWindowForSuppression: TimeInterval = 0.8
    /// Minimum one-sided word containment ratio to consider mic text as speaker bleed-through.
    /// 0.55 aggressively catches bleed-through fragments (which share most words with the speaker).
    /// Genuine candidate speech over the speaker would use different topic-words, so false
    /// positives at this threshold are rare. Combined with the `speakerActive` gate, this
    /// only fires when system audio is actually playing.
    public static let oneSidedContainmentThreshold: Double = 0.55
    /// Word overlap with the speaker's last final that a quiet, low-confidence mic
    /// final needs before loudness may relabel it as bleed. Without it, any short
    /// reply said while the speaker was talking ("Okay, thank you.") qualified.
    public static let micBleedPartialOverlapThreshold: Double = 0.35

    // MARK: Cloud STT Pre-screening (cost + quality gate)
    /// Minimum audio duration before sending a segment to the cloud STT API.
    /// Filters noise bursts and ultra-short utterances that waste API budget.
    public static let cloudMinAudioDurationSeconds: Double = 1.0
    /// Final utterances have already passed VAD, so short acknowledgements should
    /// still be transcribed. Partial requests retain the stricter one-second gate.
    public static let cloudMinFinalAudioDurationSeconds: Double = audioChunkDuration
    /// Minimum RMS energy required to send audio to cloud STT.
    /// Prevents API calls on near-silent or ambient-noise-only segments.
    public static let cloudMinRMSThreshold: Float = 0.005
    /// How long a cloud STT request waits for subscription state to load before
    /// proceeding anyway. Sits on the speaker-stops-to-answer-starts path, and
    /// the proxy enforces quota server-side regardless, so this is a short
    /// courtesy wait rather than a gate.
    public static let subscriptionReadinessWaitSeconds: Double = 0.5
    /// Capture-to-processing lag above which the audio pipeline is falling behind
    /// real time. One chunk of scheduling jitter is normal; a backlog is not, and
    /// no engine can transcribe faster than audio reaches it.
    public static let audioPipelineLagWarningSeconds: Double = 0.6

    // MARK: - Metronome (Pacing & Tone)
    /// Target Words Per Minute (WPM) threshold. Above this, the indicator turns red.
    public static let metronomeMaxWPM: Double = 160.0
    /// Wait for a meaningful sample before judging pace.
    public static let metronomePaceMinimumSeconds: Double = 4.0
    public static let metronomePaceMinimumWords: Int = 12
    public static let metronomePaceWindow: Double = 8.0
    /// Require continuing fast speech, rather than one burst of partial words.
    public static let metronomePaceConfirmationSeconds: Double = 1.0
    public static let metronomePaceFreshness: Double = 2.0
    /// Threshold for pitch standard deviation to detect monotone voice.
    /// Normalized 0.0-1.0. Lower means more monotone.
    public static let metronomeMonotoneThreshold: Float = 0.02
    /// Window size for calculating pitch variance (seconds).
    public static let metronomeAnalysisWindow: TimeInterval = 4.0

    // MARK: - Teleprompter
    /// Default scrolling speed in pixels per second.
    public static let teleprompterScrollSpeed: Double = 18.0
}
