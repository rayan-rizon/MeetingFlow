import Foundation
@preconcurrency import WhisperKit

@MainActor
public class WhisperState: ObservableObject {
    public static let shared = WhisperState()
    
    @Published public var phase: OfflineModelPhase = .idle
    fileprivate var loadToken: UUID?
    @Published public var canRepairDownload = false
    @Published public var failureMessage: String?
    @Published public var downloadProgress: Double = 0.0
    @Published public var isDownloading: Bool = false
    @Published public var downloadMessage: String = ""
    /// True once a model has finished downloading + loading and is ready to transcribe.
    /// Drives the "On-device · Ready" badge in settings.
    @Published public var isModelReady: Bool = false
}

/// Thread-safe rate limiter for the download progress callback (runs on
/// WhisperKit's download thread). Reports at most once per ~1% of progress so a
/// high-frequency callback can't flood the main actor.
private final class DownloadProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var lastReported: Double = -1

    func shouldReport(_ fraction: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if fraction >= 1.0 || fraction - lastReported >= 0.01 {
            lastReported = fraction
            return true
        }
        return false
    }
}

// MARK: - WhisperEngine

/// Swift actor wrapping WhisperKit for on-device speech recognition.
/// Runs on a dedicated background actor to avoid blocking the main thread.
/// Supports automatic model download, CoreML/Neural Engine acceleration on Apple Silicon.
public actor WhisperEngine {

    // MARK: - State

    private var whisper: WhisperKit?
    private var currentModelSize: WhisperModelSize = WhisperModelResolver.resolvedModel()
    public private(set) var isLoaded: Bool = false
    public private(set) var isTranscribing: Bool = false

    // MARK: - Singleton

    public static let shared = WhisperEngine()
    private init() {}

    private var loadTask: Task<WhisperKit, Error>?

    /// Load the Whisper model. Downloads from Hugging Face if not cached locally.
    /// Call this during app launch (background priority) so it's warm by the time the user speaks.
    /// - Parameter modelSize: Which Whisper model to load (default: `base.en`).
    public func loadModel(_ modelSize: WhisperModelSize? = nil, retry: Bool = false, repairDownload: Bool = false) async throws {
        let blocked = await MainActor.run { WhisperState.shared.phase == .failed || WhisperState.shared.phase == .paused }
        if blocked && !retry { throw RecoveryError.modelUnavailable }
        let modelSize = modelSize ?? WhisperModelResolver.resolvedModel()
        if let existingTask = loadTask, currentModelSize == modelSize {
            AppLogger.stt.info("Whisper model load already in progress: \(modelSize.rawValue, privacy: .public)")
            _ = try await existingTask.value
            return
        }

        loadTask?.cancel()

        guard !isLoaded || currentModelSize != modelSize else {
            AppLogger.stt.info("Whisper model already loaded: \(modelSize.rawValue, privacy: .public)")
            return
        }

        AppLogger.stt.info("Loading Whisper model: \(modelSize.rawValue, privacy: .public)")
        let start = Date()
        currentModelSize = modelSize
        isLoaded = false
        whisper = nil

        let token = UUID()
        let task = Task { [modelVariant = modelSize.whisperKitVariant] () -> WhisperKit in
            try Task.checkCancellation()
            let fm = FileManager.default
            let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let destination = documents.appendingPathComponent("huggingface/models/argmaxinc/whisperkit-coreml")
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            if repairDownload {
                for folder in OfflineModelResources.cachedFolders(in: destination, variant: modelVariant) {
                    try fm.removeItem(at: folder)
                }
            }
            let attributes = try fm.attributesOfFileSystem(forPath: destination.path)
            let free = (attributes[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
            // Account for already cached files without bypassing the scratch-space reserve.
            let cached = OfflineModelResources.cachedBytes(in: destination, variant: modelVariant)
            try OfflineModelResources.validate(model: modelSize, physicalMemory: ProcessInfo.processInfo.physicalMemory,
                criticalPressure: MemoryPressureHandler.shared.currentLevel == .critical, freeBytes: free, cachedBytes: cached)
            // Only clear the HuggingFace cache ONCE after a fresh install / version bump.
            let cacheResetKey = "whisper_cache_reset_v3"
            if !UserDefaults.standard.bool(forKey: cacheResetKey) {
                let fm = FileManager.default
                let supportDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                let hfCache = supportDir.appendingPathComponent("huggingface/models")
                if fm.fileExists(atPath: hfCache.path) {
                    try? fm.removeItem(at: hfCache)
                    AppLogger.stt.info("One-time: wiped HuggingFace cache to clear any corrupted CoreML caches")
                }
                UserDefaults.standard.set(true, forKey: cacheResetKey)
            }

            // Phase 4: Use HardwareInfo to configure optimal compute options
            let computeOptions: ModelComputeOptions
            if HardwareInfo.current.isAppleSilicon {
                // Prefer Neural Engine on Apple Silicon for best performance/watt
                computeOptions = ModelComputeOptions()  // WhisperKit auto-selects ANE/GPU/CPU
            } else {
                // On Intel, CPU-only with maximum threads
                computeOptions = ModelComputeOptions(
                    audioEncoderCompute: .cpuOnly,
                    textDecoderCompute: .cpuOnly
                )
            }
            
            try Task.checkCancellation()
            await MainActor.run {
                guard !Task.isCancelled else { return }
                WhisperState.shared.loadToken = token
                WhisperState.shared.canRepairDownload = false
                WhisperState.shared.phase = .downloading
                WhisperState.shared.failureMessage = nil
                WhisperState.shared.isDownloading = true
                WhisperState.shared.isModelReady = false
                WhisperState.shared.downloadProgress = 0.0
                WhisperState.shared.downloadMessage = "Preparing download..."
            }
            
            // Download using the ProgressCallback.
            // Throttle to ~1% steps: WhisperKit fires this callback very frequently
            // (per byte-range), and spawning a @MainActor Task per tick floods the
            // main actor and starves SwiftUI rendering (ControlBar + Settings go
            // blank during download). Coalesce on a thread-safe throttle instead.
            let throttle = DownloadProgressThrottle()
            let modelFolder = try await WhisperKit.download(variant: modelVariant) { progress in
                let fraction = progress.fractionCompleted
                guard throttle.shouldReport(fraction) else { return }
                Task { @MainActor in
                    guard WhisperState.shared.loadToken == token else { return }
                    WhisperState.shared.downloadProgress = fraction
                    WhisperState.shared.downloadMessage = "Downloading… \(Int(fraction * 100))%"
                }
            }
            
            // Keep the busy indicator visible through the load/prewarm phase —
            // the model isn't usable until WhisperKit finishes loading below.
            try Task.checkCancellation()
            await MainActor.run {
                guard WhisperState.shared.loadToken == token else { return }
                WhisperState.shared.phase = .loading
                WhisperState.shared.downloadProgress = 1.0
                WhisperState.shared.downloadMessage = "Loading model…"
            }

            let config = WhisperKitConfig(
                modelFolder: modelFolder.path,
                computeOptions: computeOptions,
                verbose: false,
                logLevel: .error,
                prewarm: true,
                load: true,
                download: false // Handled above
            )

            return try await WhisperKit(config)
        }

        loadTask = task

        do {
            let kit = try await task.value
            try Task.checkCancellation()
            guard self.loadTask == task else { throw CancellationError() }
            self.whisper = kit
            self.isLoaded = true

            await MainActor.run {
                guard WhisperState.shared.loadToken == token else { return }
                WhisperState.shared.phase = .ready
                WhisperState.shared.isDownloading = false
                WhisperState.shared.isModelReady = true
                WhisperState.shared.downloadMessage = ""
            }

            if self.loadTask == task {
                self.loadTask = nil
            }
            
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            AppLogger.stt.info("Whisper loaded in \(elapsed, privacy: .public)ms on \(HardwareInfo.current.chipFamily.rawValue, privacy: .public)")
        } catch {
            // An obsolete task must not overwrite a newer model's state.
            if self.loadTask == task {
                let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
                await MainActor.run {
                    WhisperState.shared.isDownloading = false
                    WhisperState.shared.isModelReady = false
                    if WhisperState.shared.phase != .paused {
                        WhisperState.shared.canRepairDownload = !cancelled && WhisperState.shared.phase == .loading && !(error is RecoveryError) && !(error is URLError) && (error as NSError).domain != NSCocoaErrorDomain
                        WhisperState.shared.phase = cancelled ? .cancelled : .failed
                        WhisperState.shared.failureMessage = cancelled
                            ? "Offline model setup was cancelled. Retry in Audio & Models when you’re ready."
                            : ErrorPresentation.message(for: error, fallback: RecoveryError.invalidModel.localizedDescription)
                    }
                }
            }
            if self.loadTask == task {
                self.loadTask = nil
            }
            throw error
        }
    }

    // MARK: - Transcription

    /// Which audio pipeline a transcription belongs to.
    ///
    /// The microphone and the system-audio (speaker) pipelines run at the same
    /// time during a meeting and both stream partials several times a second.
    /// They must not share supersede/cancel state — see `transcribe`.
    public enum Lane: String, Sendable, Hashable {
        case microphone
        case systemAudio
    }

    /// Latest partial/final work *per lane*. Superseding is deliberately scoped
    /// to one lane: a microphone partial cancelling the speaker's in-flight
    /// partial (and vice versa) is what froze the live speaker transcript
    /// mid-sentence — the cancelled request threw, the UI fell back to the empty
    /// confirmed text, and no further partial ever landed until the final.
    private var activeFinalTasks: [Lane: Task<TranscriptionResult, Error>] = [:]
    private var activePartialTasks: [Lane: Task<TranscriptionResult, Error>] = [:]

    /// Tail of the shared inference chain. WhisperKit inference is still run one
    /// at a time — concurrent inference on a single model is neither safe nor
    /// faster — but lanes now *queue* behind each other instead of cancelling.
    /// Decoder worker threads WhisperKit may use for one transcription.
    ///
    /// One, not four. The workers parallelize across the 30-second windows of a
    /// single `transcribe` call, and this engine is fed short realtime chunks —
    /// one window each — so the extra three have no work to divide and exist
    /// only to allocate per-worker decoder state and contend for the same ANE.
    /// Concurrency here is already provided at a higher level: lanes are
    /// serialized deliberately through `inferenceTail`, because two Whisper runs
    /// racing for one neural engine finish later than the same two in sequence.
    private static let decodingWorkerCount = 1

    private var inferenceTail: Task<Void, Never>?

    /// Finals are the hand-off that makes a live turn real. Once one is
    /// pending, accepting more partial requests only extends the shared
    /// inference tail and can leave the speaker row stuck on its last words.
    /// Keep this counter (rather than a Boolean) because the microphone and
    /// system-audio lanes can finish at the same time.
    private var pendingFinalRequests = 0

    /// A partial must yield while a final is waiting. The caller already has
    /// the last rendered hypothesis, so returning an empty partial is safer
    /// than queueing stale work behind the final.
    nonisolated static func shouldSkipPartialWhileFinalPending(_ count: Int) -> Bool {
        count > 0
    }

    /// Transcribe a batch of 16kHz mono PCM float32 samples.
    /// - Parameters:
    ///   - samples: Raw audio samples (at least 0.3s recommended).
    ///   - isFinal: Whether this is a final transcription (uses higher quality settings)
    ///              or a streaming partial (uses faster settings).
    ///   - lane: Which capture pipeline the audio came from. Work is superseded
    ///           only within a lane.
    /// - Returns: `TranscriptionResult` with text, confidence, and language.
    /// - Throws: `AppError.modelNotFound` if model not loaded, or transcription failures.
    public func transcribe(
        _ samples: [Float],
        isFinal: Bool = true,
        lane: Lane = .microphone,
        translateToEnglish: Bool = false
    ) async throws -> TranscriptionResult {
        guard let whisperKit = whisper, isLoaded else {
            throw AppError.modelNotFound(name: currentModelSize.rawValue)
        }

        guard !samples.isEmpty else {
            return TranscriptionResult(text: "", confidence: 0, isFinal: isFinal)
        }

        if !isFinal, Self.shouldSkipPartialWhileFinalPending(pendingFinalRequests) {
            return TranscriptionResult(text: "", confidence: 0, isFinal: false)
        }

        if isFinal {
            pendingFinalRequests += 1
            // Do not let new partial hypotheses from either capture lane keep
            // extending the queue ahead of this final. A running WhisperKit
            // call remains serialized by `inferenceTail`; cancellation is
            // cooperative, but all queued stale partials are removed from the
            // per-lane supersede chain immediately.
            for task in activePartialTasks.values { task.cancel() }
            activePartialTasks.removeAll()
        }

        defer {
            if isFinal {
                pendingFinalRequests = max(0, pendingFinalRequests - 1)
            }
        }

        // A newer request from the same lane always supersedes the older partial
        // for that lane — its audio window is a strict superset.
        let previousPartial = activePartialTasks[lane]
        previousPartial?.cancel()
        let previousFinal = isFinal ? activeFinalTasks[lane] : nil
        let queuedAhead = inferenceTail

        let task = Task<TranscriptionResult, Error> {
            _ = try? await previousPartial?.value
            _ = try? await previousFinal?.value
            _ = await queuedAhead?.value
            try Task.checkCancellation()
            let result = try await self.performTranscription(
                samples,
                whisperKit: whisperKit,
                isFinal: isFinal,
                lane: lane,
                translateToEnglish: translateToEnglish
            )
            try Task.checkCancellation()
            return result
        }

        if isFinal {
            activeFinalTasks[lane] = task
        } else {
            activePartialTasks[lane] = task
        }
        inferenceTail = Task { _ = try? await task.value }

        defer { clearCompletedTask(task, isFinal: isFinal, lane: lane) }
        return try await task.value
    }

    private func clearCompletedTask(
        _ task: Task<TranscriptionResult, Error>,
        isFinal: Bool,
        lane: Lane
    ) {
        if isFinal {
            if activeFinalTasks[lane] == task { activeFinalTasks[lane] = nil }
        } else {
            if activePartialTasks[lane] == task { activePartialTasks[lane] = nil }
        }
    }
    
    private func performTranscription(
        _ samples: [Float],
        whisperKit: WhisperKit,
        isFinal: Bool,
        lane: Lane = .microphone,
        translateToEnglish: Bool = false
    ) async throws -> TranscriptionResult {

        isTranscribing = true
        defer { isTranscribing = false }

        let start = Date()

        let isEnglishOnly = currentModelSize.rawValue.hasSuffix(".en")

        // Differentiate decoding options for partials vs finals:
        // - Partials: faster (fewer fallbacks, no word timestamps, no language detection)
        // - Finals: higher quality (full fallbacks, word timestamps)
        //
        // `usePrefillPrompt` is how WhisperKit forces the language and task
        // tokens; without it `language` and `.translate` are silently ignored.
        // Prior transcript text is a different option (`promptTokens`), which
        // stays unused so each segment is decoded independently.
        //
        // noSpeechThreshold lowered to 0.3 (from 0.6) — the higher value was too
        // aggressive and caused valid speech segments to return empty results.
        // Pin the decoder to the configured meeting language, except when the
        // user explicitly selected Auto-detect. `.en` models only speak English,
        // so they are pinned to it outright.
        //
        // In translate mode Whisper always targets English, and passing the
        // *source* language would fight that — leave it to auto-detect.
        let configuredLanguage = WhisperModelResolver.currentLanguageCode()
        let shouldDetectLanguage = configuredLanguage == WhisperModelResolver.automaticLanguageCode
        var targetLangCode: String? = translateToEnglish
            ? nil
            : (isEnglishOnly ? "en" : (shouldDetectLanguage ? nil : configuredLanguage))

        if isEnglishOnly && translateToEnglish {
            // An English-only model cannot translate; it just decodes English.
            targetLangCode = "en"
        }

        // A decoder pinned to Spanish turns English speech into Spanish: it
        // translates, which put a second, Spanish copy of the interviewer into
        // the transcript and rendered the candidate's English in Spanish. Pinning
        // is right for the configured language, so check the audio first and
        // drop to English only when it clearly is English.
        if !translateToEnglish, !isEnglishOnly, let configured = targetLangCode, configured != "en" {
            targetLangCode = await spokenLanguage(configured: configured, samples: samples, lane: lane, isFinal: isFinal, whisperKit: whisperKit)
        }

        let decodingTask: DecodingTask = (translateToEnglish && !isEnglishOnly) ? .translate : .transcribe
        let forcesLanguageAndTask = Self.forcesLanguageAndTask(language: targetLangCode, task: decodingTask)

        let options: DecodingOptions
        if isFinal {
            options = DecodingOptions(
                verbose: false,
                task: decodingTask,
                language: targetLangCode,
                temperature: 0.0,
                temperatureIncrementOnFallback: 0.2,
                temperatureFallbackCount: Self.temperatureFallbackCount,
                topK: 5,
                usePrefillPrompt: forcesLanguageAndTask,
                usePrefillCache: false,
                detectLanguage: shouldDetectLanguage,
                skipSpecialTokens: true,
                withoutTimestamps: false,
                wordTimestamps: true,
                suppressBlank: true,
                supressTokens: nil,
                compressionRatioThreshold: 2.4,
                logProbThreshold: -1.0,
                noSpeechThreshold: 0.3,
                concurrentWorkerCount: Self.decodingWorkerCount,
                chunkingStrategy: nil
            )
        } else {
            // Partial: prioritize speed over accuracy
            options = DecodingOptions(
                verbose: false,
                task: decodingTask,
                language: targetLangCode,
                temperature: 0.0,
                temperatureIncrementOnFallback: 0.3,
                temperatureFallbackCount: Self.temperatureFallbackCount,
                topK: 3,
                usePrefillPrompt: forcesLanguageAndTask,
                usePrefillCache: false,
                detectLanguage: shouldDetectLanguage,
                skipSpecialTokens: true,
                withoutTimestamps: true,
                wordTimestamps: false,
                suppressBlank: true,
                supressTokens: nil,
                compressionRatioThreshold: 2.4,
                logProbThreshold: -1.0,
                noSpeechThreshold: 0.3,
                concurrentWorkerCount: Self.decodingWorkerCount,
                chunkingStrategy: nil
            )
        }

        let results = try await whisperKit.transcribe(audioArray: samples, decodeOptions: options)
        let elapsed = Int(Date().timeIntervalSince(start) * 1000)

        guard let firstResult = results.first else {
            return TranscriptionResult(text: "", confidence: 0, latencyMs: elapsed)
        }

        let language = firstResult.language

        let segments = Self.speechSegments(firstResult.segments, language: language, isFinal: isFinal)
        if segments.count < firstResult.segments.count {
            let measures = firstResult.segments
                .map { "lp=\(String(format: "%.2f", $0.avgLogprob)) cr=\(String(format: "%.2f", $0.compressionRatio)) words=\($0.text.split(whereSeparator: \.isWhitespace).count)" }
                .joined(separator: "; ")
            AppLogger.stt.warning("Discarding \(firstResult.segments.count - segments.count, privacy: .public) of \(firstResult.segments.count, privacy: .public) Whisper segments as non-speech [\(measures, privacy: .public)]")
        }
        guard !segments.isEmpty else {
            return TranscriptionResult(
                text: "",
                confidence: 0,
                isFinal: isFinal,
                latencyMs: elapsed,
                rejectedAsNonSpeech: !firstResult.segments.isEmpty
            )
        }

        // WhisperKit returns segments; combine them
        let fullText = Self.cleanedText(
            segments.map { $0.text }.joined(separator: " "),
            language: language
        )
        guard !fullText.isEmpty else {
            return TranscriptionResult(text: "", confidence: 0, isFinal: isFinal, latencyMs: elapsed, rejectedAsNonSpeech: true)
        }

        // Derive confidence from average logprob (higher = better; cap at 1.0)
        let avgLogProb = segments
            .map { $0.avgLogprob }
            .reduce(0, +) / Float(segments.count)
        let confidence = min(1.0, max(0.0, (avgLogProb + 1.0)))   // Rough normalization

        AppLogger.logTranscription(
            latencyMs: elapsed,
            confidence: confidence,
            language: language,
            isFinal: isFinal
        )

        // Report STT latency to PerformanceProfiler
        await PerformanceProfiler.shared.record(.sttLatency, valueMs: Double(elapsed))

        return TranscriptionResult(
            text: fullText,
            confidence: confidence,
            detectedLanguage: language,
            isFinal: isFinal,
            latencyMs: elapsed
        )
    }

    /// No re-decoding at a higher temperature when the greedy pass fails.
    ///
    /// A failed greedy pass on a quiet or noisy microphone is Whisper saying
    /// "no speech here". The fallback then *samples* at 0.3–0.6, and sampling
    /// is what writes fluent invented sentences ("…go back to the city and go
    /// back to the city", "See you in the next video!") that score well enough
    /// to pass every floor below. Measured on base.en over 19 speech-like noise
    /// clips × 3 runs: 9 clips invented text with the fallback, none without it,
    /// and clear or accented English decoded the same either way. Speech too
    /// unclear for a greedy pass now yields an empty final, which the caller
    /// recovers from the latest live caption.
    static let temperatureFallbackCount = 0

    /// The model currently loaded, or nil. For diagnostics.
    public var loadedModel: WhisperModelSize? { isLoaded ? currentModelSize : nil }

    /// Whether the model this meeting's language needs is the one loaded.
    ///
    /// "Some model is loaded" was the old test, so after switching a meeting to
    /// Bangla the microphone kept decoding with the small English or base model,
    /// which wrote Hindi, Arabic and Korean speech as English translations and
    /// Bangla in the wrong script.
    public func isLoaded(_ model: WhisperModelSize) -> Bool {
        isLoaded && currentModelSize == model
    }

    // MARK: - Spoken-language check

    /// The language the audio is in, for a decoder pinned to `configured`.
    ///
    /// The model's own language detector runs on the clip. Only a clear English
    /// verdict overrides the pin: English is the one language people routinely
    /// speak in a meeting set to another, while the detector confuses close
    /// languages (Bengali and Hindi, say), and a wrong override is worse than the pin.
    /// The verdict is kept for a few seconds per lane so partials and the final
    /// of one utterance agree and detection is not paid for on every pass.
    private func spokenLanguage(
        configured: String,
        samples: [Float],
        lane: Lane,
        isFinal: Bool,
        whisperKit: WhisperKit
    ) async -> String {
        let now = Date()
        let previous = laneLanguages[lane].flatMap { $0.configured == configured ? $0 : nil }
        // A partial reuses the lane's recent verdict. A final never does: it has
        // the whole utterance, while the verdict may have been made on its first
        // second (or on the previous speaker's last), and a wrong early guess
        // would otherwise decode — and translate — the whole utterance.
        if !isFinal, let previous, now.timeIntervalSince(previous.decidedAt) < Self.languageVerdictLifetime {
            return previous.language
        }
        guard samples.count >= Self.minimumDetectionSamples else { return previous?.language ?? configured }

        let language: String
        do {
            let detection = try await whisperKit.detectLangauge(
                audioArray: Array(samples.prefix(Self.maximumDetectionSamples))
            )
            let probability = detection.langProbs[detection.language].map { exp($0) }
            language = Self.spokenLanguage(
                configured: configured,
                detected: detection.language,
                probability: probability,
                previous: previous.map { now.timeIntervalSince($0.decidedAt) < Self.languageVerdictLifetime * 2 ? $0.language : nil } ?? nil
            )
            AppLogger.stt.info("🌐 Whisper heard \(detection.language, privacy: .public) p=\(String(format: "%.2f", probability ?? -1), privacy: .public) over \(samples.count / 16_000, privacy: .public)s \(isFinal ? "final" : "partial", privacy: .public) (meeting \(configured, privacy: .public)) → decoding as \(language, privacy: .public)")
        } catch {
            language = previous?.language ?? configured
        }
        laneLanguages[lane] = LaneLanguage(configured: configured, language: language, decidedAt: now)
        return language
    }

    /// `configured` unless the detector says English with real confidence.
    ///
    /// A recent English verdict is sticky: the detector's guess on a second of
    /// accented or noisy speech swings, and going back to the pinned language on
    /// a weak "Spanish" flipped one speaker's English between English and Spanish
    /// sentence by sentence. Leaving English again takes a confident verdict.
    static func spokenLanguage(configured: String, detected: String, probability: Float?, previous: String? = nil) -> String {
        guard configured != "en" else { return configured }
        let p = probability ?? 0
        if detected == "en" { return p >= englishOverrideProbability ? "en" : (previous == "en" ? "en" : configured) }
        if previous == "en", !(detected == configured && p >= leaveEnglishProbability) { return "en" }
        return configured
    }

    static let englishOverrideProbability: Float = 0.5
    static let leaveEnglishProbability: Float = 0.8
    static let languageVerdictLifetime: TimeInterval = 8
    static let minimumDetectionSamples = 16_000
    static let maximumDetectionSamples = 16_000 * 30

    private struct LaneLanguage {
        let configured: String
        let language: String
        let decidedAt: Date
    }

    private var laneLanguages: [Lane: LaneLanguage] = [:]

    /// Whether to force the language and task tokens for this pass.
    ///
    /// A non-English meeting needs them: unforced, a Spanish meeting came back
    /// as an English translation or English-sounding gibberish (2026-10-23),
    /// and translation never happened at all. English is left to the model,
    /// as before: forcing it there doubled the sentences invented from
    /// reversed-speech noise (4 of 12 clips against 2) with no gain in accuracy.
    static func forcesLanguageAndTask(language: String?, task: DecodingTask) -> Bool {
        task == .translate || (language != nil && language != "en")
    }

    /// Whisper's own failure floors: a segment averaging below -1.0 log-prob per
    /// token, or compressing past 2.4 (repetition), is not a transcript.
    static let minimumSegmentAvgLogProb: Float = -1.0
    static let maximumSegmentCompressionRatio: Float = 2.4

    /// Bengali and Hindi tokenise into long runs of byte-level tokens, so their
    /// token-ID compression ratio is high for perfectly good speech. Measured
    /// on large-v3 (2026-10-26): clean Bengali sentences came back at 3.2–4.5
    /// with log-prob around -0.2, and a Hindi sentence at 2.2, while Russian,
    /// Japanese, Korean and Arabic stayed at 0.9–1.4. Real repetition loops in
    /// the same Bengali run measured 19–42. The Latin-script 2.4 ceiling threw
    /// every Bengali segment away, so the candidate's speech never appeared.
    static let indicScriptLanguages: Set<String> = ["bn", "hi"]
    static let maximumIndicSegmentCompressionRatio: Float = 8.0

    static func maximumCompressionRatio(forLanguage language: String?) -> Float {
        guard let language, indicScriptLanguages.contains(language) else { return maximumSegmentCompressionRatio }
        return maximumIndicSegmentCompressionRatio
    }

    /// The segments that are speech rather than invented text.
    ///
    /// Whisper's silence rule is `noSpeechProb > threshold && avgLogprob < -1`,
    /// but WhisperKit never computes `noSpeechProb` (it is always 0), so the
    /// `noSpeechThreshold` above does nothing. On a quiet or noisy microphone the
    /// decoder therefore returns fluent invented sentences — "The road to the city
    /// is now closed…" — at near-zero confidence, and they were shown as the
    /// candidate speaking. The log-prob floor is the half of that rule we can
    /// still apply, per segment, so a real sentence keeps its words while a
    /// hallucinated tail after it is dropped.
    ///
    /// A short segment needs more certainty. With the meeting language forced,
    /// the decoder fills the quiet tail after a question with a few words in
    /// that language — "¡No, no, no, no!" at -0.91, "¡Párate!" at -0.55 — and
    /// one was committed as a new question and answered. Real speech in the
    /// same run decoded at -0.1 to -0.25.
    ///
    /// A segment that fails only the repetition check may still hold real speech
    /// that came before the loop, which is how large-v3 tends to end a long
    /// Bengali sentence. The words before the loop are kept, provided enough of
    /// them came first for it to be speech and not a loop from the start.
    ///
    /// The short-segment rule guards what gets committed, so it applies to
    /// finals only. A partial is replaced by the final a moment later, and
    /// holding partials to it hid nearly every live Bengali caption (its
    /// short-phrase log-probs run -0.5 to -0.7), so the row never streamed.
    static func speechSegments(_ segments: [TranscriptionSegment], language: String? = nil, isFinal: Bool = true) -> [TranscriptionSegment] {
        let maximumCompressionRatio = maximumCompressionRatio(forLanguage: language)
        return segments.compactMap { segment in
            var segment = segment
            var text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            if segment.compressionRatio > maximumCompressionRatio {
                guard let spoken = speechBeforeRepetition(text) else { return nil }
                text = spoken
                segment.text = " " + spoken
            }
            let isShort = isFinal && text.split(whereSeparator: \.isWhitespace).count <= shortSegmentMaxWords
            return segment.avgLogprob >= (isShort ? minimumShortSegmentAvgLogProb : minimumSegmentAvgLogProb) ? segment : nil
        }
    }

    /// The words ahead of the first repetition loop (a run of one to six words
    /// repeated three times over), or nil when the text has no loop or has fewer
    /// than `minimumWordsBeforeRepetition` words before it.
    static func speechBeforeRepetition(_ text: String) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace)
        for start in words.indices {
            for period in 1...maximumRepetitionPeriod {
                let end = start + period * 3
                guard end <= words.count else { continue }
                guard (start..<(end - period)).allSatisfy({ words[$0] == words[$0 + period] }) else { continue }
                return start >= minimumWordsBeforeRepetition
                    ? words[..<start].joined(separator: " ")
                    : nil
            }
        }
        return nil
    }

    static let maximumRepetitionPeriod = 6
    static let minimumWordsBeforeRepetition = 3

    /// Whisper writes Bengali as byte-level tokens, and a segment that ends in
    /// the middle of a character decodes to U+FFFD ("হত�", "ভা�িটাই" on a live
    /// caption). Those marks are never speech. Indic text also loops inside a
    /// single word ("জায়গায়ায়ায়"): a unit of two to six characters repeated
    /// three or more times is collapsed to one.
    static func cleanedText(_ text: String, language: String?) -> String {
        var cleaned = text.replacingOccurrences(of: "\u{FFFD}", with: "")
        if let language, indicScriptLanguages.contains(language),
           let loop = try? NSRegularExpression(pattern: "(.{2,6}?)\\1{2,}", options: [.dotMatchesLineSeparators]) {
            cleaned = loop.stringByReplacingMatches(
                in: cleaned,
                range: NSRange(cleaned.startIndex..., in: cleaned),
                withTemplate: "$1"
            )
        }
        return cleaned
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// Languages where on-device Whisper is measurably poor, as opposed to merely
    /// heavy: it garbles words and loops after a few seconds of Bengali. Settings
    /// steers these to a cloud engine.
    static let lowAccuracyLanguages: Set<String> = ["bn"]

    static let shortSegmentMaxWords = 4
    static let minimumShortSegmentAvgLogProb: Float = -0.5

    // MARK: - Model Management

    /// Unload the model from memory (e.g., to free RAM under memory pressure).
    public func unload() async {
        // Cancel the in-flight load first. `loadModel` assigns `self.whisper`
        // and `self.isLoaded = true` when its task resumes, so an unload that
        // only cleared the fields was undone moments later by a download that
        // was already running — the ~150MB model came back after the memory
        // pressure handler had explicitly released it.
        loadTask?.cancel()
        loadTask = nil

        // Pending inference holds the model alive and is now producing a result
        // nobody will read.
        for task in activePartialTasks.values { task.cancel() }
        for task in activeFinalTasks.values { task.cancel() }
        activePartialTasks.removeAll()
        activeFinalTasks.removeAll()
        inferenceTail?.cancel()
        inferenceTail = nil

        whisper = nil
        isLoaded = false
        await MainActor.run {
            WhisperState.shared.loadToken = nil
            WhisperState.shared.canRepairDownload = false
            WhisperState.shared.isDownloading = false
            WhisperState.shared.isModelReady = false
            WhisperState.shared.phase = .paused
            WhisperState.shared.failureMessage = RecoveryError.memory.localizedDescription
        }
        AppLogger.stt.info("Whisper model unloaded")
    }

    // MARK: - Warmup

    /// Pre-heat the compute pipeline by running a tiny silent inference.
    /// Call after `loadModel()` to ensure the Neural Engine / GPU is primed.
    public func warmup() async {
        guard isLoaded else { return }
        // Generate 0.5s of silence at 16kHz
        let silentSamples = [Float](repeating: 0, count: 8000)
        _ = try? await transcribe(silentSamples)
        AppLogger.stt.info("Whisper warmup complete")
    }
}
