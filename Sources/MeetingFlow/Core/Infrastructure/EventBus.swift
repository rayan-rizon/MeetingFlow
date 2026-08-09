import Combine
import Foundation

// MARK: - App Events

/// All typed events flowing through the application's internal event bus.
public enum AppEvent: Sendable {
    // Audio pipeline
    case audioChunkReady(AudioChunk)
    case systemAudioChunkReady(AudioChunk)
    case speechStarted
    case speechEnded(duration: Double)
    case audioPitchReady(pitch: Float)
    case audioLevel(rms: Float)

    // STT
    case transcriptionPartial(String, confidence: Float, speaker: SpeakerLabel)
    case transcriptionFinal(ConversationTurn)

    // AI
    case responseGenerationStarted(responseId: UUID)
    case responseToken(token: String, responseId: UUID)
    case responseComplete(AIResponse)

    // Errors
    case errorOccurred(AppError)
    case networkStatusChanged(isOnline: Bool)

    // UI
    case overlayToggleRequested
    case overlayShowRequested
    case overlayHideRequested
    case settingsOpenRequested(tab: String? = nil)
    case newSessionRequested

    // System
    case screenShareBegan
    case screenShareEnded
    case appWillTerminate

    // Performance (Phase 4)
    case prefetchStarted(questionKey: String)
    case prefetchCompleted(questionKey: String, hit: Bool)
    case memoryPressureChanged(level: MemoryPressureLevel)
    case networkQualityChanged(tier: NetworkQualityTier)

    // Audio Visualizer
    case systemAudioLevel(rms: Float)

    // Screen Capture & Code Analysis
    case screenCaptureRequested
    case screenContextUpdated(context: String)
    case codeAnalysisComplete(containsCode: Bool)

    // Subscription
    case usageWarning(percent: Double)

    // Meeting Report
    case meetingReportReady(MeetingReport)
}

// MARK: - EventBus

/// A thread-safe, typed publish-subscribe event bus for decoupled module communication.
/// Uses `PassthroughSubject` internally and routes events on appropriate queues.
///
/// Thread safety rationale for `@unchecked Sendable`:
/// - `subject` (`PassthroughSubject`) is documented as thread-safe for `send()`.
/// - `cancellables` is only mutated from `subscribe` calls which are always called
///   during setup (single-threaded init). The set is append-only after initialization.
/// - The singleton pattern ensures a single instance.
public final class EventBus: @unchecked Sendable {

    // MARK: - Singleton

    public static let shared = EventBus()
    private init() {}

    // MARK: - Internal Subject

    private let subject = PassthroughSubject<AppEvent, Never>()
    private let microphoneAudioQueue = DispatchQueue(
        label: "com.meetingflow.eventbus.microphone-audio",
        qos: .userInteractive
    )
    private let systemAudioQueue = DispatchQueue(
        label: "com.meetingflow.eventbus.system-audio",
        qos: .userInteractive
    )

    // MARK: - Publish

    /// Publish an event to all subscribers.
    /// Thread-safe; can be called from any thread or actor.
    /// Subscribers choose their own delivery queue via `.receive(on:)`.
    public func publish(_ event: AppEvent) {
        subject.send(event)
    }

    // MARK: - Subscribe

    /// Subscribe to all events matching a filter closure.
    /// - Parameters:
    ///   - queue: The dispatch queue on which the handler is called. Default: `.main`.
    ///   - filter: Optional filter predicate (return `true` to receive the event).
    ///   - handler: Called for each matching event.
    /// - Returns: A `Cancellable` — retain it or the subscription is immediately cancelled.
    @discardableResult
    public func subscribe(
        on queue: DispatchQueue = .main,
        filter: ((AppEvent) -> Bool)? = nil,
        handler: @escaping @Sendable (AppEvent) -> Void
    ) -> AnyCancellable {
        subject
            .receive(on: queue)
            .filter { filter?($0) ?? true }
            .sink(receiveValue: handler)
    }

    /// Subscribe to an audio-chunk events specifically (routed to background queue).
    @discardableResult
    public func subscribeToAudioChunks(
        handler: @escaping @Sendable (AudioChunk) -> Void
    ) -> AnyCancellable {
        subject
            .receive(on: microphoneAudioQueue)
            .compactMap { event -> AudioChunk? in
                if case .audioChunkReady(let chunk) = event { return chunk }
                return nil
            }
            .sink(receiveValue: handler)
    }

    /// Subscribe to system audio chunk events specifically (routed to background queue).
    @discardableResult
    public func subscribeToSystemAudioChunks(
        handler: @escaping @Sendable (AudioChunk) -> Void
    ) -> AnyCancellable {
        subject
            .receive(on: systemAudioQueue)
            .compactMap { event -> AudioChunk? in
                if case .systemAudioChunkReady(let chunk) = event { return chunk }
                return nil
            }
            .sink(receiveValue: handler)
    }

    /// Subscribe to final transcription results specifically.
    @discardableResult
    public func subscribeToTranscriptions(
        handler: @escaping @Sendable (ConversationTurn) -> Void
    ) -> AnyCancellable {
        subscribe { event in
            if case .transcriptionFinal(let turn) = event { handler(turn) }
        }
    }

    /// Subscribe to streaming response tokens.
    @discardableResult
    public func subscribeToResponseTokens(
        handler: @escaping @Sendable (String, UUID) -> Void
    ) -> AnyCancellable {
        subject
            .receive(on: DispatchQueue.main)
            .compactMap { event -> (String, UUID)? in
                if case .responseToken(let token, let id) = event { return (token, id) }
                return nil
            }
            .sink(receiveValue: handler)
    }
}
