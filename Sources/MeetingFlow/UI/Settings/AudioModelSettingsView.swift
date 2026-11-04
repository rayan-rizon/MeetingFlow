import AVFoundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

public struct AudioModelSettingsView: View {
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    @ObservedObject private var systemAudioStatus = SystemAudioStatus.shared
    @State private var isRetrying = false
    @State private var retrySpin: Double = 0
    @State private var shakeCount = 0
    @State private var retryResult: RetryResult?
    @State private var grantTitle = SystemAudioStatus.grantButtonTitle
    private enum RetryResult { case stillBlocked }
    @ObservedObject private var sttService = STTService.shared
    @StateObject private var whisperState = WhisperState.shared
    @StateObject private var micTest = MicrophoneTestMeter()
    @StateObject private var speakerTest = SpeakerTestMeter()
    @StateObject private var liveMicLevel = LiveLevelMeter()
    @StateObject private var liveSpeakerLevel = LiveLevelMeter()
    @State private var inputDevices: [MicrophoneRouting.Device] = []
    @State private var pickedMicrophone = MicrophoneRouting.pickedUID ?? ""
    /// Bumps when a microphone or the output changes, so the labels follow a
    /// headset connecting while Settings is open.
    @StateObject private var routeObserver = AudioRouteObserver()

    // Transcription & Audio settings
    @AppStorage("transcriptionEngine")    private var transcriptionEngine = TranscriptionEngine.whisper.rawValue
    @AppStorage("transcriptionRoutingMode") private var transcriptionRoutingMode = TranscriptionRoutingMode.smartSaver.rawValue
    @AppStorage("selectedWhisper")        private var selectedWhisper = WhisperModelResolver.resolvedModel().rawValue
    @AppStorage(MicrophoneRouting.avoidBluetoothKey) private var avoidBluetoothMicrophone = true
    @AppStorage(STTService.transcribeMicrophoneKey) private var transcribeMicrophone = true
    @AppStorage(MeetingDetectionService.autoDetectKey) private var autoDetectMeetings = true
    @AppStorage(MeetingDetectionService.muteAwareKey) private var pauseMicWhenMuted = true
    @State private var accessibilityTrusted = CallMuteReader.isTrusted
    @State private var waitingForAccessibility = false
    
    // AI Model settings
    @AppStorage("selectedModel")          private var selectedModel = AppConfig.primaryAIModel.rawValue
    @AppStorage("adaptiveModelSelection") private var adaptiveModelSelection = false

    public init() {}
    
