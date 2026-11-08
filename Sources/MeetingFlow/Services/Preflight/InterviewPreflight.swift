import AVFoundation
import Foundation
import Combine
import Speech

// MARK: - Interview preflight

/// Plain-language states used by the start surface. A limited check explains
/// what will be unavailable without preventing the user from starting.
public enum InterviewPreflightState: String, Equatable, Sendable {
    case ready
    /// The answer is not known yet (the account is still loading). Neutral: it neither
    /// warns nor blocks, and it is replaced as soon as the real value arrives.
    case checking
    case limited
    case needsAttention

    public var label: String {
        switch self {
        case .ready: return "Ready"
        case .checking: return "Checking"
        case .limited: return "Limited"
        case .needsAttention: return "Needs attention"
        }
    }
}

public struct InterviewPreflightCheck: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let icon: String
    public let state: InterviewPreflightState
}

public struct InterviewPreflightSnapshot: Equatable, Sendable {
    public let checks: [InterviewPreflightCheck]

    public var overallState: InterviewPreflightState {
        if checks.contains(where: { $0.state == .needsAttention }) { return .needsAttention }
        if checks.contains(where: { $0.state == .limited }) { return .limited }
        return .ready
    }

    public var statusLabel: String {
        switch overallState {
        case .ready, .checking: return "Ready for meeting"
        case .limited: return "Ready with limitations"
        case .needsAttention: return "Needs attention before you start"
        }
    }
}

public enum InterviewMicrophonePermission: String, Equatable, Sendable {
    case authorized
    case notDetermined
    case denied
}

public enum InterviewSpeechPermission: String, Equatable, Sendable {
    case authorized
    case notDetermined
    case denied
}

public struct InterviewPreflightInputs: Equatable, Sendable {
    public let microphone: InterviewMicrophonePermission
    public let screenRecordingGranted: Bool
    public let transcriptionEngine: TranscriptionEngine
    public let transcriptionReady: Bool
    public let transcriptionDetail: String?
    public let transcriptionLoading: Bool
    public let speechPermission: InterviewSpeechPermission
    public let networkOnline: Bool
    public let networkLatencyMs: Int
    public let aiReady: Bool
    /// Signed in, but plan and usage have not loaded yet.
    public let aiChecking: Bool

    public init(
        microphone: InterviewMicrophonePermission,
        screenRecordingGranted: Bool,
        transcriptionEngine: TranscriptionEngine,
        transcriptionReady: Bool,
        transcriptionDetail: String? = nil,
        transcriptionLoading: Bool = false,
        speechPermission: InterviewSpeechPermission = .authorized,
        networkOnline: Bool,
        networkLatencyMs: Int = 0,
        aiReady: Bool,
        aiChecking: Bool = false
    ) {
        self.microphone = microphone
        self.screenRecordingGranted = screenRecordingGranted
        self.transcriptionEngine = transcriptionEngine
        self.transcriptionReady = transcriptionReady
        self.transcriptionDetail = transcriptionDetail
        self.transcriptionLoading = transcriptionLoading
        self.speechPermission = speechPermission
        self.networkOnline = networkOnline
        self.networkLatencyMs = networkLatencyMs
        self.aiReady = aiReady
        self.aiChecking = aiChecking
    }
}

