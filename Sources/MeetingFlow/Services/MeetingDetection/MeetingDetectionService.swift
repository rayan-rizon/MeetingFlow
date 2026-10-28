import AppKit
import Combine
import CoreAudio
@preconcurrency import MeetingFlowCore
import SwiftUI

/// Notices a call starting (Zoom, Teams, Webex, Meet in a browser) and offers
/// to start Meeting Flow, and while a meeting runs, closes the microphone
/// lane whenever the user is muted in the call.
///
/// Event-driven while idle: it samples only while some process holds the
/// microphone, which Core Audio announces, so an idle Mac is never polled.
@MainActor
final class MeetingDetectionService: ObservableObject {
    static let shared = MeetingDetectionService()

    /// Settings › Audio: "Ask to start when a call begins".
    static let autoDetectKey = "autoDetectMeetings"
    /// Settings › Audio: "Pause my mic while I'm muted".
    static let muteAwareKey = "pauseMicWhenMuted"

    @Published private(set) var detection: DetectedMeeting?
    @Published private(set) var callMuteState: CallMuteState = .unknown

    private let policy = MeetingPromptPolicy(timing: defaultMeetingPromptTiming())
    private let gate = MicMuteGate(timing: defaultMicMuteGateTiming())
    private var detectTask: Task<Void, Never>?
    private var muteTask: Task<Void, Never>?
    private var inputListener: AudioObjectPropertyListenerBlock?
    private var listenedDevice: AudioDeviceID?
    private var cancellables: Set<AnyCancellable> = []
    private var started = false
    private var watchesDefaultDevice = false

    private var autoDetectEnabled: Bool { UserDefaults.standard.object(forKey: Self.autoDetectKey) as? Bool ?? true }
    private var muteAwareEnabled: Bool { UserDefaults.standard.object(forKey: Self.muteAwareKey) as? Bool ?? true }

    func start() {
        guard !started else { return }
        started = true
        bindInputDevice()
        STTService.shared.$isListening
            .removeDuplicates()
            .sink { [weak self] listening in
                Task { @MainActor in self?.listeningChanged(listening) }
            }
            .store(in: &cancellables)
        wake()
    }

    // MARK: Detection loop

