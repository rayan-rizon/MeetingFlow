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
    /// Serialize sends from audio, ScreenCaptureKit, network, and UI queues.
    private let publicationLock = NSLock()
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
        publicationLock.lock()
        defer { publicationLock.unlock() }
        subject.send(event)
    }

    // MARK: - Subscribe

    /// Subscribe to all events matching a filter closure.
    /// - Parameters:
    ///   - queue: The dispatch queue on which the handler is called. Default: `.main`.
    ///   - filter: Optional filter predicate (return `true` to receive the event).
    ///   - handler: Called for each matching event.
    /// - Returns: A `Cancellable` — retain it or the subscription is immediately cancelled.
    /// The filter runs **before** the queue hop, on the publishing thread.
    ///
    /// It used to run after, which meant every subscriber marshalled every event
    /// to its queue — almost always `.main` — and only then decided it did not
    /// want it. The audio pipeline publishes roughly 16 events a second, five of
    /// them carrying a 4800-sample array, and nine subscribers each paid that
    /// cost: ~150 main-queue dispatches per second, most of them immediately
    /// discarded, all competing with SwiftUI rendering the overlay.
    ///
    /// That backlog is charged to transcription, because audio chunks reach
    /// `STTService` on the same queue. It made every engine look equally slow —
    /// no transcription model can make up time the audio spent waiting in a
    /// queue. Filtering first means an event a subscriber does not want never
    /// crosses a thread boundary at all.
    ///
    /// Consequence: `filter` is now called on whatever thread published the
    /// event, so it must be pure and thread-safe. It is `@Sendable` to enforce
    /// that at compile time.
    @discardableResult
    public func subscribe(
        on queue: DispatchQueue = .main,
        filter: (@Sendable (AppEvent) -> Bool)? = nil,
        handler: @escaping @Sendable (AppEvent) -> Void
    ) -> AnyCancellable {
        subject
            .filter { filter?($0) ?? true }
            .receive(on: queue)
            .sink(receiveValue: handler)
    }

    /// Subscribe to an audio-chunk events specifically (routed to background queue).
    @discardableResult
    public func subscribeToAudioChunks(
        handler: @escaping @Sendable (AudioChunk) -> Void
    ) -> AnyCancellable {
        // Extract before the hop: otherwise the system-audio stream, the level
        // events and the pitch events all crossed onto this queue only to be
        // discarded, tripling its traffic for no reason.
        subject
            .compactMap { event -> AudioChunk? in
                if case .audioChunkReady(let chunk) = event { return chunk }
                return nil
            }
            .receive(on: microphoneAudioQueue)
            .sink(receiveValue: handler)
    }

    /// Subscribe to system audio chunk events specifically (routed to background queue).
    @discardableResult
    public func subscribeToSystemAudioChunks(
        handler: @escaping @Sendable (AudioChunk) -> Void
    ) -> AnyCancellable {
        subject
            .compactMap { event -> AudioChunk? in
                if case .systemAudioChunkReady(let chunk) = event { return chunk }
                return nil
            }
            .receive(on: systemAudioQueue)
            .sink(receiveValue: handler)
    }

    /// Subscribe to final transcription results specifically.
    @discardableResult
    public func subscribeToTranscriptions(
        handler: @escaping @Sendable (ConversationTurn) -> Void
    ) -> AnyCancellable {
        // Filtered, so the audio streams never reach the main queue here. Without
        // it this subscriber alone marshalled every chunk to main to ignore it.
        subscribe(
            filter: { event in
                if case .transcriptionFinal = event { return true }
                return false
            }
        ) { event in
            if case .transcriptionFinal(let turn) = event { handler(turn) }
        }
    }

    /// Subscribe to streaming response tokens.
    @discardableResult
    public func subscribeToResponseTokens(
        handler: @escaping @Sendable (String, UUID) -> Void
    ) -> AnyCancellable {
        subject
            .compactMap { event -> (String, UUID)? in
                if case .responseToken(let token, let id) = event { return (token, id) }
                return nil
            }
            .receive(on: DispatchQueue.main)
            .sink(receiveValue: handler)
    }
}