    public var body: some View {
        SettingsPageSections(spacing: 32) {
            ModelRecoveryNotice()
            
            // --- SECTION 1: AUDIO SOURCES ---
            ModernSettingsSection("Audio Sources", icon: "waveform.badge.mic") {
                VStack(alignment: .leading, spacing: 4) {
                    // Microphone row
                    HStack(spacing: 12) {
                        Image(systemName: microphoneGranted ? "mic.fill" : "mic.slash.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(microphoneAccent.gradient)
                            .frame(width: 28, height: 28)
                            .background(microphoneAccent.opacity(0.1))
                            .clipShape(Circle())

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Microphone")
                                .font(.system(size: 13, weight: .semibold))
                            // Which input is in use. A wrong default (a webcam
                            // mic, a disconnected headset) was invisible here.
                            microphonePicker
                        }
                        Spacer()

                        if microphoneGranted {
                            microphoneLevelControl
                        }
                        // Previously hardcoded to "Active" — it now tracks the real
                        // authorization and capture state.
                        statusPill(
                            text: microphoneStatusLabel,
                            color: microphoneAccent,
                            filled: sttService.isListening
                        )
                    }
                    .padding(10)

                    headphonesHint

                    // Some users only want the other side of the meeting on screen.
                    HStack(spacing: 12) {
                        Image(systemName: "text.bubble")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.settingsSecondary)
                            .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Transcribe my voice")
                                .font(.system(size: 13, weight: .medium))
                            Text(transcribeMicrophoneDetail)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.settingsSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Toggle("", isOn: $transcribeMicrophone)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                            .accessibilityLabel("Transcribe my voice")
                            .onChange(of: transcribeMicrophone) { _, _ in
                                sttService.refreshTranscriptionConfiguration()
                            }
                    }
                    .padding(10)

                    settingsSwitchRow(
                        icon: "mic.slash",
                        title: "Pause my mic while I'm muted",
                        detail: pauseMicDetail,
                        isOn: $pauseMicWhenMuted
                    ) {
                        // Zoom, Teams and Webex mute buttons are read through
                        // Accessibility; Mac input mute works without it.
                        if pauseMicWhenMuted && !accessibilityTrusted {
                            Button(waitingForAccessibility ? "Waiting…" : "Allow…") {
                                CallMuteReader.requestAccess()
                                watchForAccessibilityGrant()
                            }
                            .buttonStyle(.pill)
                            .controlSize(.small)
                            .help("Lets Meeting Flow see the mute button in Zoom, Teams and Webex")
                        }
                    }

                    // Opening a Bluetooth headset's mic drops its playback into
                    // call mode, so videos and music cut out during a meeting.
                    HStack(spacing: 12) {
                        Image(systemName: "headphones")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.settingsSecondary)
                            .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Use the Mac mic with Bluetooth headphones")
                                .font(.system(size: 13, weight: .medium))
                            Text("Keeps headphone sound clear during calls.")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.settingsSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Toggle("", isOn: $avoidBluetoothMicrophone)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                            .accessibilityLabel("Use the Mac mic with Bluetooth headphones")
                    }
                    .padding(10)

                    if !microphoneGranted {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.brandOrange)
                                .padding(.top, 1)
                            Text("Microphone access is denied. Meeting Flow cannot hear you until it is enabled in System Settings.")
                                .font(.system(size: 11))
                                .foregroundStyle(.primary.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Button("Open Settings") {
                                #if canImport(AppKit)
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                                    NSWorkspace.shared.open(url)
                                }
                                #endif
                            }
                            .buttonStyle(.pill)
                            .controlSize(.small)
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.brandOrange.opacity(0.08))
                        )
                    }

                    Divider().opacity(0.3).padding(.vertical, 4)

                    // System audio row
                    HStack(spacing: 12) {
                        Image(systemName: systemAudioIconName)
                            .font(.system(size: 14))
                            .foregroundStyle(systemAudioAccent.gradient)
                            .frame(width: 28, height: 28)
                            .background(systemAudioAccent.opacity(0.1))
                            .clipShape(Circle())

                        VStack(alignment: .leading, spacing: 2) {
                            Text("System Audio")
                                .font(.system(size: 13, weight: .semibold))
                            Text("The other side's voice")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.settingsSecondary)
                        }
                        Spacer()

                        // The pill reports what capture is actually doing.
                        speakerLevelControl
                        statusPill(
                            text: systemAudioStatus.shortLabel,
                            color: systemAudioAccent,
                            filled: systemAudioStatus.isActive
                        )
                    }
                    .padding(10)
                    .onAppear { refreshPermissionState() }
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                        refreshPermissionState()
                    }

                    // Inline attention banner — replaces the modal alerts that used
                    // to stack on top of the macOS permission prompt.
                    if let detail = systemAudioStatus.detailMessage {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.brandOrange)
                                .frame(width: 28, height: 28)
                                .background(Color.brandOrange.opacity(0.14), in: Circle())

                            VStack(alignment: .leading, spacing: 10) {
                                Text(detail)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.primary.opacity(0.85))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .lineSpacing(3)

                                HStack(spacing: 8) {
                                    if systemAudioStatus.state == .permissionRequired {
                                        Button {
                                            requestScreenRecordingAccess()
                                        } label: {
                                            Label(grantTitle, systemImage: "checkmark.shield.fill")
                                        }
                                        .buttonStyle(.pillProminent)
                                    }

                                    Button {
                                        retrySystemAudio()
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: retryResult == .stillBlocked ? "xmark.circle" : "arrow.clockwise")
                                                .rotationEffect(.degrees(retrySpin))
                                            Text(retryLabel)
                                                .contentTransition(.opacity)
                                        }
                                    }
                                    .buttonStyle(.pill)
                                    .disabled(isRetrying)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.brandOrange.opacity(0.07))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.brandOrange.opacity(0.22), lineWidth: 1)
                        )
                        .padding(.top, 8)
                        .keyframeAnimator(initialValue: CGFloat(0), trigger: shakeCount) { view, dx in
                            view.offset(x: dx)
                        } keyframes: { _ in
                            KeyframeTrack {
                                CubicKeyframe(-7, duration: 0.06)
                                CubicKeyframe(7, duration: 0.08)
                                CubicKeyframe(-4, duration: 0.07)
                                CubicKeyframe(0, duration: 0.07)
                            }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    // Info text
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.statusInfo.opacity(0.8))
                            .padding(.top, 1)
                        Text("Needs Screen & System Audio Recording permission.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.settingsSecondary)
                            .lineSpacing(2)
                    }
                    .padding(.top, 12)
                    .padding(.horizontal, 4)

                    Divider().opacity(0.3).padding(.vertical, 4)

                    settingsSwitchRow(
                        icon: "video.badge.waveform",
                        title: "Offer to start when a call begins",
                        detail: "Zoom, Teams, Webex or Google Meet.",
                        isOn: $autoDetectMeetings
                    )
                    .onChange(of: autoDetectMeetings) { _, _ in MeetingDetectionService.shared.wake() }
                }
                .animation(.easeInOut(duration: 0.22), value: systemAudioStatus.state)
            }

            // --- SECTION 2: TRANSCRIPTION ENGINE ---
            ModernSettingsSection("Speech Recognition", icon: "ear") {
                VStack(alignment: .leading, spacing: 16) {
                    // The choice here is cost against accuracy against privacy,
                    // so each card leads with its price and shows the other two
                    // as meters that line up across the three.
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(TranscriptionRoutingMode.allCases, id: \.self) { mode in
                                RoutingModeCard(
                                    mode: mode,
                                    creditsPerMinute: meetingCreditsPerMinute(for: mode),
                                    isSelected: mode == activeRoutingMode
                                ) {
                                    transcriptionRoutingMode = mode.rawValue
                                    // Normalize before a quick tab switch can remove this view.
                                    handleRoutingModeChange(mode.rawValue)
                                }
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Transcription routing mode")
                    }

                    if activeRoutingMode == .smartSaver {
                        HStack(spacing: 10) {
                            Label(
                                transcribeMicrophone ? "You: transcribed on this Mac" : "You: not transcribed",
                                systemImage: transcribeMicrophone ? "mic.fill" : "mic.slash.fill"
                            )
                            Spacer()
                            Label("Other side: live cloud captions", systemImage: "cloud.fill")
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.settingsSecondary)
                        .padding(10)
                        .background(Color.secondary.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        settingPickerRow(
                            title: "Engine",
                            description: TranscriptionEngine(rawValue: transcriptionEngine).map(engineSummary)
                        ) {
                            PillPicker(
                                options: availableTranscriptionEngines.map(\.rawValue),
                                selection: $transcriptionEngine,
                                title: { raw in
                                    TranscriptionEngine(rawValue: raw)?.displayName ?? raw
                                },
                                width: 220,
                                accessibilityName: "Speech recognition engine"
                            )
                            .onChange(of: transcriptionEngine) { _, newValue in
                                handleEngineChange(newValue)
                            }
                            .help(TranscriptionEngine(rawValue: transcriptionEngine)?.description ?? "")
                        }
                    }

                    if activeRoutingMode == .localPrivacy &&
                        transcriptionEngine == TranscriptionEngine.whisper.rawValue {
                        Divider().opacity(0.2).padding(.vertical, 0)
                        
                        HStack(alignment: .top, spacing: 16) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Whisper Model")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("On-device processing. Accuracy vs memory.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.settingsSecondary)
                            }
                            // Nudge the label down so it lines up with the picker's text.
                            .padding(.top, 5)

                            Spacer(minLength: 0)

                            VStack(alignment: .trailing, spacing: 8) {
                                PillPicker(
                                    options: WhisperModelSize.allCases.map(\.rawValue),
                                    selection: $selectedWhisper,
                                    title: { raw in
                                        WhisperModelSize(rawValue: raw).map(whisperModelTitle) ?? raw
                                    },
                                    width: 220,
                                    accessibilityName: "On-device model size"
                                )
                                .onChange(of: selectedWhisper) { _, newValue in
                                    handleModelSizeChange(newValue)
                                }

                                if whisperState.isDownloading {
                                    whisperDownloadCard
                                        .frame(width: 220)
                                        .transition(.opacity.combined(with: .move(edge: .top)))
                                } else if whisperState.isModelReady {
                                    HStack(spacing: 5) {
                                        Image(systemName: "checkmark.seal.fill")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.statusSuccess)
                                        Text("On-device · Ready")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.statusSuccess)
                                    }
                                    .transition(.opacity)
                                }
                            }
                        }
                    }
                }
            }
            
            // --- SECTION 3: INTELLIGENCE MODELS ---
            ModernSettingsSection("AI Intelligence", icon: "cpu.fill") {
                VStack(alignment: .leading, spacing: 16) {
                    settingPickerRow(
                        title: "Answer Model",
                        description: "Used for live meeting assistance."
                    ) {
                        PillPicker(
                            options: allModelOptions.map(\.rawValue),
                            selection: selectedModelBinding,
                            title: { raw in
                                guard let model = allModelOptions.first(where: { $0.rawValue == raw })
                                else { return raw }
                                return modelOptionLabel(for: model)
                            },
                            width: 220,
                            accessibilityName: "Answer model",
                            isSelectable: { raw in
                                guard let model = allModelOptions.first(where: { $0.rawValue == raw })
                                else { return true }
                                return isModelSelectable(model)
                            }
                        )
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            modelPill(title: "Speed", value: speedHint(for: activeAIModel), color: .statusInfo)
                            modelPill(title: "Quality", value: qualityHint(for: activeAIModel), color: .statusSuccess)
                        }

                        Text(activeAIModel.useCaseHint)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.9))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    settingPickerRow(
                        title: "Adaptive Routing",
                        description: adaptiveRoutingDescription
                    ) {
                        Toggle("", isOn: $adaptiveModelSelection)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                            .accessibilityLabel("Adaptive routing")
                            .disabled(AdaptiveModelSelector.latencyFallback(for: activeAIModel) == activeAIModel)
                    }
                }
            }
        }
        .onAppear {
            enforceAllowedModelSelection()
        }
        .onDisappear {
            micTest.stop()
            speakerTest.stop()
        }
        .onChange(of: sttService.isListening) { _, listening in
            if listening {
                micTest.stop()
                speakerTest.stop()
            }
        }
        .onChange(of: sttService.micLevel) { _, rms in liveMicLevel.feed(rms: rms) }
        .onChange(of: sttService.systemAudioLevel) { _, rms in liveSpeakerLevel.feed(rms: rms) }
        .animation(.easeOut(duration: 0.18), value: micTest.isRunning)
        .animation(.easeOut(duration: 0.18), value: speakerTest.isRunning)
        .onChange(of: subscriptionService.allowedModels) { _, _ in
            enforceAllowedModelSelection()
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: whisperState.isDownloading)
        .animation(.easeInOut(duration: 0.25), value: whisperState.isModelReady)
    }

    // MARK: - Whisper Download Card

    /// Compact download progress card shown while a Whisper model is fetched/loaded.
    private var whisperDownloadCard: some View {
        let isLoadingPhase = whisperState.downloadProgress >= 1.0
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.brandOrange)
                    .symbolEffect(.pulse, isActive: true)
                Text(isLoadingPhase ? "Loading model…" : "Downloading model")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                if isLoadingPhase {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.6)
                } else {
                    Text("\(Int(whisperState.downloadProgress * 100))%")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.brandOrange)
                }
            }

            ProgressView(value: min(max(whisperState.downloadProgress, 0), 1), total: 1.0)
                .progressViewStyle(.linear)
                .tint(Color.brandOrange)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.brandOrange.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.brandOrange.opacity(0.25), lineWidth: 1)
        )
    }

    // MARK: - Handlers
    
    // MARK: - Shared Row Layout

    /// Standard settings row: title + description on the left, control pinned
    /// to the trailing edge and vertically centered against the title line so
    /// multi-line descriptions don't push the control off-axis.
    @ViewBuilder
    private func settingPickerRow<Control: View>(
        title: String,
        description: String?,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                if let description, !description.isEmpty {
                    Text(description)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.settingsSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            control()
                // First-line alignment: lift the control so its text sits on
                // the title's baseline rather than the block's center.
                .alignmentGuide(.firstTextBaseline) { dimensions in
                    dimensions[VerticalAlignment.firstTextBaseline] - 6
                }
        }
    }

    /// Looks at speaker capture again: starts it when a meeting is running,
    /// otherwise just settles the permission state shown in this row.
    @discardableResult
    private func recheckSystemAudio() -> Task<Void, Never> {
        Task { @MainActor in
            #if canImport(AppKit)
            guard let appDelegate = NSApp.delegate as? AppDelegate else { return }

            // Outside a meeting there is nothing to capture yet, so don't spin up a
            // capture. Resolve permission here instead, while the user is looking
            // at the setting rather than mid-interview.
            guard STTService.shared.isListening else {
                refreshPermissionState()
                return
            }

            await appDelegate.meetingPipeline.startSpeakerCapture()
            #endif
        }
    }

    /// With no switch to read, the row must say whether the permission is there:
    /// "Ready" with the grant missing would be a lie. Also clears the warning the
    /// moment the user comes back from System Settings with the switch flipped.
    private func refreshPermissionState() {
        grantTitle = SystemAudioStatus.grantButtonTitle
        guard !STTService.shared.isListening else { return }
        let granted = SystemAudioStatus.hasScreenRecordingPermission()
        switch systemAudioStatus.state {
        case .idle where !granted, .failed where !granted:
            SystemAudioStatus.shared.setFailure(AppError.audioPermissionDenied)
        case .permissionRequired where granted:
            SystemAudioStatus.shared.setIdle()
        default:
            break
        }
    }

    private var retryLabel: String {
        if isRetrying { return "Checking…" }
        return retryResult == .stillBlocked ? "Still blocked" : "Try Again"
    }

    /// Re-checks capture and makes the outcome visible. The state often stays
    /// `.permissionRequired`, so without this a retry looked like a dead button.
    private func retrySystemAudio() {
        guard !isRetrying else { return }
        isRetrying = true
        retryResult = nil
        withAnimation(.easeInOut(duration: 0.8)) { retrySpin += 360 }
        Task { @MainActor in
            let work = recheckSystemAudio()
            try? await Task.sleep(nanoseconds: 800_000_000)
            await work.value
            isRetrying = false
            if systemAudioStatus.detailMessage != nil {
                retryResult = .stillBlocked
                shakeCount += 1
                try? await Task.sleep(nanoseconds: 1_800_000_000)
            }
            retryResult = nil
        }
    }

    private func requestScreenRecordingAccess() {
        if SystemAudioStatus.requestScreenRecordingPermission() {
            SystemAudioStatus.shared.setIdle()
        } else {
            SystemAudioStatus.shared.setFailure(AppError.audioPermissionDenied)
        }
        // The system prompt is used up after the first press; the button then opens Settings.
        grantTitle = SystemAudioStatus.grantButtonTitle
    }

    // MARK: - Microphone Presentation

    private var microphoneGranted: Bool {
        #if canImport(AVFoundation)
        return AVCaptureDevice.authorizationStatus(for: .audio) != .denied
            && AVCaptureDevice.authorizationStatus(for: .audio) != .restricted
        #else
        return true
        #endif
    }

    private var microphoneStatusLabel: String {
        guard microphoneGranted else { return "Access denied" }
        return sttService.isListening ? "Active" : "Ready"
    }

    /// Green for a source that works, amber for one that needs the user. A
    /// healthy idle source used to be blue while the same "Ready" elsewhere on
    /// the page was green.
    private var microphoneAccent: Color {
        guard microphoneGranted else { return .statusWarning }
        return .statusSuccess
    }

    // MARK: - System Audio Presentation

    /// Orange means "this needs you"; it must not appear on a healthy source.
    ///
    /// `.idle` is the enabled-and-waiting state — its label is literally "Ready"
    /// and `detailMessage` is nil — yet it painted orange, so an enabled,
    /// working speaker source sat in a warning colour directly beneath a
    /// microphone whose identical "Ready" was blue. `.starting` had the same
    /// problem. The rule now matches the microphone and the state machine:
    /// orange exactly when `SystemAudioStatus.detailMessage` has something to
    /// say, green when ready or capturing.
    private var systemAudioAccent: Color {
        switch systemAudioStatus.state {
        case .active:                                 return .statusSuccess
        case .starting:                               return .statusInfo
        case .permissionRequired, .failed, .degraded: return .statusWarning
        case .idle:                                   return .statusSuccess
        }
    }

    /// The grant happens in System Settings, so watch for it for two minutes
    /// after the button is pressed and update the row when it lands.
    private func watchForAccessibilityGrant() {
        waitingForAccessibility = true
        Task { @MainActor in
            for _ in 0..<120 {
                try? await Task.sleep(for: .seconds(1))
                if CallMuteReader.isTrusted { break }
            }
            accessibilityTrusted = CallMuteReader.isTrusted
            waitingForAccessibility = false
        }
    }

    private func settingsSwitchRow(icon: String, title: String, detail: String, isOn: Binding<Bool>) -> some View {
        settingsSwitchRow(icon: icon, title: title, detail: detail, isOn: isOn) { EmptyView() }
    }

    private func settingsSwitchRow<Accessory: View>(
        icon: String, title: String, detail: String, isOn: Binding<Bool>,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(Color.settingsSecondary)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.settingsSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            accessory()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .accessibilityLabel(title)
        }
        .padding(10)
        .onAppear { accessibilityTrusted = CallMuteReader.isTrusted }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityTrusted = CallMuteReader.isTrusted
        }
    }

    private var transcribeMicrophoneDetail: String {
        if transcribeMicrophone { return "Turn off to show only the other side." }
        return "Only the other side is transcribed."
    }

    private var pauseMicDetail: String {
        if accessibilityTrusted { return "Saves credits while you're muted. If unsure, it keeps listening." }
        if waitingForAccessibility { return "Turn on Meeting Flow in System Settings." }
        return "Works with Mac mute. Allow to follow Zoom, Teams and Webex."
    }

    private var systemAudioIconName: String {
        switch systemAudioStatus.state {
        case .permissionRequired, .failed, .degraded: return "speaker.slash.fill"
        default:                           return "speaker.wave.3.fill"
        }
    }

    private func statusPill(text: String, color: Color, filled: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .opacity(filled ? 1 : 0.6)
            Text(text)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(color.opacity(0.1))
        .clipShape(Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status: \(text)")
    }

    private func handleEngineChange(_ engineRaw: String) {
        sttService.refreshTranscriptionConfiguration()
        let requested = WhisperModelSize(rawValue: selectedWhisper) ?? .baseEn
        Task.detached(priority: .userInitiated) {
            let engine = TranscriptionEngine(rawValue: engineRaw) ?? .whisper
            if engine == .whisper {
                try? await WhisperEngine.shared.loadModel(WhisperModelResolver.compatibleModel(requested), retry: true)
            }
            // Ask for Speech Recognition here, where the user just chose an engine that
            // uses it, instead of over their first live meeting.
            if engine == .appleDictation || engine == .nova3 {
                await AppleSpeechEngine.requestAuthorizationIfNeeded()
            }
        }
    }

    private var activeRoutingMode: TranscriptionRoutingMode {
        TranscriptionRoutingMode(rawValue: transcriptionRoutingMode) ?? .smartSaver
    }

    private var availableTranscriptionEngines: [TranscriptionEngine] {
        switch activeRoutingMode {
        case .smartSaver: return []
        case .cloudQuality: return [.soniox, .assemblyAI, .assemblyAIEnglish, .nova3, .deepgramFlux]
        // Apple Dictation is not offered: see `TranscriptionRoutingMode.liveEngine`.
        case .localPrivacy: return [.whisper]
        }
    }

    /// The cloud engine Cloud Quality runs on: the one picked, or Soniox, the
    /// engine it switches to when chosen.
    private var cloudQualityEngine: TranscriptionEngine {
        let engine = TranscriptionEngine(rawValue: transcriptionEngine) ?? .soniox
        return engine.runsOnDevice ? .soniox : engine
    }

    /// Credits per meeting minute, so the three cards compare like with like.
    /// Cloud Quality streams both sides; Smart Saver streams only theirs.
    private func meetingCreditsPerMinute(for mode: TranscriptionRoutingMode) -> Double {
        mode.fixedCreditsPerMinute ?? cloudQualityEngine.creditsPerLaneMinute * 2
    }

    /// "≈4.8 credits/min · Lowest cloud cost" — price per meeting minute, then
    /// what the engine is for.
    private func engineSummary(_ engine: TranscriptionEngine) -> String {
        guard !engine.runsOnDevice else { return "Free · \(engine.strength)" }
        return String(format: "≈%.1f credits/min · %@", engine.creditsPerLaneMinute * 2, engine.strength)
    }

    private func handleRoutingModeChange(_ rawValue: String) {
        defer { sttService.refreshTranscriptionConfiguration() }
        let mode = TranscriptionRoutingMode(rawValue: rawValue) ?? .smartSaver
        switch mode {
        case .smartSaver:
            handleEngineChange(TranscriptionEngine.whisper.rawValue)
        case .cloudQuality:
            if TranscriptionEngine(rawValue: transcriptionEngine)?.runsOnDevice != false {
                transcriptionEngine = TranscriptionEngine.soniox.rawValue
            }
        case .localPrivacy:
            if TranscriptionEngine(rawValue: transcriptionEngine)?.runsOnDevice != true {
                transcriptionEngine = TranscriptionEngine.whisper.rawValue
            }
            handleEngineChange(transcriptionEngine)
        }
    }

    private func handleModelSizeChange(_ sizeRaw: String) {
        Task.detached(priority: .userInitiated) {
            if let size = WhisperModelSize(rawValue: sizeRaw) {
                try? await WhisperEngine.shared.loadModel(WhisperModelResolver.compatibleModel(size), retry: true)
            }
        }
    }

    private var selectedModelBinding: Binding<String> {
        Binding(
            get: { subscriptionService.clampModelRawValue(selectedModel) },
            set: { newValue in
                let clamped = subscriptionService.clampModelRawValue(newValue)
                selectedModel = clamped
                Task {
                    await AdaptiveModelSelector.shared.setUserPreference(subscriptionService.effectiveModel(from: clamped))
                }
            }
        )
    }

    private func enforceAllowedModelSelection() {
        let clamped = subscriptionService.clampModelRawValue(selectedModel)
        if clamped != selectedModel {
            selectedModel = clamped
        }
        Task {
            await AdaptiveModelSelector.shared.setUserPreference(subscriptionService.effectiveModel(from: clamped))
        }
    }

    private var activeAIModel: AIModel {
        subscriptionService.effectiveModel(from: selectedModel)
    }

    private var allModelOptions: [AIModel] {
        AIModel.selectable
    }

    private var adaptiveRoutingDescription: String {
        let fallback = AdaptiveModelSelector.latencyFallback(for: activeAIModel)
        if fallback == activeAIModel {
            return "Provider routing stays automatic."
        }
        return "May switch to \(fallback.displayName) if \(activeAIModel.displayName) stays slow."
    }

    private func isModelSelectable(_ model: AIModel) -> Bool {
        // Before subscription data loads, let the user see/select all options.
        if subscriptionService.currentPlan == nil {
            return true
        }
        return subscriptionService.isModelAllowed(model)
    }

    private func modelOptionLabel(for model: AIModel) -> String {
        if isModelSelectable(model) { return model.displayName }
        return model.isPremium ? "\(model.displayName) (Premium)" : "\(model.displayName) (Locked)"
    }

    private func speedHint(for model: AIModel) -> String {
        switch model {
        case .deepSeekV4Flash, .deepSeekV41Flash: return "Fastest"
        case .gpt6Luna, .claudeHaiku55, .glm53Flash: return "Fast"
        case .claudeSonnet55: return "Steady"
        }
    }

    private func qualityHint(for model: AIModel) -> String {
        switch model {
        case .claudeSonnet55: return "Top"
        case .gpt6Luna, .claudeHaiku55: return "Best"
        case .deepSeekV4Flash, .deepSeekV41Flash, .glm53Flash: return "Strong"
        }
    }

    /// "Balanced · Multilingual (base)": what the choice means first, the
    /// model's own name last for anyone matching it to documentation.
    private func whisperModelTitle(_ size: WhisperModelSize) -> String {
        let language = size.rawValue.hasSuffix(".en") ? "English" : "Multilingual"
        return "\(whisperPerformanceHint(for: size)) · \(language) (\(size.rawValue))"
    }

    @ViewBuilder
    private var microphoneLevelControl: some View {
        if sttService.isListening {
            // A meeting already owns the microphone: show its live level.
            MicrophoneLevelBar(level: liveMicLevel.level)
        } else if micTest.isRunning {
            HStack(spacing: 8) {
                MicrophoneLevelBar(level: micTest.level)
                Text(micTest.heardSpeech ? "Hearing you" : "Say something…")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(micTest.heardSpeech ? Color.statusSuccess : .secondary)
                    .frame(width: 84, alignment: .leading)
            }
            .transition(.opacity)
        } else {
            Button("Test") { micTest.start() }
                .buttonStyle(.pill)
                .controlSize(.small)
                .help("Check the microphone level for a few seconds")
                .accessibilityLabel("Test microphone")
        }
    }

    private var inputAccessibilityValue: String {
        guard let summary = inputSummary else { return "" }
        return summary.recordingInstead == nil ? summary.selected : "\(summary.selected), using the Mac mic"
    }

    private var inputSummary: MicrophoneRouting.InputSummary? {
        _ = routeObserver.revision
        return MicrophoneRouting.liveSummary()
    }

    /// One quiet line under the microphone: what the headphones are doing for
    /// the meeting. Speakers echo the other side into the mic, and no
    /// transcriber can fully tell that echo from the user's voice.
    @ViewBuilder
    private var headphonesHint: some View {
        let connected = { _ = routeObserver.revision; return OutputRouting.defaultOutputIsHeadphones() }()
        HStack(spacing: 6) {
            Image(systemName: "headphones")
                .font(.system(size: 10, weight: .semibold))
            Text(connected ? "Headphones connected" : "Use headphones: speakers echo into your mic")
                .font(.system(size: 11))
        }
        .foregroundStyle(connected ? Color.statusSuccess : Color.settingsSecondary)
        .padding(.leading, 50)
        .padding(.top, -6)
        .padding(.bottom, 2)
        .accessibilityElement(children: .combine)
    }

    /// The device recording, as a compact menu in the Microphone row: the
    /// system default or a picked microphone.
    private var microphonePicker: some View {
        Menu {
            Picker("Microphone", selection: $pickedMicrophone) {
                Text(MicrophoneRouting.defaultInputDevice().map { "System default (\($0.name))" } ?? "System default")
                    .tag("")
                Divider()
                ForEach(inputDevices, id: \.uid) { device in
                    Text(device.name).tag(device.uid)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                MicrophoneMenuLabel(name: inputSummary?.selected ?? "Choose microphone")
                if inputSummary?.recordingInstead != nil {
                    // The headset is selected; the Mac mic is what is recorded
                    // (see `MicrophoneRouting.InputSummary`).
                    Text("using the Mac mic")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.settingsSecondary)
                        .lineLimit(1)
                }
            }
            .id("\(pickedMicrophone)-\(routeObserver.revision)")
        }
        // `.button` + `.plain` draws the label exactly as written; borderless
        // menus restyle it and put the arrow first (see PillPicker).
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose which microphone Meeting Flow records")
        .accessibilityLabel("Microphone")
        .accessibilityValue(inputAccessibilityValue)
        .onAppear { inputDevices = MicrophoneRouting.inputDevices() }
        .onChange(of: routeObserver.revision) { _, _ in inputDevices = MicrophoneRouting.inputDevices() }
        .onChange(of: pickedMicrophone) { _, uid in
            MicrophoneRouting.pickedUID = uid.isEmpty ? nil : uid
            if micTest.isRunning {
                micTest.stop()
                micTest.start()
            }
        }
    }

    @ViewBuilder
    private var speakerLevelControl: some View {
        if sttService.isListening {
            MicrophoneLevelBar(level: liveSpeakerLevel.level, label: "Speaker audio level")
        } else if speakerTest.isRunning {
            HStack(spacing: 8) {
                MicrophoneLevelBar(level: speakerTest.level, label: "Speaker audio level")
                Text("Playing a sound…")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 92, alignment: .leading)
            }
            .transition(.opacity)
        } else {
            HStack(spacing: 8) {
                switch speakerTest.outcome {
                case .heard:
                    Label("Heard it", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.statusSuccess)
                case .silent:
                    Label("Nothing came through", systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(Color.brandOrange)
                        .help("Check the output device and its volume, then test again")
                case .noPermission:
                    Label("Needs permission", systemImage: "lock.fill")
                        .foregroundStyle(Color.brandOrange)
                case .none:
                    EmptyView()
                }
                Button("Test") { speakerTest.start() }
                    .buttonStyle(.pill)
                    .controlSize(.small)
                    .help("Plays a short sound and checks Meeting Flow hears it")
                    .accessibilityLabel("Test speaker audio")
            }
            .font(.system(size: 10.5, weight: .medium))
            .labelStyle(.titleAndIcon)
        }
    }

    private func whisperPerformanceHint(for size: WhisperModelSize) -> String {
        switch size {
        case .tinyEn, .distilSmallEn: return "Lightweight"
        case .baseEn, .base: return "Balanced"
        case .small, .distilLargeV3: return "Higher detail"
        }
    }

    private func modelPill(title: String, value: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.settingsSecondary)
            Text(value)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
    }
}

