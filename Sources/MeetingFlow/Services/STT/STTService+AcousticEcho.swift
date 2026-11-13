import Combine
import Foundation

extension STTService {
    /// Audio processing stays before VAD and every local/cloud provider.
    func subscribeToCaptureSources() {
        // Subscribe to microphone audio
        EventBus.shared.subscribeToAudioChunks { [weak self] chunk in
            guard let self else { return }
            // RMS *and* voice-activity detection stay off the main thread. This
            // queue is serial and per-source, which is the only ordering the
            // stateful detector needs; running it here means the decision
            // reflects capture time rather than post-queueing time, and the
            // main actor is handed a result instead of a workload.
            // The room-echo judge reads the raw mic: once echo is cancelled
            // the processed level no longer follows the speaker, and it would
            // call the room "headphones". Everything after the judge (VAD,
            // drafts, recognizers) gets the processed samples.
            let rawRMS = STTService.computeRMS(.init(samples: chunk.samples))
            let processed = self.acousticEcho.capture(chunk)
            let precomputedRMS = processed.echoProcessed
                ? STTService.computeRMS(.init(samples: processed.samples)) : rawRMS
            let decision = self.vads.microphone.process(processed)
            DispatchQueue.main.async { [weak self] in
                self?.handleAudioChunk(
                    processed,
                    precomputedRMS: precomputedRMS,
                    attributionRMS: rawRMS,
                    decision: decision,
                    source: .microphone
                )
            }
        }
        .store(in: &cancellables)

        // Subscribe to system audio (interviewer via ScreenCaptureKit)
        EventBus.shared.subscribeToSystemAudioChunks { [weak self] chunk in
            guard let self else { return }
            // System chunks use an independent serial source queue, so mic work
            // cannot delay them while each source remains strictly ordered.
            // RMS and detection both run here, off the @MainActor thread.
            if !chunk.echoReferenceProvided { self.acousticEcho.render(chunk) }
            let precomputedRMS = STTService.computeRMS(.init(samples: chunk.samples))
            let decision = self.vads.systemAudio.process(chunk)
            DispatchQueue.main.async { [weak self] in
                self?.handleAudioChunk(
                    chunk,
                    precomputedRMS: precomputedRMS,
                    decision: decision,
                    source: .systemAudio
                )
            }
        }
        .store(in: &cancellables)

    }
}
