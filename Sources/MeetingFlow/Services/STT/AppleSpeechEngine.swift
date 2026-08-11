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
    
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var activeTask: Task<TranscriptionResult, Error>?
    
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
    
    private class ContinuationWrapper<T, E: Error> {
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

    // MARK: - Setup

    /// Request permissions and prepare the engine.
    public func loadModel() async throws {
        let status = SFSpeechRecognizer.authorizationStatus()
        
        switch status {
        case .authorized:
            self.isLoaded = true
            AppLogger.stt.info("AppleSpeechEngine loaded (authorized)")
        case .notDetermined:
            let granted = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { authStatus in
                    continuation.resume(returning: authStatus == .authorized)
                }
            }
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
        
        guard !samples.isEmpty else {
            return TranscriptionResult(text: "", confidence: 0, isFinal: true)
        }

        let start = Date()
        
        // Convert Float32 array (16kHz mono) to AVAudioPCMBuffer
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                   sampleRate: 16000,
                                   channels: 1,
                                   interleaved: false)!
        
        let frameCount = AVAudioFrameCount(samples.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            throw AppError.transcriptionFailed(reason: "Failed to create AVAudioPCMBuffer")
        }
        
        buffer.frameLength = frameCount
        
        // Copy the samples into the buffer
        if let channelData = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { srcPtr in
                if let baseAddress = srcPtr.baseAddress {
                    channelData.update(from: baseAddress, count: samples.count)
                }
            }
        }
        
        let request = SFSpeechAudioBufferRecognitionRequest()
        // ── Enable streaming partials for real-time word-by-word display ──
        // Each interim hypothesis is forwarded via onPartial to STTService,
        // allowing the user to see words as Apple Speech processes them.
        request.shouldReportPartialResults = true
        
        // Enable on-device recognition (Apple Silicon) — avoids sending audio to Apple servers
        // and dramatically reduces latency (no network round-trip for partials).
        if #available(macOS 13, *) {
            request.requiresOnDeviceRecognition = true
        }

        request.append(buffer)
        request.endAudio()
        
        // Capture the partial callback now (on actor) to avoid re-accessing self
        // from the non-isolated recognition callback closure.
        let capturedOnPartial = self.onPartial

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
                            detectedLanguage: "en",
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
    
    // MARK: - Model Management
    
    public func unload() {
        isLoaded = false
        onPartial = nil
        AppLogger.stt.info("AppleSpeechEngine unloaded")
    }
}
