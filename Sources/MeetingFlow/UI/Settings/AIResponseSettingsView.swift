import SwiftUI

public struct AIResponseSettingsView: View {
    @ObservedObject private var profileManager = ProfileManager.shared
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    
    // AI Engine settings (moved from SettingsView)
    @AppStorage("selectedModel") private var selectedModel = GeminiModel.gemini25Flash.rawValue
    @AppStorage("adaptiveModelSelection") private var adaptiveModelSelection = false
    
    // Language Settings
    @AppStorage("onboardingMeetingAudioLanguage") private var meetingAudioLanguage: String = "English (recommended)"

    public init() {}
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ProfileHeaderView()
            
            VStack(alignment: .leading, spacing: 24) {
                // Section 1: Response Personalization
                ModernSettingsSection("Personalized Response", icon: "sparkles") {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack {
                            label("Response Tone")
                            Spacer()
                            Picker("", selection: profileBinding(\.tone)) {
                                ForEach(ResponseTone.allCases, id: \.self) { tone in
                                    Text(tone.displayName).tag(tone)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.large)
                            .frame(width: 220)
                        }
                        

                        
                        HStack {
                            label("Response Length")
                            Spacer()
                            Picker("", selection: profileBinding(\.length)) {
                                ForEach(ResponseLength.allCases, id: \.self) { length in
                                    Text(length.displayName).tag(length)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.large)
                            .frame(width: 220)
                        }

                        Text("Adaptive: short prompts stay short, while deeper questions can expand up to your selected level.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        

                        
                        VStack(alignment: .leading, spacing: 16) {
                            HStack {
                                label("Use Bullet Points")
                                Spacer()
                                Toggle("", isOn: profileBinding(\.useBulletPoints))
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                    .controlSize(.small)
                            }
                            
                            HStack {
                                label("Simple Language")
                                Spacer()
                                Toggle("", isOn: profileBinding(\.simpleLanguage))
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                    .controlSize(.small)
                            }
                        }
                        

                        
                        VStack(alignment: .leading, spacing: 8) {
                            label("Extra Context / Instructions")
                            TextEditor(text: profileBinding(\.extraContext))
                                .scrollContentBackground(.hidden)
                                .frame(height: 100)
                                .padding(8)
                                .background(Color.primary.opacity(0.04))
                                .background(.ultraThinMaterial)
                                .cornerRadius(12)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                                )
                                .font(.system(size: 13))
                        }
                    }
                }
                
                // Section 2: Language Settings
                ModernSettingsSection("Language", icon: "globe") {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                label("Output Language")
                                Text("Language the AI uses to respond")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("", selection: profileBinding(\.interviewLanguage)) {
                                ForEach(SupportedLanguage.all) { lang in
                                    Text(lang.displayName).tag(lang.code)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.large)
                            .frame(width: 220)
                        }
                        
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                label("Meeting Audio Language")
                                Text("Primary language spoken in the meeting")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("", selection: $meetingAudioLanguage) {
                                // We use strings for meetingAudioLanguage based on onboarding output
                                // But let's map it smoothly. Onboarding used specific display strings.
                                // We'll offer the full supported language list as display names.
                                ForEach(SupportedLanguage.all) { lang in
                                    Text(lang.displayName).tag(lang.displayName)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.large)
                            .frame(width: 220)
                        }
                    }
                }
                
                // Section 3: AI Engine Configuration
                ModernSettingsSection("AI Engine Configuration", icon: "cpu.fill") {
                    VStack(alignment: .leading, spacing: 16) {
                        // Account Status
                        HStack {
                            label("Account Status")
                            Spacer()
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(SupabaseService.shared.isAuthenticated ? Color.green : Color.red)
                                    .frame(width: 6, height: 6)
                                Text(SupabaseService.shared.isAuthenticated
                                     ? "Connected — Edge"
                                     : "Not Connected")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.03))
                            .background(.ultraThinMaterial)
                            .cornerRadius(6)
                        }

                        Divider().opacity(0.2).padding(.vertical, 0)

                        // Model selection on one line
                        HStack {
                            label("Intelligence Model")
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

                        // Adaptive Selection on one line
                        HStack {
                            VStack(alignment: .leading, spacing: 0) {
                                Text("Adaptive selection")
                                    .font(.system(size: 13, weight: .medium))
                                Text("Auto-downgrade on poor network")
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
        }
        .onDisappear {
            // Flush any pending debounced save when leaving the view
            profileManager.flushPendingSave()
        }
        .onAppear {
            enforceAllowedModelSelection()
        }
        .onChange(of: subscriptionService.allowedModels) { _ in
            enforceAllowedModelSelection()
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.secondary)
    }
    
    /// Creates a binding that uses debounced saving for text fields to prevent UI freezes.
    /// The debounce ensures saves only happen 400ms after the user stops typing.
    private func profileBinding<T>(_ keyPath: WritableKeyPath<UserProfile, T>) -> Binding<T> {
        Binding(
            get: { profileManager.activeProfile[keyPath: keyPath] },
            set: { newValue in
                var updatedProfile = profileManager.activeProfile
                updatedProfile[keyPath: keyPath] = newValue
                // Use debounced save to prevent excessive @Published updates during typing
                profileManager.debouncedSaveProfile(updatedProfile)
            }
        )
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