// MARK: - Engine Cost Disclosure

// MARK: - Routing mode card

/// One transcription mode: its price per meeting minute, who it suits, and its
/// accuracy and privacy as meters that line up across the three cards.
private struct RoutingModeCard: View {
    let mode: TranscriptionRoutingMode
    let creditsPerMinute: Double
    let isSelected: Bool
    let select: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var icon: String {
        switch mode {
        case .smartSaver: return "leaf.fill"
        case .cloudQuality: return "cloud.fill"
        case .localPrivacy: return "lock.laptopcomputer"
        }
    }

    private var recommendedBadge: some View {
        Text("Recommended")
            .font(.system(size: 9.5, weight: .bold, design: .rounded))
            .foregroundStyle(Color.brandOrangeSoft)
            .lineLimit(1)
            .fixedSize()
            .tracking(0.3)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            // Opaque underlay: the badge is centred on the card's border.
            .background(Capsule().fill(Color.brandOrange.opacity(0.16)))
            .background(Capsule().fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(Capsule().strokeBorder(Color.brandOrange.opacity(0.35), lineWidth: 0.6))
    }

    /// The price is the number people compare first, so it is the largest text.
    @ViewBuilder
    private var price: some View {
        if creditsPerMinute > 0 {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(String(format: "%.1f", creditsPerMinute))
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("credits/min")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.settingsSecondary)
            }
        } else {
            Text("Free")
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.statusSuccess)
        }
    }

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.brandOrange : .secondary)
                    Text(mode.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13))
                        .foregroundStyle(isSelected ? Color.brandOrange : Color.secondary.opacity(0.5))
                        .contentTransition(.symbolEffect(.replace))
                }
                VStack(alignment: .leading, spacing: 1) {
                    price
                    Text(mode.bestFor)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.settingsSecondary)
                        .lineLimit(1)
                }
                HStack(spacing: 12) {
                    LevelMeter(label: "Accuracy", level: mode.accuracyLevel, tint: Color.statusInfo)
                    LevelMeter(label: "Privacy", level: mode.privacyLevel, tint: Color.statusSuccess)
                }
            }
            // Extra top inset on every card keeps the title clear of the
            // badge sitting on the border, and the three cards aligned.
            .padding(EdgeInsets(top: 17, leading: 10, bottom: 10, trailing: 10))
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected
                          ? Color.brandOrange.opacity(colorScheme == .dark ? 0.10 : 0.07)
                          : Color.primary.opacity(isHovered ? 0.06 : 0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Color.brandOrange.opacity(0.55) : Color.primary.opacity(0.10),
                                  lineWidth: isSelected ? 1 : 0.6)
            )
            // Centred on the top edge rather than in the title row, where it
            // squeezed "Smart Saver" to "Smart…" at the default window width.
            .overlay(alignment: .topLeading) {
                if mode.isRecommended { recommendedBadge.offset(x: 12, y: -9) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressableCardStyle())
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .animation(.spring(response: 0.3, dampingFraction: 1), value: isSelected)
        .help(mode.description)
        .accessibilityLabel(mode.isRecommended ? "\(mode.displayName), recommended" : mode.displayName)
        .accessibilityValue(accessibilitySummary)
        .accessibilityHint(mode.description)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    private var accessibilitySummary: String {
        let price = creditsPerMinute > 0
            ? String(format: "%.1f credits per minute", creditsPerMinute)
            : "Free"
        let state = isSelected ? "Selected. " : ""
        return "\(state)\(price). \(mode.bestFor). Accuracy \(mode.accuracyLevel) of 3, privacy \(mode.privacyLevel) of 3."
    }
}