    /// Sample while the microphone is busy somewhere; stop when it goes quiet.
    func wake() {
        // During a meeting our own capture keeps the microphone busy; there is
        // nothing to offer then, and the mute loop has the job.
        guard autoDetectEnabled, !STTService.shared.isListening else { return }
        guard detectTask == nil else { return }
        detectTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let busy = await self.tick()
                if !busy { break }
                try? await Task.sleep(for: .seconds(2))
            }
            self?.detectTask = nil
        }
    }

    /// One sample. Returns whether to keep sampling.
    private func tick(now: Date = Date()) async -> Bool {
        let signals = await Task.detached(priority: .utility) { MeetingSignalSampler.sample() }.value
        let found = classifyMeetingSignals(signals: signals)
        detection = found
        let decision = policy.observe(
            detection: found,
            nowMs: UInt64(now.timeIntervalSince1970 * 1000),
            meetingFlowActive: STTService.shared.isListening,
            enabled: autoDetectEnabled
        )
        apply(decision)
        // Keep sampling until the call (or the microphone use) is over and
        // any prompt is down.
        guard !STTService.shared.isListening else { return false }
        return signals.micInUse || MeetingDetectedPrompt.isShowing
    }

    private func apply(_ decision: MeetingPromptDecision) {
        switch decision {
        case .keep: break
        case .hide: MeetingDetectedPrompt.dismiss()
        case .show(let meeting):
            AppLogger.app.info("Call detected: \(meeting.displayName, privacy: .public) (\(meeting.evidence, privacy: .public))")
            MeetingDetectedPrompt.show(meeting: meeting, onStart: { [weak self] in
                self?.policy.answered()
                MeetingDetectedPrompt.dismiss()
                NotificationCenter.default.post(name: .startMeetingRequested, object: nil)
            }, onDismiss: { [weak self] in
                self?.policy.answered()
                MeetingDetectedPrompt.dismiss()
            })
        }
    }

    private func bindInputDevice() {
        guard let device = MeetingSignalSampler.defaultInputDevice(), device != listenedDevice else { return }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        if let old = listenedDevice, let listener = inputListener {
            AudioObjectRemovePropertyListenerBlock(old, &address, DispatchQueue.main, listener)
        }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.wake() }
        }
        AudioObjectAddPropertyListenerBlock(device, &address, DispatchQueue.main, listener)
        inputListener = listener
        listenedDevice = device
        // The default device can change (a headset plugged in): follow it.
        guard !watchesDefaultDevice else { return }
        watchesDefaultDevice = true
        var defaultAddress = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                        mScope: kAudioObjectPropertyScopeGlobal,
                                                        mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultAddress, DispatchQueue.main) { [weak self] _, _ in
            Task { @MainActor in
                self?.bindInputDevice()
                self?.wake()
            }
        }
    }

    // MARK: Mute-aware microphone

    private func listeningChanged(_ listening: Bool) {
        muteTask?.cancel()
        muteTask = nil
        gate.reset()
        callMuteState = .unknown
        if listening {
            MeetingDetectedPrompt.dismiss()
            muteTask = Task { [weak self] in
                while !Task.isCancelled {
                    await self?.muteTick()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        } else {
            STTService.shared.setMicrophoneMutedInCall(false)
            wake()
        }
    }

    private func muteTick(now: Date = Date()) async {
        let stt = STTService.shared
        guard muteAwareEnabled else {
            stt.setMicrophoneMutedInCall(false)
            return
        }
        let labels = await Task.detached(priority: .utility) { CallMuteReader.labels() }.value
        let state = resolveCallMuteState(labels: labels)
        callMuteState = state
        let pause = gate.observe(
            callState: state,
            systemMuted: MicrophoneMuteMonitor.shared.isMuted,
            speakerLaneRunning: stt.isSystemAudioServiceRunning,
            nowMs: UInt64(now.timeIntervalSince1970 * 1000)
        )
        stt.setMicrophoneMutedInCall(pause, now: now)
    }

    #if DEBUG
    /// `meetingflow://debug/detect-prompt?app=zoom` — show the prompt as a real detection would.
    func debugShowPrompt(platform: MeetingPlatform) {
        let meeting = DetectedMeeting(platform: platform, surface: platform == .googleMeet ? .browser : .desktopApp,
                                      confidence: .high, displayName: Self.debugName(platform), evidence: "debug")
        apply(.show(meeting: meeting))
    }

    private static func debugName(_ platform: MeetingPlatform) -> String {
        switch platform {
        case .zoom: "Zoom"
        case .microsoftTeams: "Microsoft Teams"
        case .webex: "Webex"
        case .googleMeet: "Google Meet"
        case .slack: "Slack huddle"
        }
    }

    /// `meetingflow://debug/call-mute?state=muted|unmuted|unknown` — feed the
    /// gate as if the call app reported it, bypassing Accessibility.
    func debugReportCallMute(_ state: CallMuteState) {
        muteTask?.cancel()
        muteTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let now = Date()
                callMuteState = state
                let pause = gate.observe(callState: state, systemMuted: false,
                                         speakerLaneRunning: STTService.shared.isSystemAudioServiceRunning,
                                         nowMs: UInt64(now.timeIntervalSince1970 * 1000))
                STTService.shared.setMicrophoneMutedInCall(pause, now: now)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// The signals and verdict right now, for `/debug/detect-sample`.
    func debugSampleDescription() async -> String {
        let signals = await Task.detached { MeetingSignalSampler.sample() }.value
        let found = classifyMeetingSignals(signals: signals)
        let labels = await Task.detached { CallMuteReader.labels() }.value
        return "mic=\(signals.micProcesses) inUse=\(signals.micInUse) titled=\(signals.windows.filter { !$0.title.isEmpty }.count)/\(signals.windows.count) "
            + "detected=\(found.map { "\($0.displayName) \($0.confidence) (\($0.evidence))" } ?? "none") "
            + "ax=\(CallMuteReader.isTrusted) labels=\(labels) mute=\(resolveCallMuteState(labels: labels))"
    }
    #endif
}
