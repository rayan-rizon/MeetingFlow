import Foundation
import Speech
import AVFoundation

// MARK: - AppleSpeechEngine

/// Swift actor wrapping SFSpeechRecognizer for native Apple dictation.
/// Provides a drop-in alternative to WhisperEngine.
///
/// **Streaming support**: When `shouldStream` is true (default), the engine
/// enables partial results so each intermediate hypothesis is published via
/// the `onPartial` callback while the final result is returned from `transcribe()`.
public actor AppleSpeechEngine {

    /// Apple can emit a useful partial hypothesis and then terminate the task
    /// with an empty final (commonly `kAFAssistantErrorDomain`). Preserve the
    /// latest words so the utterance can still become a committed turn and
    /// trigger the response pipeline.
    nonisolated static func resolvedFinalText(
        finalText: String,
        latestPartialText: String
    ) -> String {
        let final = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !final.isEmpty { return final }
        return latestPartialText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - State

    public private(set) var isLoaded: Bool = false
    public private(set) var isTranscribing: Bool = false

    private var configuredLanguageCode: String = "en"
    private var speechRecognizer: SFSpeechRecognizer? = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var activeTask: Task<TranscriptionResult, Error>?

    /// The open request for the current continuous draft session, if any.
    /// See `beginStreamingSegment()`.
    /// Held outside actor isolation so audio can be appended synchronously and
    /// therefore *in order*. Appending via `Task { await ... }` per chunk had no
    /// ordering guarantee, and a recognizer fed shuffled 300ms frames produces
    /// late or wrong text. `SFSpeechAudioBufferRecognitionRequest.append` is
    /// safe to call from any thread.
    private let streamingBox = StreamingBox()
    private var streamingTask: SFSpeechRecognitionTask?

    private final class StreamingBox: @unchecked Sendable {
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?

        func set(_ value: SFSpeechAudioBufferRecognitionRequest?) {
            lock.lock(); defer { lock.unlock() }
            request = value
        }

        var current: SFSpeechAudioBufferRecognitionRequest? {
            lock.lock(); defer { lock.unlock() }
            return request
        }
    }


    /// Called on the main actor with each partial (in-flight) transcription result.
    /// Set by STTService to forward partials into `partialTranscript`.
    private var onPartial: (@Sendable (String) -> Void)?
    
    /// Actor-safe setter for the partial result callback.
    /// STTService installs one callback per capture lane so microphone and
    /// system-audio hypotheses cannot overwrite one another.
    public func setOnPartial(_ handler: (@Sendable (String) -> Void)?) {
        self.onPartial = handler
    }

    // MARK: - Continuation Wrapper
    
    /// Synchronizes the one-shot continuation shared with Speech's callback.
    /// The lock protects both the continuation and the resume/nil transition.
    private final class ContinuationWrapper<T: Sendable, E: Error & Sendable>: @unchecked Sendable {
        private var continuation: CheckedContinuation<T, E>?
        private let lock = NSLock()
        
        init(_ continuation: CheckedContinuation<T, E>) {
            self.continuation = continuation
        }
        
        func resume(returning value: T) {
            lock.lock()
            defer { lock.unlock() }
            continuation?.resume(returning: value)
            continuation = nil
        }
        
        func resume(throwing error: E) {
            lock.lock()
            defer { lock.unlock() }
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }

    // MARK: - Capture Lanes

    /// Apple Speech allows more than one recognizer, but a single shared actor
    /// serializes every task and owns only one partial callback. The app records
    /// the microphone and meeting speaker concurrently, so each source needs an
    /// independent actor just like the local Whisper pipeline.
    public static let microphone = AppleSpeechEngine()
    public static let systemAudio = AppleSpeechEngine()

    /// Compatibility alias for callers that do not distinguish capture source.
    public static let shared = microphone
    private init() {}

    // MARK: - Locale

    /// The recognizer has to speak the meeting's language. Pinned to `en-US`, it
    /// answers Bengali or Hindi speech with confident English nonsense — and
    /// because the reported language code is a genuine one, `TranscriptLanguagePolicy`
    /// has no reason to reject it. Resolving the locale up front is what makes
    /// this engine safe to use as a live draft lane for non-English meetings.
    nonisolated static func bestLocale(for languageCode: String) -> Locale? {
        let code = TranscriptLanguagePolicy.normalize(languageCode)
        guard !code.isEmpty else { return nil }

        let matches = SFSpeechRecognizer.supportedLocales().filter {
            $0.identifier == code || $0.identifier.hasPrefix("\(code)-") || $0.identifier.hasPrefix("\(code)_")
        }
        guard !matches.isEmpty else { return nil }

        if let region = Locale.current.region?.identifier,
           let regional = matches.first(where: { $0.identifier == "\(code)-\(region)" }) {
            return regional
        }
        return matches.first(where: { $0.identifier == code })
            ?? matches.min(by: { $0.identifier < $1.identifier })
    }

    /// Whether an on-device draft lane can run right now for `languageCode`.
    ///
    /// On-device is the whole point: a server-backed recognizer would add the
    /// network round-trip this lane exists to avoid, and would ship meeting audio
    /// to a second vendor.
    /// Whether the user has granted Speech Recognition. Exposed so callers can
    /// tell "permission missing" (actionable by the user) apart from "no model
    /// for this language" (not actionable) without importing `Speech`.
    nonisolated static var isAuthorized: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    /// Whether this Mac can dictate `languageCode` without a server. Settings
    /// uses it to gray out languages Apple Dictation would refuse.
    /// Cached briefly: transcription asks on every segment, and a model the
    /// user installs in System Settings is picked up within a minute.
    nonisolated static func hasOnDeviceRecognizer(for languageCode: String) -> Bool {
        onDeviceSupportCache.value(for: languageCode) {
            guard let locale = bestLocale(for: languageCode),
                  let recognizer = SFSpeechRecognizer(locale: locale) else { return false }
            return recognizer.supportsOnDeviceRecognition
        }
    }

    private static let onDeviceSupportCache = OnDeviceSupportCache()

    private final class OnDeviceSupportCache: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String: (supported: Bool, checkedAt: Date)] = [:]

        func value(for code: String, compute: () -> Bool) -> Bool {
            lock.lock()
            if let entry = entries[code], Date().timeIntervalSince(entry.checkedAt) < 60 {
                lock.unlock()
                return entry.supported
            }
            lock.unlock()
            let supported = compute()
            lock.lock()
            entries[code] = (supported, Date())
            lock.unlock()
            return supported
        }
    }

    nonisolated static func isDraftLaneAvailable(languageCode: String) -> Bool {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { return false }
        guard let locale = bestLocale(for: languageCode),
              let recognizer = SFSpeechRecognizer(locale: locale) else { return false }
        return recognizer.isAvailable && recognizer.supportsOnDeviceRecognition
    }

    /// Why the draft lane is unavailable, for the log. The three causes need
    /// different fixes — grant a permission, pick a supported language, or wait
    /// for macOS to finish fetching an on-device model — so they must be
    /// distinguishable after the fact.
    nonisolated static var authorizationStateDescription: String {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            guard let locale = bestLocale(for: WhisperModelResolver.currentLanguageCode()) else {
                return "authorized, but no recognizer for this meeting language"
            }
            guard let recognizer = SFSpeechRecognizer(locale: locale) else {
                return "authorized, but \(locale.identifier) failed to initialise"
            }
            if !recognizer.isAvailable { return "authorized, but \(locale.identifier) is unavailable right now" }
            if !recognizer.supportsOnDeviceRecognition {
                return "authorized, but \(locale.identifier) has no on-device model installed"
            }
            return "authorized"
        case .denied: return "denied — enable Speech Recognition in System Settings → Privacy & Security"
        case .restricted: return "restricted by policy"
        case .notDetermined: return "not yet requested"
        @unknown default: return "unknown"
        }
    }

    /// Point this lane at the meeting's language. Cheap and idempotent, so
    /// callers can call it before every pass without tracking the last value.
    public func configure(languageCode: String) {
        let normalized = TranscriptLanguagePolicy.normalize(languageCode)
        guard !normalized.isEmpty else { return }
        guard normalized != configuredLanguageCode || speechRecognizer == nil else { return }
        guard let locale = Self.bestLocale(for: normalized) else {
            AppLogger.stt.warning("AppleSpeechEngine has no recognizer for \(normalized, privacy: .public) — keeping \(self.configuredLanguageCode, privacy: .public)")
            return
        }

        configuredLanguageCode = normalized
        speechRecognizer = SFSpeechRecognizer(locale: locale)
        AppLogger.stt.info("AppleSpeechEngine locale set to \(locale.identifier, privacy: .public)")
    }

    // MARK: - Setup

    /// Asks for Speech Recognition now if it has never been asked. Called when
    /// the user picks an engine that uses it, so the system prompt appears in
    /// Settings rather than in the middle of their first meeting.
    @discardableResult
    nonisolated static func requestAuthorizationIfNeeded() async -> Bool {
        guard SFSpeechRecognizer.authorizationStatus() == .notDetermined else { return isAuthorized }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    /// The user (or policy) has refused Speech Recognition. Not the same as
    /// "never asked", which a cloud meeting must stay quiet about.
    nonisolated static var isDeniedOrRestricted: Bool {
        let status = SFSpeechRecognizer.authorizationStatus()
        return status == .denied || status == .restricted
    }

    /// Prepare the engine. `promptIfNeeded` is false for the on-device draft
    /// lane under a cloud engine: a permission dialog over a live interview, for
    /// an enhancement the cloud transcript does not depend on, is the wrong trade.
    public func loadModel(promptIfNeeded: Bool = true) async throws {
        let status = SFSpeechRecognizer.authorizationStatus()
        
        switch status {
        case .authorized:
            self.isLoaded = true
            AppLogger.stt.info("AppleSpeechEngine loaded (authorized)")
        case .notDetermined:
            guard promptIfNeeded else {
                AppLogger.stt.info("AppleSpeechEngine skipped — Speech Recognition not granted yet, not prompting")
                throw AppError.audioPermissionDenied
            }
            let granted = await Self.requestAuthorizationIfNeeded()
            if granted {
                self.isLoaded = true
                AppLogger.stt.info("AppleSpeechEngine loaded (permissions granted)")
            } else {
                throw AppError.audioPermissionDenied
            }
        case .denied, .restricted:
            AppLogger.stt.error("AppleSpeechEngine authorization denied/restricted")
            throw AppError.audioPermissionDenied
        @unknown default:
            throw AppError.audioPermissionDenied
        }
    }

    // MARK: - Continuous Draft Session

    /// A genuinely continuous live-caption session for one speech segment.
    ///
    /// `transcribe(_:supersedeActive:)` below is a **batch** call: each
    /// invocation submits a fixed buffer, gets one recognition pass, and is
    /// done. Driving live captions by calling it every ~300ms on an
    /// ever-growing window (as the outer polling loop originally did for every
    /// engine) means re-submitting up to `maxPartialAudioSeconds` of audio as a
    /// brand-new request several times a second — the recognizer redoes
    /// work it already did on the last tick, and the growing resubmission
    /// itself gets slower as the segment goes on. That is what "still slow"
    /// was: routing the on-device engine through cloud/Whisper's batch-polling
    /// shape instead of using Apple Speech the way it is built to run.
    ///
    /// This keeps ONE request open for the whole segment and only ever
    /// *appends* the newest audio to it, so the recognizer decodes
    /// incrementally and partials arrive continuously — not as a burst every
    /// time a bigger batch happens to finish. STTService owns segment
    /// lifetime: begin on VAD speech-start, append on every audio chunk, end
    /// on VAD speech-end.
    public func beginStreamingSegment() {
        endStreamingSegment()

        guard isLoaded, let recognizer = speechRecognizer, recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else {
            AppLogger.stt.warning("AppleSpeechEngine: cannot start a live draft session — no on-device recognizer")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // Never server-side: the draft lane only runs where an on-device model exists.
        request.requiresOnDeviceRecognition = true

        let capturedOnPartial = self.onPartial
        streamingBox.set(request)
        streamingTask = recognizer.recognitionTask(with: request) { result, error in
            // The committed final for this segment comes from Nova/Whisper, not
            // this session — it exists purely to keep the live row moving, so a
            // late or empty final here is simply ignored. Errors are logged,
            // though: a lane that silently stops drafting looks exactly like the
            // engine being slow, and that is not a diagnosis anyone can act on.
            if let error {
                let nsError = error as NSError
                // `kAFAssistantErrorDomain 1101/216` is the routine "no speech in
                // this buffer" family, not a broken lane.
                if nsError.domain != "kAFAssistantErrorDomain" {
                    AppLogger.stt.warning("Live draft session ended with error: \(error.localizedDescription, privacy: .public)")
                }
                return
            }
            guard let result, !result.isFinal else { return }
            let text = result.bestTranscription.formattedString
            guard !text.isEmpty else { return }
            capturedOnPartial?(text)
        }
    }

    /// Feed the newest slice of a segment's audio into the open draft session.
    ///
    /// Opens one on demand if none exists. The flag that decides whether to draft
    /// locally is resolved asynchronously at meeting start, so the first speech
    /// segment can begin before it lands — and then every append for that whole
    /// segment landed on no session and was dropped, which showed up as a turn
    /// with no live text at all until its cloud final arrived.
    public nonisolated func appendStreamingAudio(_ samples: [Float]) {
        guard !samples.isEmpty,
              let request = streamingBox.current,
              let buffer = Self.pcmBuffer(from: samples) else { return }
        request.append(buffer)
    }

    /// End the current draft session. Safe to call with no session open.
    public func endStreamingSegment() {
        streamingBox.current?.endAudio()
        streamingTask?.cancel()
        streamingBox.set(nil)
        streamingTask = nil
    }

    // MARK: - Transcription

    /// Transcribe a batch of 16kHz mono PCM float32 samples.
    /// Publishes interim partial results via `onPartial` as they arrive,
    /// then returns the final `TranscriptionResult` when recognition completes.
    ///
    /// - Parameter samples: Raw audio samples
    /// - Returns: `TranscriptionResult` with text
    public func transcribe(
        _ samples: [Float],
        supersedeActive: Bool = false
    ) async throws -> TranscriptionResult {
        isTranscribing = true
        defer { isTranscribing = false }

        // Streaming windows are disposable: a newer window is more useful than
        // a queued hypothesis from earlier in the same sentence. Finals retain
        // the sequential path so they cannot be overtaken by another final.
        if supersedeActive {
            activeTask?.cancel()
        }
        let previousTask = supersedeActive ? nil : activeTask
        
        let task = Task<TranscriptionResult, Error> {
            if let existing = previousTask {
                // Wait for the previous transcription to finish
                _ = try? await existing.value
            }
            try Task.checkCancellation()
            return try await performTranscription(samples)
        }
        
        activeTask = task
        
        return try await task.value
    }
    
    private func performTranscription(_ samples: [Float]) async throws -> TranscriptionResult {
        guard isLoaded else {
            throw AppError.modelNotFound(name: "AppleSpeechRecognizer not authorized or loaded")
        }
        
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            throw AppError.transcriptionFailed(reason: "SFSpeechRecognizer is not available. Please check internet connection if offline dictation is not supported on this Mac.")
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw AppError.transcriptionFailed(reason: "This language has no on-device dictation model on this Mac. Choose Local Whisper to keep transcription on this Mac.")
        }
        
        guard !samples.isEmpty else {
            return TranscriptionResult(text: "", confidence: 0, isFinal: true)
        }

        let start = Date()

        guard let buffer = Self.pcmBuffer(from: samples) else {
            throw AppError.transcriptionFailed(reason: "Failed to create AVAudioPCMBuffer")
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        // ── Enable streaming partials for real-time word-by-word display ──
        // Each interim hypothesis is forwarded via onPartial to STTService,
        // allowing the user to see words as Apple Speech processes them.
        request.shouldReportPartialResults = true

        // Apple Dictation is only offered as an on-device engine (Local Privacy,
        // or the on-device draft lane), so audio must never go to Apple's
        // servers. A locale with no local model is refused above instead.
        request.requiresOnDeviceRecognition = true

        request.append(buffer)
        request.endAudio()
        
        // Capture the partial callback and language now (on actor) to avoid
        // re-accessing self from the non-isolated recognition callback closure.
        let capturedOnPartial = self.onPartial
        let language = self.configuredLanguageCode

        return try await withCheckedThrowingContinuation { continuation in
            let wrapper = ContinuationWrapper(continuation)
            var hasResumed = false
            var latestPartialText = ""
            
            recognizer.recognitionTask(with: request) { result, error in
                if let error = error {
                    guard !hasResumed else { return }
                    // Apple's recognizer often throws an error if it detects only silence or no speech.
                    // We catch "No speech detected" type errors and return an empty result instead of throwing.
                    let nsError = error as NSError
                    if nsError.domain == "kAFAssistantErrorDomain" || nsError.domain == "SiriSpeechErrorDomain" {
                        let elapsed = Int(Date().timeIntervalSince(start) * 1000)
                        let text = Self.resolvedFinalText(
                            finalText: "",
                            latestPartialText: latestPartialText
                        )
                        hasResumed = true
                        wrapper.resume(returning: TranscriptionResult(
                            text: text,
                            confidence: text.isEmpty ? 0 : 0.80,
                            detectedLanguage: language,
                            isFinal: true,
                            latencyMs: elapsed
                        ))
                    } else {
                        hasResumed = true
                        wrapper.resume(throwing: AppError.transcriptionFailed(reason: error.localizedDescription))
                    }
                    return
                }
                
                guard let result = result else { return }
                
                // ── Stream partial results to UI in real-time ────────────────
                // Every interim hypothesis from Apple Speech is published
                // immediately so the user sees words appear word-by-word.
                if !result.isFinal, let onPartial = capturedOnPartial {
                    let partialText = result.bestTranscription.formattedString
                    if !partialText.isEmpty {
                        latestPartialText = partialText
                        onPartial(partialText)
                    }
                }
                
                // Once it's final, return the result
                if result.isFinal {
                    guard !hasResumed else { return }
                    hasResumed = true
                    let elapsed = Int(Date().timeIntervalSince(start) * 1000)
                    
                    // Apple doesn't provide easy logprobs, so simulate high confidence for Apple dictation
                    // unless the string is empty
                    let text = Self.resolvedFinalText(
                        finalText: result.bestTranscription.formattedString,
                        latestPartialText: latestPartialText
                    )
                    let confidence: Float = text.isEmpty ? 0.0 : 0.95
                    
                    wrapper.resume(returning: TranscriptionResult(
                        text: text,
                        confidence: confidence,
                        detectedLanguage: "en",
                        isFinal: true,
                        latencyMs: elapsed
                    ))
                }
            }
        }
    }
    
    // MARK: - Audio Conversion

    /// 16kHz mono Float32 samples → AVAudioPCMBuffer. Shared by the batch path
    /// and the continuous draft session so both feed the recognizer identically.
    private static func pcmBuffer(from samples: [Float]) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty else { return nil }

        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16000,
            channels: 1,
            interleaved: false
        )!

        let frameCount = AVAudioFrameCount(samples.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return nil }
        buffer.frameLength = frameCount

        if let channelData = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { srcPtr in
                if let baseAddress = srcPtr.baseAddress {
                    channelData.update(from: baseAddress, count: samples.count)
                }
            }
        }

        return buffer
    }

    // MARK: - Model Management

    public func unload() {
        isLoaded = false
        onPartial = nil
        AppLogger.stt.info("AppleSpeechEngine unloaded")
    }
}
