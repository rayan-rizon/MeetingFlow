import SwiftUI

// MARK: - SettingsView

/// Premium settings panel with sidebar navigation.
/// Accessible from menu bar → Settings… (⌘,).
struct SettingsView: View {

    // Persisted preferences
    @AppStorage("overlayOpacity")   private var overlayOpacity: Double = 0.95
    @AppStorage("autoSuggest")      private var autoSuggest: Bool = true
    @AppStorage("selectedWhisper")  private var selectedWhisper = WhisperModelSize.baseEn.rawValue
    
    // Model Download State
    @StateObject private var whisperState = WhisperState.shared

    // Transcription & Display
    @AppStorage("transcriptFontSize")      private var transcriptFontSize: Double = 13.0
    @AppStorage("overlayWidth")            private var overlayWidth: Double = 460.0
    @AppStorage("overlayHeight")           private var overlayHeight: Double = 240.0
    @AppStorage("isStealthMode")           private var isStealthMode: Bool = true
    @AppStorage("transcriptionEngine")      private var transcriptionEngine = TranscriptionEngine.whisper.rawValue
    @AppStorage("enableProcessDisguise")    private var enableProcessDisguise: Bool = false
    @AppStorage("enableSystemAudio")        private var enableSystemAudio: Bool = false
    @AppStorage("isTeleprompterMode")       private var isTeleprompterMode: Bool = false
    @AppStorage("isMetronomeEnabled")       private var isMetronomeEnabled: Bool = true

    public enum SettingsTab: String, CaseIterable {
        case jobProfile    = "Profile"
        case subscription  = "Subscription"
        case aiResponse    = "AI & Response"
        case general       = "General"
        case audio         = "Audio"
        case history       = "History"
        case mobileSync    = "Mobile Sync"
        case privacy       = "Privacy"

        var icon: String {
            switch self {
            case .jobProfile:    return "person.text.rectangle.fill"
            case .subscription:  return "creditcard.fill"
            case .aiResponse:    return "sparkles"
            case .general:       return "slider.horizontal.3"
            case .audio:         return "waveform"
            case .history:       return "clock.arrow.circlepath"
            case .mobileSync:    return "iphone.and.arrow.forward"
            case .privacy:       return "lock.shield.fill"
            }
        }
    }

    @State private var selectedTab: SettingsTab
    
    init(initialTab: SettingsTab = .jobProfile) {
        _selectedTab = State(initialValue: initialTab)
    }
    @State private var isClearingCache = false
    @State private var showWipeConfirm = false
    @State private var cacheCleared = false


