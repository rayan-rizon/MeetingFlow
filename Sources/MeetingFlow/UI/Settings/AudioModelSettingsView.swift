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
    private enum RetryResult { case stillBlocked }
    @ObservedObject private var sttService = STTService.shared
    @StateObject private var whisperState = WhisperState.shared
    @StateObject private var micTest = MicrophoneTestMeter()

    // Transcription & Audio settings
    @AppStorage("transcriptionEngine")    private var transcriptionEngine = TranscriptionEngine.whisper.rawValue
    @AppStorage("transcriptionRoutingMode") private var transcriptionRoutingMode = TranscriptionRoutingMode.smartSaver.rawValue
    @AppStorage("selectedWhisper")        private var selectedWhisper = WhisperModelResolver.resolvedModel().rawValue
    @AppStorage("enableSystemAudio")      private var enableSystemAudio: Bool = true
    @AppStorage(MicrophoneRouting.avoidBluetoothKey) private var avoidBluetoothMicrophone = true
    
    // AI Model settings
    @AppStorage("selectedModel")          private var selectedModel = GeminiModel.deepSeekV4Flash.rawValue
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
                            Text(MicrophoneTestMeter.currentInputName.map { "Your voice · \($0)" } ?? "Your voice")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.settingsSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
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

                    // Opening a Bluetooth headset's mic drops its playback into
                    // call mode, so videos and music cut out during a meeting.
                    HStack(spacing: 12) {
                        Image(systemName: "headphones")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.settingsSecondary)
                            .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Use the Mac's mic with Bluetooth headphones")
                                .font(.system(size: 13, weight: .medium))
                            Text("Avoids the low-quality call mode a Bluetooth mic forces on headphones.")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.settingsSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Toggle("", isOn: $avoidBluetoothMicrophone)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                            .accessibilityLabel("Use the Mac's mic with Bluetooth headphones")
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
                            Text("Speaker's voice (Zoom/Meet/Teams)")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.settingsSecondary)
                        }
                        Spacer()

                        // The pill reports what capture is actually doing; the switch
                        // records what the user asked for. Showing only the switch
                        // made a failed start read as if speaker audio were live.
                        statusPill(
                            text: systemAudioStatus.shortLabel,
                            color: systemAudioAccent,
                            filled: systemAudioStatus.isActive
                        )

                        Toggle("", isOn: $enableSystemAudio)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                            .accessibilityLabel("Capture system audio")
                            .onChange(of: enableSystemAudio) { _, newValue in
                                handleSystemAudioChange(newValue)
                            }
                    }
                    .padding(10)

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
                                            Label("Grant Access", systemImage: "checkmark.shield.fill")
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
                        Text("Captures the speaker's voice. Needs Screen & System Audio Recording permission.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.settingsSecondary)
                            .lineSpacing(2)
                    }
                    .padding(.top, 12)
                    .padding(.horizontal, 4)
                }
                .animation(.easeInOut(duration: 0.22), value: systemAudioStatus.state)
            }

            // --- SECTION 2: TRANSCRIPTION ENGINE ---
            ModernSettingsSection("Speech Recognition", icon: "ear") {
                VStack(alignment: .leading, spacing: 16) {
                    // The three modes side by side with what each costs and
                    // where the audio goes. A dropdown of three names hid the
                    // trade-off until after the choice was made.
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Mode")
                            .font(.system(size: 13, weight: .semibold))
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(TranscriptionRoutingMode.allCases, id: \.self) { mode in
                                RoutingModeCard(
                                    mode: mode,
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
                            Label("You: transcribed on this Mac", systemImage: "mic.fill")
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
                            description: TranscriptionEngine(rawValue: transcriptionEngine)?.description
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
                        }
                    }

                    if activeRoutingMode != .localPrivacy && transcriptionEngine == TranscriptionEngine.soniox.rawValue {
                        Text("Includes estimated voice labels. They can split or merge people; use Name speaker to correct them during or after a meeting.")
                            .font(.caption).foregroundStyle(Color.settingsSecondary)
                    }

                    // Transcription is roughly 88% of what an assisted minute
                    // costs, and the local engines are free. That makes this the
                    // single largest spending decision in the app, so the price
                    // is shown next to the accuracy rather than left to be
                    // discovered on the usage page afterwards.
                    if activeRoutingMode != .smartSaver,
                       let engine = TranscriptionEngine(rawValue: transcriptionEngine) {
                        EngineCostDisclosure(engine: engine)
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
                            modelPill(title: "Speed", value: speedHint(for: activeGeminiModel), color: .statusInfo)
                            modelPill(title: "Quality", value: qualityHint(for: activeGeminiModel), color: .statusSuccess)
                        }

                        Text(activeGeminiModel.useCaseHint)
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
                            .disabled(activeGeminiModel == .deepSeekV4Flash)
                    }
                }
            }
        }
        .onAppear {
            enforceAllowedModelSelection()
        }
        .onDisappear { micTest.stop() }
        .onChange(of: sttService.isListening) { _, listening in
            if listening { micTest.stop() }
        }
        .animation(.easeOut(duration: 0.18), value: micTest.isRunning)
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

    @discardableResult
    private func handleSystemAudioChange(_ enabled: Bool) -> Task<Void, Never> {
        Task { @MainActor in
            #if canImport(AppKit)
            guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
            guard enabled else {
                appDelegate.stopSystemAudioCapture()
                SystemAudioStatus.shared.setDisabled()
                return
            }

            // Outside a meeting there is nothing to capture yet, so don't spin up a
            // ScreenCaptureKit stream. Resolve permission here instead, while the
            // user is looking at the setting rather than mid-interview.
            guard STTService.shared.isListening else {
                if SystemAudioStatus.hasScreenRecordingPermission() {
                    SystemAudioStatus.shared.setIdle()
                } else {
                    SystemAudioStatus.shared.setFailure(AppError.audioPermissionDenied)
                }
                return
            }

            await appDelegate.startSystemAudioCapture()
            #endif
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
            let work = handleSystemAudioChange(true)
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
        case .idle:                                   return enableSystemAudio ? .statusSuccess : .secondary
        case .disabled:                               return .secondary
        }
    }

    private var systemAudioIconName: String {
        switch systemAudioStatus.state {
        case .permissionRequired, .failed, .degraded: return "speaker.slash.fill"
        case .disabled:                    return "speaker.fill"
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
        case .cloudQuality: return [.soniox, .nova3, .deepgramFlux]
        case .localPrivacy: return [.whisper, .appleDictation]
        }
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

    private var activeGeminiModel: GeminiModel {
        subscriptionService.effectiveModel(from: selectedModel)
    }

    private var allModelOptions: [GeminiModel] {
        [.gpt6Luna, .deepSeekV4Flash]
    }

    private var adaptiveRoutingDescription: String {
        if activeGeminiModel == .deepSeekV4Flash {
            return "Provider routing stays automatic."
        }
        return "May switch to DeepSeek V4 Flash if GPT-6 Luna stays slow."
    }

    private func isModelSelectable(_ model: GeminiModel) -> Bool {
        // Before subscription data loads, let the user see/select all options.
        if subscriptionService.currentPlan == nil {
            return true
        }
        return subscriptionService.isModelAllowed(model)
    }

    private func modelOptionLabel(for model: GeminiModel) -> String {
        isModelSelectable(model) ? model.displayName : "\(model.displayName) (Locked)"
    }

    private func speedHint(for model: GeminiModel) -> String {
        switch model {
        case .deepSeekV4Flash: return "Fastest"
        case .gpt6Luna: return "Fast"
        }
    }

    private func qualityHint(for model: GeminiModel) -> String {
        switch model {
        case .gpt6Luna: return "Best"
        case .deepSeekV4Flash: return "Strong"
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
            MicrophoneLevelBar(level: min(1, max(0, sttService.micLevel / 0.04)))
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

/// What the selected transcription engine costs, and what that buys.
///
/// Speech-to-text dominates the credit model, while on-device engines spend
/// none. Keep the key trade-offs visible without making users calculate a
/// meeting total before they can choose an engine.
struct EngineCostDisclosure: View {
    let engine: TranscriptionEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: engine.runsOnDevice ? "lock.laptopcomputer" : "cloud")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(engine.runsOnDevice ? Color.statusSuccess : Color.brandOrange)
                Text(engine.costSummary)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(engine.runsOnDevice ? Color.statusSuccess : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 0) {
                attribute("Accuracy", engine.accuracyGrade.rawValue, "checkmark.seal", tint: .statusSuccess)
                attribute("Speed", engine.latencyLabel, "bolt.fill", tint: .brandOrange)
                attribute(
                    "Audio",
                    engine.runsOnDevice ? "On this Mac" : "Cloud processing",
                    engine.runsOnDevice ? "lock.fill" : "arrow.up.forward.app",
                    tint: .statusInfo
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.primary.opacity(0.04))
        )
        .padding(.top, -4)
    }

    private func attribute(_ label: String, _ value: String, _ icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(label, systemImage: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.settingsSecondary)
                .labelStyle(AttributeLabelStyle(iconTint: tint))
            Text(value)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Tints only the icon of a Label, keeping the title text in the inherited style.
private struct AttributeLabelStyle: LabelStyle {
    let iconTint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
                .foregroundStyle(iconTint)
            configuration.title
        }
    }
}


// MARK: - Routing mode card

/// One transcription mode with what it costs and where the audio goes, so the
/// three can be compared at a glance.
private struct RoutingModeCard: View {
    let mode: TranscriptionRoutingMode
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

    private var facts: [(String, String)] {
        switch mode {
        case .smartSaver:
            let credits = mode.fixedCreditsPerMinute.map { String(format: "≈%.1f/min", $0) } ?? "Fewer"
            return [("Credits", credits), ("Accuracy", "High"), ("Audio", "Yours on this Mac")]
        case .cloudQuality:
            return [("Credits", "Most"), ("Accuracy", "Highest"), ("Audio", "Cloud")]
        case .localPrivacy:
            return [("Credits", "None"), ("Accuracy", "Good, slower"), ("Audio", "Stays on this Mac")]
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
                }
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(facts, id: \.0) { fact in
                        HStack(spacing: 4) {
                            Text(fact.0)
                                .foregroundStyle(Color.settingsSecondary)
                            Spacer(minLength: 4)
                            Text(fact.1)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        .font(.system(size: 10.5, weight: .medium))
                    }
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
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .help(mode.description)
        .accessibilityLabel(mode.isRecommended ? "\(mode.displayName), recommended" : mode.displayName)
        .accessibilityValue(isSelected ? "Selected" : "")
        .accessibilityHint(mode.description)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}