/// Three short bars filled to `level`, with a label. Equal widths across cards,
/// so the trade-off reads by eye without reading a word.
private struct LevelMeter: View {
    let label: String
    let level: Int
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 2) {
                ForEach(1...3, id: \.self) { step in
                    Capsule()
                        .fill(step <= level ? tint : Color.primary.opacity(0.12))
                        .frame(width: 12, height: 4)
                }
            }
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Color.settingsSecondary)
        }
        .accessibilityHidden(true)
    }
}

/// A slight press-down so the card confirms the click before the selection moves.
private struct PressableCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The microphone name under "Microphone", drawn as a small tinted capsule
/// with up/down arrows so it reads as a menu, not a caption. The text lines up
/// with the title above; the capsule extends into the gutter.
private struct MicrophoneMenuLabel: View {
    let name: String
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 5) {
            Text(name)
                .lineLimit(1)
                .truncationMode(.middle)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8, weight: .bold))
                .opacity(0.7)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(Color.primary.opacity(isHovered ? 0.9 : 0.72))
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(
            Capsule().fill(PillChrome.fill(colorScheme).opacity(isHovered ? 1.4 : 1))
        )
        .overlay(Capsule().stroke(PillChrome.stroke(colorScheme), lineWidth: 0.6))
        .padding(.leading, -7)
        .contentShape(Capsule())
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}


/// Tells the audio settings that a microphone or the output device changed.
@MainActor
private final class AudioRouteObserver: ObservableObject {
    @Published private(set) var revision = 0
    private let watcher = InputRouteWatcher(includesOutput: true)
    private var pending: Task<Void, Never>?

    init() {
        watcher.start { [weak self] in
            Task { @MainActor in self?.changed() }
        }
    }

    private func changed() {
        // A connecting headset reports several changes in a row.
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.revision += 1
        }
    }

    deinit { watcher.stop() }
}
