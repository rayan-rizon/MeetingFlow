import SwiftUI

public struct AudioModelSettingsView: View {
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    @StateObject private var whisperState = WhisperState.shared
    
    // Transcription & Audio settings
    @AppStorage("transcriptionEngine")    private var transcriptionEngine = TranscriptionEngine.whisper.rawValue
    @AppStorage("selectedWhisper")        private var selectedWhisper = WhisperModelSize.baseEn.rawValue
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
                        Image(systemName: "mic.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.blue.gradient)
                            .frame(width: 28, height: 28)
                            .background(Color.blue.opacity(0.1))
                            .clipShape(Circle())
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Microphone")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Your voice (candidate)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 4) {
                            Circle().fill(.green).frame(width: 6, height: 6)
                            Text("Active")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.green)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.1))
                        .clipShape(Capsule())
                    }
                    .padding(10)

                    Divider().opacity(0.3).padding(.vertical, 4)

                    // System audio row
                    HStack(spacing: 12) {
                        Image(systemName: "speaker.wave.3.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(enableSystemAudio ? Color.brandOrange.gradient : Color.secondary.gradient)
                            .frame(width: 28, height: 28)
                            .background((enableSystemAudio ? Color.brandOrange : Color.secondary).opacity(0.1))
                            .clipShape(Circle())

                        VStack(alignment: .leading, spacing: 2) {
                            Text("System Audio")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Speaker's voice (Zoom/Meet/Teams)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $enableSystemAudio)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                            .onChange(of: enableSystemAudio) { _, newValue in
                                handleSystemAudioChange(newValue)
                            }
                    }
                    .padding(10)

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
                    
                    if transcriptionEngine != TranscriptionEngine.whisper.rawValue,
                       let engine = TranscriptionEngine(rawValue: transcriptionEngine) {
                        HStack(spacing: 12) {
                            Label(engine == .appleDictation ? "Built into macOS" : "Cloud enhanced", systemImage: "waveform.badge.mic")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.green)
                            
                            Label(engine == .appleDictation ? "Low overhead" : "Network dependent", systemImage: "bolt.fill")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.brandOrange)
                        }
                        .padding(.top, -8)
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
                            Text("Inference Model")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Choose by speed vs depth based on your current need.")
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

                        Text("Tip: Use Flash Lite for lowest latency, Flash for daily use, and Pro for complex reasoning when a slower response is acceptable.")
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
                            Text("Adaptive Selection")
                                .font(.system(size: 13, weight: .medium))
                            Text("Auto-downgrade on poor networks")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $adaptiveModelSelection)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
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
            if enabled {
                await appDelegate.startSystemAudioCapture()
            } else {
                appDelegate.stopSystemAudioCapture()
            }
            #endif
        }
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
            .gemini25Pro,
        ]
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
