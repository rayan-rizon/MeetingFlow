import AVFoundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

public struct AudioModelSettingsView: View {
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    @ObservedObject private var systemAudioStatus = SystemAudioStatus.shared
    @ObservedObject private var sttService = STTService.shared
    @StateObject private var whisperState = WhisperState.shared

    // Transcription & Audio settings
    @AppStorage("transcriptionEngine")    private var transcriptionEngine = TranscriptionEngine.whisper.rawValue
    @AppStorage("selectedWhisper")        private var selectedWhisper = WhisperModelResolver.resolvedModel().rawValue
    @AppStorage("enableSystemAudio")      private var enableSystemAudio: Bool = true
    
    // AI Model settings
    @AppStorage("selectedModel")          private var selectedModel = GeminiModel.deepSeekV4Flash.rawValue
    @AppStorage("adaptiveModelSelection") private var adaptiveModelSelection = false

    public init() {}
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            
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
                            Text("Your voice (candidate)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        // Previously hardcoded to "Active" — it now tracks the real
                        // authorization and capture state.
                        statusPill(
                            text: microphoneStatusLabel,
                            color: microphoneAccent,
                            filled: sttService.isListening
                        )
                    }
                    .padding(10)

                    if !microphoneGranted {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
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
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.orange.opacity(0.08))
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
                                .foregroundStyle(.secondary)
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
                            .onChange(of: enableSystemAudio) { _, newValue in
                                handleSystemAudioChange(newValue)
                            }
                    }
                    .padding(10)

                    // Inline attention banner — replaces the modal alerts that used
                    // to stack on top of the macOS permission prompt.
                    if let detail = systemAudioStatus.detailMessage {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                                .padding(.top, 1)

                            VStack(alignment: .leading, spacing: 8) {
                                Text(detail)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.primary.opacity(0.9))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .lineSpacing(2)

                                HStack(spacing: 8) {
                                    if systemAudioStatus.state == .permissionRequired {
                                        Button("Grant Access") {
                                            requestScreenRecordingAccess()
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                    }

                                    Button("Try Again") {
                                        handleSystemAudioChange(true)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.orange.opacity(0.08))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.orange.opacity(0.25), lineWidth: 1)
                        )
                        .padding(.top, 8)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    // Info text
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.blue.opacity(0.8))
                            .padding(.top, 1)
                        Text("System audio captures the speaker's voice for accurate speaker detection. Requires Screen Recording permission.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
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
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Engine")
                                .font(.system(size: 13, weight: .medium))
                            if let description = TranscriptionEngine(rawValue: transcriptionEngine)?.description {
                                Text(description)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Picker("", selection: $transcriptionEngine) {
                            ForEach(TranscriptionEngine.allCases, id: \.rawValue) { engine in
                                Text(engine.displayName).tag(engine.rawValue)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .controlSize(.large)
                        .frame(width: 220)
                        .onChange(of: transcriptionEngine) { _, newValue in
                            handleEngineChange(newValue)
                        }
                    }
                    
                    // Transcription is roughly 88% of what an assisted minute
                    // costs, and the local engines are free. That makes this the
                    // single largest spending decision in the app, so the price
                    // is shown next to the accuracy rather than left to be
                    // discovered on the usage page afterwards.
                    if let engine = TranscriptionEngine(rawValue: transcriptionEngine) {
                        EngineCostDisclosure(engine: engine)
                    }

                    if transcriptionEngine == TranscriptionEngine.whisper.rawValue {
                        Divider().opacity(0.2).padding(.vertical, 0)
                        
                        HStack(alignment: .top, spacing: 16) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Whisper Model")
                                    .font(.system(size: 13, weight: .medium))
                                Text("On-device processing. Accuracy vs memory.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            // Nudge the label down so it lines up with the picker's text.
                            .padding(.top, 5)

                            Spacer(minLength: 0)

                            VStack(alignment: .trailing, spacing: 8) {
                                Picker("", selection: $selectedWhisper) {
                                    ForEach(WhisperModelSize.allCases, id: \.rawValue) { size in
                                        Text(size.displayName).tag(size.rawValue)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .controlSize(.large)
                                .frame(width: 220)
                                .onChange(of: selectedWhisper) { _, newValue in
                                    handleModelSizeChange(newValue)
                                }

                                if let size = WhisperModelSize(rawValue: selectedWhisper) {
                                    HStack(spacing: 12) {
                                        Label(size.rawValue.hasSuffix(".en") ? "English optimized" : "Multilingual", systemImage: "character.bubble")
                                            .foregroundStyle(.green)
                                            .help("Language coverage")

                                        Label(whisperPerformanceHint(for: size), systemImage: "bolt.fill")
                                            .foregroundColor(.brandOrange)
                                            .help("Relative on-device workload; actual speed depends on the Mac and utterance length")
                                    }
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                    .fixedSize()
                                }

                                if whisperState.isDownloading {
                                    whisperDownloadCard
                                        .frame(width: 220)
                                        .transition(.opacity.combined(with: .move(edge: .top)))
                                } else if whisperState.isModelReady {
                                    HStack(spacing: 5) {
                                        Image(systemName: "checkmark.seal.fill")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.green)
                                        Text("On-device · Ready")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.green)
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
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Primary Answer Model")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Used for substantive answers; DeepSeek handles the primary coaching path.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: selectedModelBinding) {
                            ForEach(allModelOptions, id: \.rawValue) { model in
                                Text(modelOptionLabel(for: model)).tag(model.rawValue)
                                    .disabled(!isModelSelectable(model))
                            }
                        }
                        .pickerStyle(.menu)
                        .controlSize(.large)
                        .frame(width: 220)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            modelPill(title: "Speed", value: speedHint(for: activeGeminiModel), color: .blue)
                            modelPill(title: "Quality", value: qualityHint(for: activeGeminiModel), color: .green)
                        }

                        Text(activeGeminiModel.useCaseHint)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.9))

                        Text("Tip: DeepSeek is the default balance of speed and answer quality. Use Flash Lite for the lowest latency or Flash for longer reasoning.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    HStack {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Adaptive Routing")
                                .font(.system(size: 13, weight: .medium))
                            Text(adaptiveRoutingDescription)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $adaptiveModelSelection)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                            .disabled(activeGeminiModel == .deepSeekV4Flash)
                    }
                }
            }
        }
        .onAppear {
            enforceAllowedModelSelection()
        }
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
    
    private func handleSystemAudioChange(_ enabled: Bool) {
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

    private var microphoneAccent: Color {
        guard microphoneGranted else { return .orange }
        return sttService.isListening ? .green : .blue
    }

    // MARK: - System Audio Presentation

    private var systemAudioAccent: Color {
        switch systemAudioStatus.state {
        case .active:                     return .green
        case .starting:                   return .brandOrange
        case .permissionRequired, .failed: return .orange
        case .idle:                       return enableSystemAudio ? .brandOrange : .secondary
        case .disabled:                   return .secondary
        }
    }

    private var systemAudioIconName: String {
        switch systemAudioStatus.state {
        case .permissionRequired, .failed: return "speaker.slash.fill"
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
        Task.detached(priority: .userInitiated) {
            let engine = TranscriptionEngine(rawValue: engineRaw) ?? .whisper
            if engine == .whisper {
                try? await WhisperEngine.shared.loadModel(WhisperModelSize(rawValue: selectedWhisper) ?? .baseEn)
            }
        }
    }

    private func handleModelSizeChange(_ sizeRaw: String) {
        Task.detached(priority: .userInitiated) {
            if let size = WhisperModelSize(rawValue: sizeRaw) {
                try? await WhisperEngine.shared.loadModel(size)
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
        [
            .deepSeekV4Flash,
            .gemini25FlashLite,
            .gemini25Flash,
        ]
    }

    private var adaptiveRoutingDescription: String {
        if activeGeminiModel == .deepSeekV4Flash {
            return "DeepSeek stays selected while OpenRouter handles provider-level latency routing."
        }
        return "May choose Flash Lite for simple prompts, poor networks, or sustained latency."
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
        case .deepSeekV4Flash, .gemini25FlashLite: return "Fastest"
        case .gemini2Flash, .gemini25Flash, .gemini3Flash: return "Fast"
        case .gemini25Pro, .gemini3Pro: return "Slower"
        }
    }

    private func qualityHint(for model: GeminiModel) -> String {
        switch model {
        case .deepSeekV4Flash: return "Very Strong"
        case .gemini25FlashLite: return "Good"
        case .gemini2Flash, .gemini25Flash: return "Strong"
        case .gemini3Flash: return "Very Strong"
        case .gemini25Pro, .gemini3Pro: return "Best"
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
                .foregroundStyle(.secondary)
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
/// Speech-to-text dominates the credit model — a two-lane cloud meeting spends
/// roughly fifteen credits a minute before a single AI answer is generated,
/// while the on-device engines spend none. Presenting engine choice as a pure
/// accuracy tradeoff hid the largest number in the product, so price, accuracy,
/// latency and privacy are shown together and a concrete "what will an hour
/// cost me" figure is spelled out.
struct EngineCostDisclosure: View {
    let engine: TranscriptionEngine

    /// A typical meeting runs the microphone and the other party's audio.
    private let typicalLanes = 2
    private var hourlyCredits: Double { engine.estimatedCredits(minutes: 60, lanes: typicalLanes) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: engine.runsOnDevice ? "lock.laptopcomputer" : "cloud")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(engine.runsOnDevice ? Color.green : Color.brandOrange)
                Text(engine.costSummary)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(engine.runsOnDevice ? Color.green : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 18) {
                attribute("Accuracy", engine.accuracyGrade.rawValue, "checkmark.seal")
                attribute("Speed", engine.latencyLabel, "bolt.fill")
                attribute(
                    "Audio",
                    engine.runsOnDevice ? "Stays on this Mac" : "Sent to provider",
                    engine.runsOnDevice ? "lock.fill" : "arrow.up.forward.app"
                )
            }

            if hourlyCredits > 0 {
                Text(
                    String(
                        format: "A one-hour meeting with both audio lanes on costs about %.0f credits. Lanes nobody is speaking into disconnect automatically, so a real meeting usually lands below this.",
                        hourlyCredits
                    )
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No credits are spent on transcription. AI answers, screen analysis and reports are still billed.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.primary.opacity(0.04))
        )
        .padding(.top, -4)
    }

    private func attribute(_ label: String, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(label, systemImage: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }
}