public enum InterviewPreflightEngine {
    public static func snapshot(for inputs: InterviewPreflightInputs) -> InterviewPreflightSnapshot {
        var checks: [InterviewPreflightCheck] = []

        switch inputs.microphone {
        case .authorized:
            checks.append(check("microphone", "Microphone", "Permission granted", "mic.fill", .ready))
        case .notDetermined:
            checks.append(check("microphone", "Microphone", "Permission will be requested when you start", "mic", .limited))
        case .denied:
            checks.append(check("microphone", "Microphone", "Allow access in System Settings", "mic.slash", .needsAttention))
        }

        if inputs.screenRecordingGranted {
            checks.append(check("interview-audio", "Speaker audio", "System audio can be captured", "speaker.wave.2.fill", .ready))
        } else {
            checks.append(check("interview-audio", "Speaker audio", "Allow Screen Recording to hear the other speaker", "speaker.slash", .needsAttention))
        }

        switch inputs.transcriptionEngine {
        case .whisper:
            let state: InterviewPreflightState = inputs.transcriptionReady ? .ready : .limited
            checks.append(check(
                "transcription",
                "Transcription",
                inputs.transcriptionReady ? "On-device model ready · uses no credits" : (inputs.transcriptionDetail ?? (inputs.transcriptionLoading ? "On-device model is loading" : RecoveryError.modelUnavailable.localizedDescription)),
                "waveform.and.mic",
                state
            ))
        case .appleDictation:
            let state: InterviewPreflightState
            let detail: String
            switch inputs.speechPermission {
            case .authorized:
                state = .ready
                detail = "Apple Dictation ready · uses no credits"
            case .notDetermined:
                state = .limited
                detail = "Permission will be requested when you start"
            case .denied:
                state = .needsAttention
                detail = "Allow Speech Recognition in System Settings"
            }
            checks.append(check("transcription", "Transcription", detail, "waveform.and.mic", state))
        case .nova3, .deepgramFlux, .soniox, .assemblyAI, .assemblyAIEnglish:
            let detail = inputs.networkOnline
                ? "Live cloud captions · uses credits"
                : "Waiting for an internet connection"
            checks.append(check(
                "transcription",
                "Transcription",
                detail,
                "waveform.and.mic",
                inputs.networkOnline ? .ready : .needsAttention
            ))
        }

        if inputs.networkOnline {
            let detail: String
            let state: InterviewPreflightState
            if inputs.networkLatencyMs > 0 {
                detail = "Online · \(inputs.networkLatencyMs) ms"
                state = inputs.networkLatencyMs >= 300 ? .limited : .ready
            } else {
                // Not having measured latency yet is the app's own outstanding
                // work, not a limitation of the user's setup. Reporting it as
                // `.limited` escalated the whole panel to "Ready with
                // limitations" behind an orange warning icon on every launch
                // before the first measurement — a false alarm on the last
                // screen someone sees before walking into an interview. Online
                // is everything this check can honestly assert, so it says that.
                detail = "Online"
                state = .ready
            }
            checks.append(check("network", "Internet", detail, "wifi", state))
        } else {
            checks.append(check("network", "Internet", "Reconnect before using AI responses", "wifi.slash", .needsAttention))
        }

        // Plan and usage load after launch. Until they do, "no credits" is a guess, so
        // it says it is checking instead of warning someone who has credits.
        if inputs.aiChecking && !inputs.aiReady {
            checks.append(check("ai-response", "AI access", "Checking your account and credits…", "sparkles", .checking))
        } else {
            checks.append(check(
                "ai-response",
                "AI access",
                inputs.aiReady
                    ? "Account and credits ready · model checked when needed"
                    : "Answers may not arrive — sign in or add credits",
                "sparkles",
                inputs.aiReady ? .ready : .limited
            ))
        }

        return InterviewPreflightSnapshot(checks: checks)
    }

    private static func check(
        _ id: String,
        _ title: String,
        _ detail: String,
        _ icon: String,
        _ state: InterviewPreflightState
    ) -> InterviewPreflightCheck {
        InterviewPreflightCheck(id: id, title: title, detail: detail, icon: icon, state: state)
    }
}

/// Runtime adapter for the preflight surface. It only reads local permission,
/// connectivity, and already-loaded service state. `refresh()` never opens an
/// audio stream, sends a health request, or spends credits.
@MainActor
public final class InterviewPreflightService: ObservableObject {
    public static let shared = InterviewPreflightService()

    @Published public private(set) var snapshot: InterviewPreflightSnapshot

    private var subscriptionObserver: AnyCancellable?

    private init() {
        snapshot = InterviewPreflightEngine.snapshot(for: Self.currentInputs())
        // The first check after launch ran before the account's plan and usage
        // had loaded, so it called AI access "Limited" for someone with
        // credits, and only a second open showed the truth. Follow the
        // subscription so the row corrects itself the moment it loads.
        subscriptionObserver = SubscriptionService.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
    }

    public func refresh() {
        snapshot = InterviewPreflightEngine.snapshot(for: Self.currentInputs())
    }

    private static func currentInputs() -> InterviewPreflightInputs {
        let microphone: InterviewMicrophonePermission
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: microphone = .authorized
        case .notDetermined: microphone = .notDetermined
        case .denied, .restricted: microphone = .denied
        @unknown default: microphone = .denied
        }

        let engineRaw = UserDefaults.standard.string(forKey: "transcriptionEngine") ?? TranscriptionEngine.whisper.rawValue
        let engine = TranscriptionEngine(rawValue: engineRaw) ?? .whisper
        let speechPermission: InterviewSpeechPermission
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: speechPermission = .authorized
        case .notDetermined: speechPermission = .notDetermined
        case .denied, .restricted: speechPermission = .denied
        @unknown default: speechPermission = .denied
        }

        let monitor = NetworkMonitorService.shared.currentSnapshot()
        let isScreenRecordingGranted = SystemAudioStatus.hasScreenRecordingPermission()
        let aiReady = ResponseManager.shared.isOnline && SubscriptionService.shared.canStartBillableRequest

        return InterviewPreflightInputs(
            microphone: microphone,
            screenRecordingGranted: isScreenRecordingGranted,
            transcriptionEngine: engine,
            transcriptionReady: engine == .whisper ? WhisperState.shared.isModelReady : true,
            transcriptionDetail: WhisperState.shared.failureMessage,
            transcriptionLoading: WhisperState.shared.isDownloading,
            speechPermission: speechPermission,
            networkOnline: monitor.isOnline,
            networkLatencyMs: monitor.lastLatencyMs,
            aiReady: aiReady,
            aiChecking: SupabaseService.shared.isAuthenticated
                && (!SubscriptionService.shared.hasLoadedInitialData || SubscriptionService.shared.isLoading)
        )
    }
}