    var body: some View {
        NavigationSplitView {
            // Sidebar
            List(SettingsTab.allCases, id: \.self, selection: $selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .font(.system(size: 14, weight: .medium))
                    .tag(tab)
                    .padding(.vertical, 4)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
        } detail: {
            // Content
            Group {
                if selectedTab == .history {
                    tabContent(selectedTab)
                } else {
                    ScrollView {
                        tabContent(selectedTab)
                            .padding(32)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .navigationTitle("")
            .background(.ultraThinMaterial)
        }
        .background(.ultraThinMaterial)
        .frame(minWidth: 700, idealWidth: 750, maxWidth: 1000,
               minHeight: 500, idealHeight: 600, maxHeight: 800)
        .onChange(of: transcriptionEngine) { newValue in
            handleEngineChange(newValue)
        }
        .onChange(of: selectedWhisper) { newValue in
            handleModelSizeChange(newValue)
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsTabChange)) { note in
            if let tabRaw = note.object as? String,
               let tab = SettingsTab(rawValue: tabRaw) {
                withAnimation {
                    selectedTab = tab
                }
            }
        }
    }

    // MARK: - Eager Loading Triggers

    private func handleEngineChange(_ engineRaw: String) {
        Task.detached(priority: .userInitiated) {
            let engine = TranscriptionEngine(rawValue: engineRaw) ?? .whisper
            if engine == .whisper {
                AppLogger.stt.info("🚀 Eager loading Whisper via settings engine change")
                try? await WhisperEngine.shared.loadModel(WhisperModelResolver.resolvedModel())
            }
        }
    }

    private func handleModelSizeChange(_ sizeRaw: String) {
        Task.detached(priority: .userInitiated) {
            if let size = WhisperModelSize(rawValue: sizeRaw) {
                AppLogger.stt.info("🚀 Eager loading Whisper model size change: \(size.rawValue)")
                try? await WhisperEngine.shared.loadModel(size)
            }
        }
    }

    // MARK: - Tab Content

    @ViewBuilder
    private func tabContent(_ tab: SettingsTab) -> some View {
        switch tab {
        case .jobProfile:    JobProfileView()
        case .subscription:  SubscriptionView()
        case .aiResponse:    AIResponseSettingsView()
        case .general:       generalTab
        case .audio:         audioTab
        case .history:       SessionHistoryView()
        case .mobileSync:    MobileSyncSettingsView()
        case .privacy:       privacyTab
        }
    }

    // MARK: General Tab

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 28) {

            ModernSettingsSection("Overlay Appearance", icon: "macwindow") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Opacity")
                                .font(.system(size: 13, weight: .medium))
                            Text("Adjust how transparent the transcription overlay appears.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(Int(overlayOpacity * 100))%")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    Slider(value: $overlayOpacity, in: 0.5...1.0, step: 0.05)
                        .controlSize(.regular)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-show on new response")
                            .font(.system(size: 13, weight: .medium))
                        Text("Automatically bring the overlay to front when a hint is ready.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $autoSuggest)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                }
            }

            ModernSettingsSection("Display & Transcription", icon: "text.justify") {
                VStack(alignment: .leading, spacing: 20) {
                    // Font Size
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Transcript Font Size")
                                .font(.system(size: 13, weight: .medium))
                            Spacer()
                            Text("\(Int(transcriptFontSize))pt")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        Slider(value: $transcriptFontSize, in: 10...24, step: 1)
                            .controlSize(.regular)
                    }

                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Stealth Mode (Shielded)")
                                .font(.system(size: 13, weight: .medium))
                            Text("Hides the overlay from screen sharing / recordings and keeps it on top.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Toggle("", isOn: $isStealthMode)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                    }



                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Teleprompter Mode")
                                .font(.system(size: 13, weight: .medium))
                            Text("Automatically scrolls AI responses at a natural reading pace.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $isTeleprompterMode)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                    }

                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Speaking Metronome")
                                .font(.system(size: 13, weight: .medium))
                            Text("Visual indicator for your speaking pace and vocal tone.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $isMetronomeEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                    }
                }
            }

            ModernSettingsSection("Hotkeys", icon: "keyboard") {
                VStack(alignment: .leading, spacing: 14) {
                    hotkeyRow(label: "Toggle overlay", keys: ["⌥", "Space"])
                    
                    VStack(alignment: .leading, spacing: 6) {
                        hotkeyRow(label: "Reposition overlay", keys: ["⌥", "⌘", "Arrows"])
                        Text("You can also freely click and drag the overlay itself.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .animation(.default, value: autoSuggest)
        .animation(.default, value: isStealthMode)
    }

    private func hotkeyRow(label: String, keys: [String]) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13, weight: .medium))
            Spacer()
            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { key in
                    if key == "Space" || key == "Arrows" {
                         KeyCapView(label: key)
                    } else {
                         KeyCapView(label: key)
                    }
                    if key != keys.last {
                        Text("+")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }


    private var audioTab: some View {
        VStack(alignment: .leading, spacing: 28) {
            ModernSettingsSection("Speech Recognition Engine", icon: "ear") {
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
                        VStack(alignment: .trailing, spacing: 4) {
                            Picker("", selection: $transcriptionEngine) {
                                ForEach(TranscriptionEngine.allCases, id: \.rawValue) { engine in
                                    Text(engine.displayName).tag(engine.rawValue)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .controlSize(.large)
                            .frame(width: 220)
                            
                            if transcriptionEngine != TranscriptionEngine.whisper.rawValue,
                               let engine = TranscriptionEngine(rawValue: transcriptionEngine) {
                                HStack(spacing: 12) {
                                    Label(String(format: "Accuracy: %.0f%%", engine.accuracy * 100), systemImage: "target")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.green)
                                    
                                    Label("Latency: ~\(engine.expectedLatencyMs)ms", systemImage: "bolt.fill")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.orange)
                                }
                                .padding(.top, 2)
                                .padding(.trailing, 4)
                            }
                        }
                    }

                    if transcriptionEngine == TranscriptionEngine.whisper.rawValue {
                        Divider().opacity(0.2).padding(.vertical, 0)
                        
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Model Size")
                                    .font(.system(size: 13, weight: .medium))
                                Text("Larger models are more accurate but use more memory and CPU.")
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
                                
                                if let size = WhisperModelSize(rawValue: selectedWhisper) {
                                    HStack(spacing: 12) {
                                        Label(String(format: "Accuracy: %.0f%%", size.accuracy * 100), systemImage: "target")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(.green)
                                        
                                        Label("Latency: ~\(size.expectedLatencyMs)ms", systemImage: "bolt.fill")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(.orange)
                                    }
                                    .padding(.top, 2)
                                    .padding(.trailing, 4)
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
                                    .padding(.trailing, 4)
                                }
                            }
                        }
                    }
                }
            }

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
                            .foregroundStyle(enableSystemAudio ? Color.orange.gradient : Color.secondary.gradient)
                            .frame(width: 28, height: 28)
                            .background((enableSystemAudio ? Color.orange : Color.secondary).opacity(0.1))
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
                                Task { @MainActor in
                                    guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
                                    if newValue {
                                        await appDelegate.startSystemAudioCapture()
                                    } else {
                                        appDelegate.stopSystemAudioCapture()
                                    }
                                }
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
        }
    }

    // MARK: Privacy Tab

    private var privacyTab: some View {
        VStack(alignment: .leading, spacing: 28) {
            ModernSettingsSection("Stealth & Discretion", icon: "eye.slash.fill") {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Process Name Disguise")
                            .font(.system(size: 13, weight: .medium))
                        Text("Renames the process in Activity Monitor to a generic system name. Takes effect on next launch.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle("", isOn: $enableProcessDisguise)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                }
            }

            ModernSettingsSection("Data Management", icon: "internaldrive") {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Response Cache")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Clear cached AI responses.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(cacheCleared ? "✓ Cleared" : (isClearingCache ? "Clearing…" : "Clear Cache")) {
                            clearCache()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .disabled(isClearingCache || cacheCleared)
                        .tint(cacheCleared ? .green : nil)
                    }

                    Divider().opacity(0.4)

                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Reset Everything")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.red)
                            Text("Clears cache and resets all settings.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Wipe All Data") { showWipeConfirm = true }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                            .tint(.red)
                            .confirmationDialog("Are you sure?", isPresented: $showWipeConfirm) {
                                Button("Wipe All Data", role: .destructive) { wipeAllData() }
                            } message: {
                                Text("This will clear all cached responses and reset all settings. This cannot be undone.")
                            }
                    }
                }
            }

            ModernSettingsSection("Privacy Note", icon: "shield.lefthalf.filled") {
                VStack(alignment: .leading, spacing: 16) {
                    privacyNote(icon: "mic.fill", text: "Audio is processed on-device. No audio leaves your Mac.")
                    privacyNote(icon: "lock.fill", text: "Authentication managed securely via Supabase.")
                    privacyNote(icon: "eye.slash.fill", text: "Overlay is invisible to screen recordings when Stealth Mode is enabled.")
                    privacyNote(icon: "person.badge.shield.checkmark.fill", text: "Process disguise hides app from Activity Monitor.")
                    privacyNote(icon: "icloud.slash.fill", text: "No data synced. Your interview data never leaves your machine.")
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - Helpers

    private func clearCache() {
        isClearingCache = true
        Task {
            await ResponseCache.shared.clearAll()
            isClearingCache = false
            cacheCleared = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { cacheCleared = false }
        }
    }

    private func wipeAllData() {
        Task {
            await ResponseCache.shared.wipeAllData()
            await SystemPromptCache.shared.invalidate()
            await DeadLetterQueue.shared.clearAll()
            await MainActor.run {
                SessionStore.shared.wipeAllData()
                ProfileManager.shared.wipeAllData()
                LocalWebServer.shared.stop()
            }
            await SupabaseService.shared.signOut()
            KeychainService.deleteAll()
            UserDefaults.standard.removePersistentDomain(forName: AppConfig.bundleIdentifier)
        }
    }

    private func privacyNote(icon: String, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(.blue.opacity(0.8))
                .frame(width: 20)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary.opacity(0.7))
        }
    }
}




#Preview {
    SettingsView()
}
