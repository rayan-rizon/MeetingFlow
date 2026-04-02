import SwiftUI

public struct AudioModelSettingsView: View {
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    @StateObject private var whisperState = WhisperState.shared
    
    // Transcription & Audio settings
    @AppStorage("transcriptionEngine")    private var transcriptionEngine = TranscriptionEngine.whisper.rawValue
    @AppStorage("selectedWhisper")        private var selectedWhisper = WhisperModelSize.baseEn.rawValue
    @AppStorage("enableSystemAudio")      private var enableSystemAudio: Bool = true
    
    // AI Model settings
    @AppStorage("selectedModel")          private var selectedModel = GeminiModel.gemini25Flash.rawValue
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
                            .onChange(of: enableSystemAudio) { newValue in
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
                        .onChange(of: transcriptionEngine) { newValue in
                            handleEngineChange(newValue)
                        }
                    }
                    
                    if transcriptionEngine != TranscriptionEngine.whisper.rawValue,
                       let engine = TranscriptionEngine(rawValue: transcriptionEngine) {
                        HStack(spacing: 12) {
                            Label(String(format: "Accuracy: %.0f%%", engine.accuracy * 100), systemImage: "target")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.green)
                            
                            Label("Latency: ~\(engine.expectedLatencyMs)ms", systemImage: "bolt.fill")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.brandOrange)
                        }
                        .padding(.top, -8)
                    }

                    if transcriptionEngine == TranscriptionEngine.whisper.rawValue {
                        Divider().opacity(0.2).padding(.vertical, 0)
                        
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Whisper Model")
                                    .font(.system(size: 13, weight: .medium))
                                Text("On-device processing. Accuracy vs memory.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Picker("", selection: $selectedWhisper) {
                                    ForEach(WhisperModelSize.allCases, id: \.rawValue) { size in
                                        Text(size.displayName).tag(size.rawValue)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .controlSize(.large)
                                .frame(width: 220)
                                .onChange(of: selectedWhisper) { newValue in
                                    handleModelSizeChange(newValue)
                                }
                                
                                if let size = WhisperModelSize(rawValue: selectedWhisper) {
                                    HStack(spacing: 12) {
                                        Label(String(format: "Accuracy: %.0f%%", size.accuracy * 100), systemImage: "target")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(.green)
                                        
                                        Label("Latency: ~\(size.expectedLatencyMs)ms", systemImage: "bolt.fill")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundColor(.brandOrange)
                                    }
                                    .padding(.top, 2)
                                }
                                
                                if whisperState.isDownloading {
                                    VStack(alignment: .leading, spacing: 4) {
                                        ProgressView(value: whisperState.downloadProgress, total: 1.0)
                                            .progressViewStyle(.linear)
                                            .tint(.accentColor)
                                        Text(whisperState.downloadMessage.isEmpty ? "Downloading model..." : whisperState.downloadMessage)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                    }
                                    .frame(width: 210)
                                    .padding(.top, 4)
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
                            Text("Higher models provide deeper analysis.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: selectedModelBinding) {
                            ForEach(subscriptionService.availableGeminiModels, id: \.rawValue) { model in
                                Text(model.displayName).tag(model.rawValue)
                            }
                        }
                        .pickerStyle(.menu)
                        .controlSize(.large)
                        .frame(width: 220)
                    }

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
        .onChange(of: subscriptionService.allowedModels) { _ in
            enforceAllowedModelSelection()
        }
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
}
