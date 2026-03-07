import SwiftUI

public struct AIResponseSettingsView: View {
    @ObservedObject private var profileManager = ProfileManager.shared
    
    // AI Engine settings (moved from SettingsView)
    @AppStorage("selectedModel") private var selectedModel = GeminiModel.gemini25Flash.rawValue
    @AppStorage("adaptiveModelSelection") private var adaptiveModelSelection = false

    public init() {}
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            ProfileHeaderView()
            
            VStack(alignment: .leading, spacing: 32) {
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
                
                // Section 2: AI Engine Configuration
                ModernSettingsSection("AI Engine Configuration", icon: "cpu.fill") {
                    VStack(alignment: .leading, spacing: 24) {
                        // Account Status (API keys are now server-side)
                        VStack(alignment: .leading, spacing: 12) {
                            label("Account Status")
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(SupabaseService.shared.isAuthenticated ? Color.green : Color.red)
                                    .frame(width: 8, height: 8)
                                Text(SupabaseService.shared.isAuthenticated
                                     ? "Connected — API keys managed securely on server"
                                     : "Not signed in — please sign in to use AI features")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.03))
                            .background(.ultraThinMaterial)
                            .cornerRadius(10)
                        }

                        Divider().opacity(0.4).padding(.vertical, 4)

                        VStack(alignment: .leading, spacing: 10) {
                            label("Intelligence Model")
                            Picker("", selection: $selectedModel) {
                                ForEach(GeminiModel.allCases, id: \.rawValue) { model in
                                    Text(model.displayName).tag(model.rawValue)
                                }
                            }
                            .controlSize(.large)

                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Adaptive Model Selection")
                                        .font(.system(size: 13, weight: .medium))
                                    Text("Auto-downgrade to Flash if network is poor")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: $adaptiveModelSelection)
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                    .controlSize(.small)
                            }
                            .padding(.top, 4)
                        }
                    }
                }
            }
        }
        .onDisappear {
            // Flush any pending debounced save when leaving the view
            profileManager.flushPendingSave()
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
}
